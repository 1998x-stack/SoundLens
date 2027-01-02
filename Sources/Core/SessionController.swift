import Audio
import Foundation
import Storage
import os

public struct LiveState: Sendable {
    public enum Phase: String, Sendable {
        case idle = "Ready", preparing = "Preparing", recording = "Recording"
        case switching = "Switching", paused = "Paused", stopping = "Finalizing"
    }
    public fileprivate(set) var trace: LatencyTrace?
    public var phase = Phase.idle
    public var session: String?
    public var source = ""
    public var thought = false
    public var segment = 1
    public var elapsed: Int64 = 0
    public var levels = [Float]()
    public var partial = ""
    public var recent = [String]()
    public var notice = ""
    public var revision: UInt64 = 0
    public init() {}
}

public struct Captions: Sendable {
    private var ranges: [Range<Int64>:String] = [:]
    private var stable: Int64 = 0
    public init() {}
    public var text: String { ranges.keys.sorted { $0.lowerBound < $1.lowerBound }.compactMap { ranges[$0] }.joined(separator: " ") }
    public mutating func apply(_ text: String, start: Int64, end: Int64, final: Bool) {
        guard start >= stable, end > start else { return }
        let range = start..<end
        ranges = ranges.filter { !$0.key.overlaps(range) && (!final || $0.key.lowerBound >= end) }
        if final { stable = end }
        else if !text.isEmpty { ranges[range] = text }
    }
}

public actor SessionController {
    public nonisolated let updates: AsyncStream<LiveState>
    private let feed: AsyncStream<LiveState>.Continuation
    private let library: Library
    private let capacity: @Sendable () throws -> Int?
    private let authorize: @Sendable () async -> Bool
    private var permissionID: UUID?
    private var cursor: Int64 = 0
    private var fileIdentity: FileIdentity?
    private var pace = true
    private var finishedFile = false

    private struct FileIdentity: Equatable {
        let fileNumber: UInt64
        let volume: UInt64
        let modified: Date
        let size: UInt64
        init(_ url: URL) throws {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard url.isFileURL, attributes[.type] as? FileAttributeType == .typeRegular,
                  let number = attributes[.systemFileNumber] as? NSNumber,
                  let system = attributes[.systemNumber] as? NSNumber,
                  let date = attributes[.modificationDate] as? Date,
                  let length = attributes[.size] as? NSNumber else { throw CocoaError(.fileReadCorruptFile) }
            fileNumber = number.uint64Value
            volume = system.uint64Value
            modified = date
            size = length.uint64Value
        }
    }
    private let folder: URL
    private var view = LiveState()
    private var input = AudioEpoch.Source.microphone
    private var locale = "en-US"
    private var retain = false
    private var failed = false
    private var stopping = false
    private var busy = false
    private let lecture = LecturePlayer()
    private var token: LecturePlayer.PauseToken?
    private var armed = false
    private var number = 0
    private var epoch: AudioEpoch?
    private var sourceID: String?
    private var offset: Int64 = 0
    private var spanEnd: Int64 = 0
    private var interrupted: ContinuousClock.Instant?
    private var thoughtStart: Int64?
    private var captions = Captions()
    private var timer: Task<Void,Never>?
    private var eof = false
    private let log = Logger(subsystem: "org.soundlens.desktop", category: "Session")

    public init(library: Library, folder: URL) {
        self.init(library: library, folder: folder, authorize: AudioEpoch.requestMicrophone)
    }

    init(library: Library, folder: URL, capacity: (@Sendable () throws -> Int?)? = nil,
         authorize: @escaping @Sendable () async -> Bool) {
        self.capacity = capacity ?? {
            try folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        }
        self.authorize = authorize
        self.library = library
        self.folder = folder
        (updates,feed) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    public var snapshot: LiveState { view }
    private func publish() { feed.yield(view) }
    private func change() { view.revision &+= 1; publish() }
    private func report(_ message: String) { view.notice = message; publish() }

    public func start(_ input: AudioEpoch.Source, locale: String, retain: Bool, realtime: Bool = true,
                      playLecture: URL? = nil, trace: LatencyTrace? = nil) async {
        guard view.phase == .idle, !busy else { return }
        busy = true
        stopping = false
        failed = false
        interrupted = nil
        thoughtStart = nil
        cursor = 0
        finishedFile = false
        fileIdentity = nil
        pace = realtime
        self.input = input
        self.locale = locale
        self.retain = retain
        let previous = view.revision
        view = LiveState()
        trace?.mark(.session)
        view.trace = trace
        view.revision = previous
        view.phase = .preparing
        publish()
        do {
            try checkDisk()
            if case let .file(url) = input { fileIdentity = try FileIdentity(url) }
            if let playLecture {
                guard case .process(let pid) = input, pid == getpid() else { throw LecturePlayer.Failure.notReady }
                try lecture.prepare(playLecture)
            }
            let id = UUID().uuidString
            try library.begin(session: id, segment: UUID().uuidString, retain: retain)
            view.session = id
            try await acquire(input, thought: false, realtime: realtime)
        } catch {
            fail(error)
        }
        await settle()
    }

    private func checkDisk() throws {
        let free = try capacity()
        guard let free, free > 128 * 1024 * 1024 else { throw CocoaError(.fileWriteOutOfSpace) }
    }

    private func fail(_ error: Error) {
        failed = true
        stopping = true
        log.error("Session interrupted, code \((error as NSError).code)")
        let reason = (error as? LocalizedError)?.errorDescription
        report(reason ?? "Capture or storage interrupted (\((error as NSError).code)). Check permissions, disk and speech language.")
    }

    private func acquire(_ mode: AudioEpoch.Source, thought: Bool, realtime: Bool = true) async throws {
        guard let session = view.session, !stopping, epoch == nil else { return }
        try checkDisk()
        if case let .file(url) = mode, try FileIdentity(url) != fileIdentity {
            throw CocoaError(.fileReadCorruptFile)
        }
        if let start = interrupted {
            let elapsed = start.duration(to: .now).components
            let end = view.elapsed + elapsed.seconds * 1_000_000_000 + elapsed.attoseconds / 1_000_000_000
            try library.gap(session: session, start: view.elapsed, end: end, reason: "Source change or pause")
            view.elapsed = end
            interrupted = nil
        }
        if !thought { try finishThought() }
        let id = UUID().uuidString
        number += 1
        offset = view.elapsed
        spanEnd = offset
        captions = Captions()
        eof = false
        let mic: Bool
        switch mode {
        case .microphone: mic = true; view.source = thought ? "Thought" : "Microphone"
        case .file: mic = false; view.source = "File"
        default: mic = false; view.source = lecture.isPrepared ? "Lecture" : "System audio"
        }
        try library.openSource(session: session, source: id, epoch: number, kind: mic ? "mic" : "external",
                               at: offset, thought: thought)
        if thought { thoughtStart = offset }
        view.thought = thought
        sourceID = id
        let active = AudioEpoch(source: mode, locale: locale, folder: folder.appendingPathComponent(id),
                                realtime: realtime, trace: view.trace) { [weak self] event in
            try await self?.receive(event, id: id)
        }
        epoch = active
        try await active.start(atFileFrame: thought ? 0 : cursor)
        guard !stopping, sourceID == id else { return }
        if !thought && lecture.isPrepared {
            if !armed {
                try lecture.arm()
                armed = true
            } else {
                guard try lecture.resume(token) else { throw LecturePlayer.Failure.notReady }
                token = nil
            }
        }
        try library.state(session: session, value: "recording")
        view.phase = .recording
        change()
        timer = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                ticks += 1
                await self?.tick(id: id, duration: active.durationNS(), disk: ticks % 25 == 0)
            }
        }
    }

    private func tick(id: String, duration: Int64, disk: Bool) async {
        guard sourceID == id, view.phase == .recording else { return }
        if lecture.ended { await stop(); return }
        if lecture.failed { await interrupt("Lecture playback failed."); return }
        if view.source == "System audio", duration > 5_000_000_000, !view.levels.contains(where: { $0 > 0 }) {
            view.notice = "No signal. Check playback and System Audio Recording access."
        } else if view.notice.hasPrefix("No signal.") { view.notice = "" }
        view.elapsed = max(view.elapsed, offset + duration)
        publish()
        if disk {
            do { try checkDisk() }
            catch { fail(error); await stop() }
        }
    }

    func receive(_ event: AudioEpoch.Event, id: String) throws {
        guard sourceID == id, let session = view.session else { throw CancellationError() }
        switch event {
        case let .partial(start, end, text):
            captions.apply(text, start: start, end: end, final: false)
            view.partial = captions.text
            if let trace = view.trace, view.partial.rangeOfCharacter(from: .alphanumerics) != nil {
                trace.mark(.projected)
            }
        case let .final(start, end, text):
            guard start >= 0, end > start, !text.isEmpty else { return }
            _ = try library.append(session: session, source: id, event: "\(start)-\(end)",
                                   start: offset+start, end: offset+end, text: text)
            if let trace = view.trace, text.rangeOfCharacter(from: .alphanumerics) != nil {
                trace.mark(.persisted)
            }
            spanEnd = max(spanEnd, offset+end)
            captions.apply(text, start: start, end: end, final: true)
            view.partial = captions.text
            view.recent = Array((view.recent + [text]).suffix(3))
            view.revision &+= 1
        case let .level(value):
            view.levels = Array((view.levels + [value]).suffix(42))
        case .endOfFile:
            eof = true
            if permissionID != nil { permissionID = nil; busy = false }
            if !busy { Task { await finishIfCurrent(id) } }
        case .failure(let message):
            failed = true
            stopping = true
            view.notice = message
            if permissionID != nil { permissionID = nil; busy = false }
            if !busy { Task { await finishIfCurrent(id) } }
        }
        publish()
    }

    private func finishIfCurrent(_ id: String) async {
        if sourceID == id { await stop() }
    }

    private func drain() async {
        timer?.cancel()
        timer = nil
        guard let active = epoch, let id = sourceID else { return }
        if lecture.isPrepared && !view.thought { token = lecture.suspend() }
        let start = ContinuousClock.now
        do {
            view.elapsed = max(view.elapsed, offset + (try await active.stop()), spanEnd)
        } catch {
            view.elapsed = max(view.elapsed, offset + (await active.durationNS()), spanEnd)
            fail(error)
        }
        if let position = await active.position() {
            cursor = position.next
            finishedFile = cursor == position.total
            if finishedFile { eof = true }
        }
        interrupted = start
        epoch = nil
        sourceID = nil
        view.partial = ""
        view.levels = []
        view.thought = false
        do {
            try library.closeSource(source: id, at: view.elapsed)
            if !retain && !failed {
                let path = folder.appendingPathComponent(id)
                if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
            }
        } catch { fail(error) }
    }

    private func finishThought() throws {
        guard let start = thoughtStart, let id = view.session else { return }
        try library.gap(session: id, start: start, end: view.elapsed, reason: "Previous source suspended for thought")
        thoughtStart = nil
    }

    private func settle() async {
        if stopping || eof {
            view.phase = .stopping
            publish()
            await drain()
            if let id = view.session {
                do {
                    try finishThought()
                    if failed { try library.gap(session: id, start: view.elapsed, end: view.elapsed, reason: "Capture interrupted") }
                    try library.finish(session: id, at: view.elapsed, incomplete: failed)
                } catch { report("Session incomplete. Reopen SoundLens to reconcile the library.") }
            }
            lecture.stop()
            token = nil
            armed = false
            view.trace?.mark(.finished)
            view.phase = .idle
            stopping = false
            eof = false
        }
        busy = false
        change()
    }

    public func stop() async {
        epoch?.requestStop()
        guard view.phase != .idle else { return }
        stopping = true
        view.phase = .stopping
        publish()
        // A pending permission sheet has no new lease. Invalidate that
        // continuation and drain the original epoch without waiting on TCC.
        if permissionID != nil {
            permissionID = nil
            busy = false
        }
        guard !busy else { return }
        busy = true
        await settle()
    }

    public func interrupt(_ reason: String) async {
        guard view.phase != .idle else { return }
        failed = true
        report(reason)
        await stop()
    }

    public func pauseOrResume() async {
        guard !busy, let session = view.session, view.phase == .recording || view.phase == .paused else { return }
        busy = true
        let resume = view.phase == .paused
        view.phase = .switching
        publish()
        do {
            if resume {
                try await acquire(input, thought: false, realtime: pace)
            } else {
                await drain()
                try finishThought()
                try library.state(session: session, value: "paused")
                view.phase = .paused
            }
        } catch { fail(error) }
        await settle()
    }

    public func toggleThought() async {
        guard !busy, view.phase == .recording else { return }
        busy = true
        let entering = !view.thought
        if entering {
            let request = UUID()
            permissionID = request
            let allowed = await authorize()
            guard permissionID == request else { return }
            permissionID = nil
            guard allowed else {
                report("Microphone denied. Previous source unchanged.")
                await settle()
                return
            }
        }
        if !stopping && !eof {
            view.phase = .switching
            publish()
            await drain()
            do {
                if finishedFile || stopping { await settle(); return }
                try await acquire(entering ? .microphone : input, thought: entering, realtime: entering || pace)
                if entering { report(fileIdentity != nil ? "File paused for your thought." : lecture.isPrepared ? "Lecture paused for your thought." : "Previous source suspended. Live media continues during your thought.") }
                else if !failed { report("") }
            } catch { fail(error) }
        }
        await settle()
    }

    public func mark(bookmark: Bool = false) async {
        guard !busy, view.phase == .recording, !view.thought, let session = view.session,
              let active = epoch, let id = sourceID else { return }
        let at = offset + (await active.durationNS())
        guard sourceID == id, !busy, view.phase == .recording else { return }
        do {
            if bookmark {
                try library.bookmark(session: session, at: at, label: "Bookmark")
            } else {
                try library.switchSegment(session: session, segment: UUID().uuidString, at: at)
                view.segment += 1
            }
            change()
        } catch { report("Could not save this marker. Check the library and disk space.") }
    }
}
