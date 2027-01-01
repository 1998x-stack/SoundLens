import AVFoundation
import Foundation
import Testing
@testable import Audio

private func fixture(rate: Double = 16_000, frames: UInt32 = 1600, value: Float = 0.005) throws -> AVAudioPCMBuffer {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    buffer.frameLength = frames
    let samples = try #require(buffer.floatChannelData?[0])
    for i in 0..<Int(frames) { samples[i] = value * sin(Float(i) * 0.15) }
    return buffer
}

private func scratch() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    return root
}

@Suite(.serialized)
struct AudioTests {
    @Test func stalledConsumer() throws {
        let buffer = try fixture()
        let ring = try CaptureRing(input: buffer.format, capacity: 8)
        for _ in 0..<12 { ring.push(buffer.audioBufferList) }
        #expect(ring.count == 8)
        #expect(ring.dropped == 4)
        ring.close()
        var received = 0
        while let item = try ring.pull() {
            received += 1
            #expect(item.frameLength == 1600)
        }
        #expect(received + ring.dropped == 12)
        #expect(ring.drained)
        ring.push(buffer.audioBufferList)
        #expect(ring.count == 0)
        print("ring capacity=8 received=\(received) rejected=\(ring.dropped)")
    }

    @Test(.timeLimit(.minutes(1)))
    func concurrentOwnership() async throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let ring = try CaptureRing(input: format, capacity: 8, maxFrames: 64)
        let producer = Task.detached {
            defer { ring.close() }
            let raw = try fixture(frames: 64)
            let channel = try #require(raw.floatChannelData?[0])
            for sequence in 0..<10_000 {
                // Pace the fixture outside push, which must never block.
                while ring.count == 8 { try Task.checkCancellation(); await Task.yield() }
                channel[0] = Float(sequence)
                ring.push(raw.audioBufferList)
            }
        }
        defer { producer.cancel() }
        var received = 0
        var outOfOrder = 0
        while !ring.drained {
            try Task.checkCancellation()
            if let item = try ring.pull() {
                if item.floatChannelData?[0][0] != Float(received) { outOfOrder += 1 }
                received += 1
            } else {
                await Task.yield()
            }
        }
        try await producer.value
        #expect(received == 10_000)
        #expect(outOfOrder == 0)
        #expect(ring.dropped == 0)
        print("SPSC received=\(received) order errors=\(outOfOrder) dropped=\(ring.dropped)")
    }

    @Test func generationIsolation() throws {
        let input = try fixture(frames: 64)
        var late = 0
        for _ in 0..<1000 {
            let signal = StopSignal()
            let previous = try CaptureRing(input: input.format, capacity: 2, maxFrames: 64, stop: signal)
            previous.push(input.audioBufferList)
            signal.request()
            previous.push(input.audioBufferList)
            previous.close()
            let next = try CaptureRing(input: input.format, capacity: 2, maxFrames: 64)
            previous.push(input.audioBufferList)
            next.push(input.audioBufferList)
            if previous.count != 1 || next.count != 1 { late += 1 }
        }
        #expect(late == 0)
        print("replaced rings=1000 late accepted=\(late)")
    }

    @Test func rejectDiscontinuityAndInvalidFrames() throws {
        let buffer = try fixture()
        let ring = try CaptureRing(input: buffer.format, capacity: 8)
        ring.push(buffer.audioBufferList, sampleTime: 0)
        ring.push(buffer.audioBufferList, sampleTime: 1600)
        ring.push(buffer.audioBufferList, sampleTime: 3201)
        #expect(ring.count == 2)
        #expect(ring.dropped == 1)
        let undersized = try CaptureRing(input: buffer.format, capacity: 1, maxFrames: 512)
        undersized.push(buffer.audioBufferList)
        #expect(undersized.count == 0)
        #expect(undersized.dropped == 1)
        let invalid = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000,
                                                channels: 1, interleaved: false))
        #expect(throws: AudioFault.self) { try CaptureRing(input: invalid) }
    }

    @Test func interleavedStereo() throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                                channels: 2, interleaved: true))
        let ring = try CaptureRing(input: format, capacity: 4)
        let raw = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
        raw.frameLength = 1024
        let signal = try #require(raw.floatChannelData?[0])
        for i in 0..<1024 {
            signal[2*i] = Float(i) / 1024
            signal[2*i+1] = -Float(i) / 1024
        }
        ring.push(raw.audioBufferList)
        // Overwrite producer memory to ensure the ring made an owned copy.
        for i in 0..<2048 { signal[i] = 0 }
        let copy = try #require(try ring.pull())
        let planes = try #require(copy.floatChannelData)
        #expect(!copy.format.isInterleaved)
        var mismatches = 0
        for i in 0..<1024 {
            if planes[0][i] != Float(i)/1024 || planes[1][i] != -Float(i)/1024 { mismatches += 1 }
        }
        #expect(mismatches == 0)
    }

    @Test func durableChunks() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let raw = try fixture(value: 0.000001)
        let silent = try fixture(value: 0)
        try ChunkWriter.prepare(root)
        let writer = ChunkWriter(folder: root, format: raw.format, seconds: 1)
        let ring = try CaptureRing(input: raw.format, capacity: 8)
        for i in 0..<15 {
            let input = i == 11 ? raw : silent
            ring.push(input.audioBufferList)
            try writer.write(#require(try ring.pull()))
        }
        #expect(writer.written == 24_000)
        let prefix = try AudioEpoch.chunks(in: root)
        #expect(prefix.count == 1)
        #expect(throws: AudioFault.self) { try ChunkWriter.prepare(root) }
        try writer.finish()
        let sealed = try AudioEpoch.chunks(in: root)
        #expect(sealed.count == 2)
        let recovered = try AVAudioFile(forReading: sealed[1])
        #expect(recovered.length == 8000)
        let readback = try #require(AVAudioPCMBuffer(pcmFormat: recovered.processingFormat, frameCapacity: 8000))
        try recovered.read(into: readback)
        let returned = try #require(readback.floatChannelData?[0])
        let original = try #require(raw.floatChannelData?[0])
        let mismatch = memcmp(returned.advanced(by: 1600), original, 1600 * MemoryLayout<Float>.stride)
        #expect(mismatch == 0)
        print("CAF frames=\(writer.written) quiet phrase byte comparison=\(mismatch) sealed=\(sealed.count)")
        var bytes = try Data(contentsOf: sealed[1])
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: sealed[1])
        #expect(throws: AudioFault.self) { try AudioEpoch.chunks(in: root) }
        try FileManager.default.removeItem(at: sealed[1])
        #expect(throws: Error.self) { try AudioEpoch.chunks(in: root) }
    }

    @Test func preemptStart() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let epoch = AudioEpoch(source: .file(root), locale: "en-US", folder: root) { _ in
            Issue.record("Received event on stopped epoch")
        }
        epoch.requestStop()
        await #expect(throws: AudioFault.self) { try await epoch.start() }
        #expect(try await epoch.stop() == 0)
        #expect(try await epoch.stop() == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func nativeStreaming() async throws {
        for realtime in [true, false] {
            let root = try scratch()
            defer { try? FileManager.default.removeItem(at: root) }
            let input = root.appendingPathComponent("fixture.aiff")
            let folder = root.appendingPathComponent("chunks")
            let say = Process()
            say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            say.arguments = ["-v", "Samantha", "-o", input.path,
                             "Good morning. Today is a good day to learn something new."]
            try say.run()
            say.waitUntilExit()
            try #require(say.terminationStatus == 0)
            let events = Observations()
            let epoch = AudioEpoch(source: .file(input), locale: "en-US", folder: folder, realtime: realtime) {
                await events.accept($0)
            }
            try await epoch.start()
            let deadline = ContinuousClock.now + .seconds(25)
            while !(await events.ended) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(25))
            }
            let duration = try await epoch.stop()
            #expect(duration > 1_000_000_000)
            #expect(duration == (try await epoch.stop()))
            let urls = try AudioEpoch.chunks(in: folder)
            #expect(urls.count == 1)
            let source = try AVAudioFile(forReading: input)
            let copy = try AVAudioFile(forReading: urls[0])
            #expect(copy.length == source.length)
            await events.verify(realtime: realtime, duration: duration)
        }
    }
}

private actor Observations {
    var ended = false
    var partials = 0
    var finals = 0
    var latest: Int64 = 0
    var peak: Float = 0

    func accept(_ event: AudioEpoch.Event) {
        switch event {
        case .level(let value): peak = max(peak, value)
        case .failure(let message): ended = true; Issue.record(Comment(rawValue: message))
        case .endOfFile: ended = true
        case .partial(_, _, let text):
            if !ended && !text.isEmpty { partials += 1 }
        case .final(let start, let end, let text):
            #expect(!text.isEmpty)
            #expect(start >= latest)
            #expect(end > start)
            latest = end
            finals += 1
        }
    }

    func verify(realtime: Bool, duration: Int64) {
        print("SpeechTranscriber realtime=\(realtime) beforeEOF=\(partials) finals=\(finals) durationNS=\(duration) lastNS=\(latest)")
        #expect(ended)
        #expect(finals > 0)
        #expect(latest <= duration)
        #expect(peak > 0)
        if realtime { #expect(partials > 0) }
    }
}
