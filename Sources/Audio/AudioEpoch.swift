import AVFoundation
import Accelerate
import Speech

/// Single-use recording pipeline. Supply a new, private folder for every epoch.
/// Events carry nanoseconds relative to the first input frame. On endOfFile or
/// failure, schedule stop() outside the sink. Wait for stop() and durable text
/// commit before removing the folder.
public actor AudioEpoch {
    public enum Source: Sendable {
        case microphone, system, process(Int32), file(URL)
    }

    public enum Event: Sendable {
        case partial(startNS: Int64, endNS: Int64, text: String)
        case final(startNS: Int64, endNS: Int64, text: String)
        case level(Float), failure(String), endOfFile
    }

    private let source: Source
    private let locale: String
    private let folder: URL
    private let realtime: Bool
    private let trace: LatencyTrace?
    private static let inputCapacity = 128
    private let events: EventDelivery
    private let device = CaptureDevice()
    private let closing = StopSignal()
    private var started = false
    private var duration: Int64 = 0
    private var filePosition: Int64 = 0
    private var fileLength: Int64?
    public func position() -> (next: Int64, total: Int64)? {
        fileLength.map { (filePosition, $0) }
    }
    private var fault: AudioFault?
    private var analyzer: SpeechAnalyzer?
    private var writer: Task<Void, Never>?
    private var meter: Task<Void, Never>?
    private var reader: Task<Void, Never>?
    private var completion: Task<Int64, Error>?

    public init(source: Source, locale: String, folder: URL, realtime: Bool = true,
                trace: LatencyTrace? = nil, sink: @escaping @Sendable (Event) async throws -> Void) {
        self.trace = trace
        self.source = source
        self.locale = locale
        self.folder = folder
        self.realtime = realtime
        self.events = EventDelivery(sink)
    }

    public func durationNS() -> Int64 { duration }

    public static func chunks(in folder: URL) throws -> [URL] {
        try ChunkWriter.chunks(in: folder)
    }

    public static func requestMicrophone() async -> Bool {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            return await AVCaptureDevice.requestAccess(for: .audio)
        }
        return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    private static func transcriber(_ language: String, installed: Bool) async throws -> SpeechTranscriber {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language))
        else { throw AudioFault.locale }
        if installed {
            guard await SpeechTranscriber.installedLocales.contains(where: { $0.identifier == locale.identifier })
            else { throw AudioFault.assets }
        }
        return SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
    }

    public static func installAssets(locale: String) async throws {
        let module = try await transcriber(locale, installed: false)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
        _ = try await transcriber(locale, installed: true)
    }

    private var stopped: Bool { closing.requested }

    private func checkStart() throws {
        guard !stopped && !Task.isCancelled else { throw AudioFault.interrupted }
    }

    public func start(atFileFrame frame: Int64 = 0) async throws {
        try checkStart()
        guard !started else { throw AudioFault.interrupted }
        started = true
        trace?.mark(.epoch)
        try ChunkWriter.prepare(folder)
        if case .microphone = source {
            guard await Self.requestMicrophone() else { throw AudioFault.microphone }
        }
        try checkStart()
        let module = try await Self.transcriber(locale, installed: true)
        trace?.mark(.assets)
        guard let output = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
        else { throw AudioFault.format }
        try checkStart()
        trace?.mark(.format)
        let analyzer = SpeechAnalyzer(modules: [module])
        trace?.mark(.analyzerInit)
        let (inputs, feed) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(Self.inputCapacity))
        do {
            try await analyzer.prepareToAnalyze(in: output)
            trace?.mark(.prepared)
            try checkStart()
            try await analyzer.start(inputSequence: inputs)
            trace?.mark(.started)
            try checkStart()
            let ring: CaptureRing?
            let file: AVAudioFile?
            trace?.mark(.acquiring)
            switch source {
            case .microphone:
                file = nil
                ring = try device.microphone(stop: closing)
            case .system:
                file = nil
                ring = try device.system(processID: nil, stop: closing)
            case .process(let pid):
                file = nil
                ring = try device.system(processID: pid, stop: closing)
            case .file(let url):
                guard url.isFileURL else { throw AudioFault.format }
                ring = nil
                let stream = try AVAudioFile(forReading: url)
                guard frame >= 0, frame < stream.length else { throw AudioFault.format }
                if frame != 0 { stream.framePosition = frame }
                guard stream.framePosition == frame else { throw AudioFault.format }
                filePosition = frame
                fileLength = stream.length
                file = stream
            }
            try checkStart()
            trace?.mark(.acquired)
            guard let format = ring?.format ?? file?.processingFormat,
                  (8000...192000).contains(format.sampleRate), (1...8).contains(format.channelCount)
            else { throw AudioFault.format }
            let converter = try StreamingConverter(from: format, to: output)
            let chunks = ChunkWriter(folder: folder, format: format)
            let (levels, meterInput) = AsyncStream<Float>.makeStream(bufferingPolicy: .bufferingNewest(1))
            self.analyzer = analyzer
            meter = Task {
                do {
                    for await level in levels { try await events.send(.level(level)) }
                } catch { await fail(.sink) }
            }
            reader = Task { await readResults(module) }
            writer = Task {
                await pump(file: file, ring: ring, format: format, converter: converter,
                           chunks: chunks, levels: meterInput, feed: feed)
            }
        } catch {
            feed.finish()
            try? device.close()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }

    public nonisolated func requestStop() {
        closing.request()
        Task { await releaseDevice() }
    }

    private func releaseDevice() {
        do { try device.close() }
        catch { fault = fault ?? (error as? AudioFault ?? .device) }
    }

    public nonisolated func stop() async throws -> Int64 {
        closing.request()
        return try await finish()
    }

    private func finish() async throws -> Int64 {
        if let completion { return try await completion.value }
        releaseDevice()
        let completion = Task<Int64, Error> {
            await writer?.value
            await meter?.value
            if let analyzer {
                if duration > 0 {
                    do { try await analyzer.finalizeAndFinishThroughEndOfInput() }
                    catch {
                        fault = fault ?? .recognition
                        await analyzer.cancelAndFinishNow()
                    }
                } else {
                    fault = fault ?? .stalled
                    await analyzer.cancelAndFinishNow()
                }
            }
            await reader?.value
            self.analyzer = nil
            if let fault { throw fault }
            return duration
        }
        self.completion = completion
        return try await completion.value
    }

    private func fail(_ problem: AudioFault) async {
        guard fault == nil else { return }
        fault = problem
        closing.request()
        try? device.close()
        try? await events.send(.failure(problem.localizedDescription))
    }

    private func readResults(_ module: SpeechTranscriber) async {
        do {
            for try await result in module.results {
                guard result.range.isValid, result.range.start.isNumeric, result.range.end.isNumeric,
                      result.range.start.seconds >= 0, result.range.end.seconds >= result.range.start.seconds,
                      result.range.end.seconds < Double(Int64.max) / 1e9 else { throw AudioFault.recognition }
                let start = Int64((result.range.start.seconds * 1e9).rounded())
                let end = Int64((result.range.end.seconds * 1e9).rounded())
                let text = String(result.text.characters)
                if let trace, end > start, text.rangeOfCharacter(from: .alphanumerics) != nil {
                    trace.mark(result.isFinal ? .final : .partial)
                }
                if result.isFinal {
                    if !text.isEmpty {
                        try await events.send(.final(startNS: start, endNS: end, text: text))
                        if case .file = source { await trace?.afterFinal?() }
                    }
                } else {
                    try await events.send(.partial(startNS: start, endNS: end, text: text))
                }
            }
            if !stopped { await fail(.recognition) }
        } catch { await fail(error as? AudioFault ?? .recognition) }
    }

    private func send(_ inputs: [AnalyzerInput], to feed: AsyncStream<AnalyzerInput>.Continuation,
                      isFile: Bool) async throws {
        for input in inputs {
            let deadline = ContinuousClock.now + .seconds(5)
            retry: while true {
                switch feed.yield(input) {
                case .enqueued(let remaining):
                    if isFile, let cues = trace?.cues {
                        #if canImport(Speech, _version: 3610)
                        if #available(macOS 27, *) {
                            cues.submitted(Int((input.bufferDuration.seconds * input.bufferFormat.sampleRate).rounded()))
                        } else {
                            cues.submitted(Int(input.buffer.frameLength))
                        }
                        #else
                        cues.submitted(Int(input.buffer.frameLength))
                        #endif
                    }
                    trace?.mark(.input)
                    trace?.enqueued(depth: Self.inputCapacity - remaining)
                    break retry
                case .dropped: break
                case .terminated: throw AudioFault.recognition
                @unknown default: throw AudioFault.recognition
                }
                // bufferingOldest drops the new value, so file import can retry
                // the same input. Never back up a hardware writer behind ASR.
                guard isFile && .now < deadline else { throw AudioFault.backlog }
                trace?.retried()
                try await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    private func pump(file: AVAudioFile?, ring: CaptureRing?, format: AVAudioFormat,
                      converter: StreamingConverter, chunks: ChunkWriter,
                      levels: AsyncStream<Float>.Continuation,
                      feed: AsyncStream<AnalyzerInput>.Continuation) async {
        defer {
            if let ring { trace?.lost(buffers: ring.dropped) }
            feed.finish()
            levels.finish()
        }
        let start = ContinuousClock.now
        var lastData = start
        var lastCheck = start
        var lastMeter: Int64 = -1_000_000_000
        var eof = false
        var heardSignal = false
        var converterHealthy = true
        do {
            while true {
                let buffer: AVAudioPCMBuffer
                if let ring {
                    if !stopped && .now - lastCheck > .seconds(1) {
                        try device.verify()
                        lastCheck = .now
                    }
                    if ring.dropped > 0 && !stopped { await fail(.lost(ring.dropped)) }
                    guard let next = try ring.pull() else {
                        if ring.drained { break }
                        guard .now - lastData < .seconds(3) else { throw AudioFault.stalled }
                        try await Task.sleep(for: .milliseconds(8))
                        continue
                    }
                    lastData = .now
                    buffer = next
                } else if let file {
                    if stopped { break }
                    let remaining = file.length - file.framePosition
                    guard remaining > 0 else { eof = true; break }
                    let count = min(AVAudioFrameCount(format.sampleRate / 10), AVAudioFrameCount(clamping: remaining))
                    guard let next = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)
                    else { throw AudioFault.format }
                    try file.read(into: next)
                    guard next.frameLength > 0 else { throw AudioFault.format }
                    buffer = next
                } else { throw AudioFault.device }

                trace?.mark(.buffer)
                if file != nil { trace?.cues?.observe(buffer) }
                try chunks.write(buffer)
                trace?.wrote(frames: Int64(buffer.frameLength))
                if file != nil { filePosition += Int64(buffer.frameLength) }
                duration = Int64((Double(chunks.written) / format.sampleRate * 1e9).rounded())
                if (!heardSignal || duration - lastMeter >= 50_000_000), let planes = buffer.floatChannelData {
                    var peak: Float = 0
                    for index in 0..<Int(format.channelCount) {
                        var rms: Float = 0
                        vDSP_rmsqv(planes[index], 1, &rms, vDSP_Length(buffer.frameLength))
                        peak = max(peak, rms)
                    }
                    if peak > 0 { heardSignal = true }
                    if duration - lastMeter >= 50_000_000 {
                        levels.yield(min(1, peak))
                        lastMeter = duration
                    }
                }
                if converterHealthy {
                    do {
                        trace?.mark(.converting)
                        let inputs = try converter.convert(buffer)
                        if !inputs.isEmpty { trace?.mark(.converted) }
                        try await send(inputs, to: feed, isFile: file != nil)
                    }
                    catch {
                        // Seal already accepted input even if speech is backed up.
                        converterHealthy = false
                        await fail(error as? AudioFault ?? .recognition)
                    }
                }
                if file != nil && realtime {
                    try await Task.sleep(until: start + .nanoseconds(duration), clock: .continuous)
                } else { await Task.yield() }
            }
            if let ring, ring.dropped > 0 { await fail(.lost(ring.dropped)) }
            try chunks.finish()
            if converterHealthy { try await send(converter.convert(nil), to: feed, isFile: file != nil) }
            switch source {
            case .system, .process:
                if !heardSignal && chunks.written > 0 { await fail(.silent) }
            default: break
            }
            if eof && !stopped { try await events.send(.endOfFile) }
        } catch {
            await fail(error as? AudioFault ?? .archive)
        }
    }
}
