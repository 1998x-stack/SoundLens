import AVFoundation
import Foundation
import Testing
@testable import Audio

struct BoundaryTests {
    @Test func stopAndDrainAroundCallback() async throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let stop = StopSignal()
        let ring = try CaptureRing(input: format, capacity: 8, maxFrames: 128, stop: stop)
        let producer = Task.detached {
            let f = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 128))
            buffer.frameLength = 128
            let samples = try #require(buffer.floatChannelData?[0])
            for n in 0..<8 {
                samples.initialize(repeating: Float(n), count: 128)
                ring.push(buffer.audioBufferList, sampleTime: Double(n * 128))
            }
            // Wait outside the callback until the owner invalidates the source.
            while !stop.requested {
                try Task.checkCancellation()
                await Task.yield()
            }
            samples.initialize(repeating: -1, count: 128)
            for _ in 0..<1000 { ring.push(buffer.audioBufferList) }
            return 1000
        }
        defer { producer.cancel() }
        let deadline = ContinuousClock.now + .seconds(3)
        while ring.count < 8 && ContinuousClock.now < deadline { await Task.yield() }
        stop.request()
        ring.close()
        var values = [Float]()
        while let next = try ring.pull() {
            let channel = try #require(next.floatChannelData?[0])
            let expected = Float(values.count)
            let plane = UnsafeBufferPointer(start: channel, count: 128)
            try #require(plane.allSatisfy { $0 == expected })
            values.append(channel[0])
        }
        let callbacks = try await producer.value
        try #require(ring.drained && values.count == 8 && ring.dropped == 0)
        print("Pre-stop slots=\(values.count) post-stop callbacks=\(callbacks) acceptedAfterStop=\(values.filter { $0 < 0 }.count)")
    }

    @Test func sampleTimeTolerance() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 64))
        buffer.frameLength = 64
        buffer.floatChannelData?[0].initialize(repeating: 0, count: 64)
        for delta in [-0.501, -0.5, 0, 0.5, 0.501] {
            let ring = try CaptureRing(input: format, capacity: 3, maxFrames: 64)
            ring.push(buffer.audioBufferList, sampleTime: 100)
            ring.push(buffer.audioBufferList, sampleTime: 164 + delta)
            ring.push(buffer.audioBufferList, sampleTime: 228 + delta)
            ring.close()
            let continuous = abs(delta) <= 0.5
            #expect(ring.count == (continuous ? 3 : 1))
            #expect(ring.dropped == (continuous ? 0 : 2))
            while try ring.pull() != nil {}
            #expect(ring.drained)
        }
    }
}
