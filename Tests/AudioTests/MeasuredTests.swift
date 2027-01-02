import AVFoundation
import CryptoKit
import Foundation
import Testing
@testable import Audio

private func emit(_ test: String, _ observed: [String:Any], _ details: [String:Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: ["test": test, "observed": observed, "details": details],
                                          options: .sortedKeys)
    print(String(decoding: data, as: UTF8.self))
}

struct MeasuredTests {
    @Test func stalledQueueAccounting() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let ring = try CaptureRing(input: format, capacity: 8, maxFrames: 64)
        // Do not charge dispatch-pool starvation or allocating the fixture
        // to the ring. Neither is part of push(). Bound both phases separately.
        let ready = DispatchSemaphore(value: 0)
        let start = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        let setup = DispatchTime.now()
        Thread.detachNewThread {
            defer { ring.close(); finished.signal() }
            guard let raw = AVAudioPCMBuffer(pcmFormat: ring.format, frameCapacity: 64),
                  let plane = raw.floatChannelData?[0] else { return }
            raw.frameLength = 64
            plane.update(repeating: 0, count: 64)
            ready.signal()
            guard start.wait(timeout: .now() + 5) == .success else { return }
            for packet in 0..<12 {
                plane[0] = Float(packet)
                ring.push(raw.audioBufferList, sampleTime: Double(packet * 64))
            }
        }
        try #require(ready.wait(timeout: .now() + 5) == .success, "producer fixture did not initialize")
        let begin = DispatchTime.now()
        start.signal()
        let blocked = finished.wait(timeout: begin + 5) == .timedOut
        let end = DispatchTime.now()
        try #require(!blocked, "producer timed out before any consumer ran")
        let depth = ring.count
        var sequences = [Int]()
        while let item = try ring.pull() {
            let plane = try #require(item.floatChannelData?[0])
            sequences.append(Int(plane[0]))
        }
        let count = sequences.count + ring.dropped
        try #require(ring.drained)
        try #require(depth == 8)
        try #require(ring.dropped == 4)
        try #require(sequences == Array(0..<8))
        try emit("T-E03-2", ["peakDepth": depth, "accountedBuffers": count, "silentDrops": 12-count,
                            "producerBlocked": blocked], ["accepted": sequences, "rejected": ring.dropped,
                                "setupNS": begin.uptimeNanoseconds - setup.uptimeNanoseconds,
                                "producerNS": end.uptimeNanoseconds - begin.uptimeNanoseconds])
    }

    @Test func digitalWriterBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try ChunkWriter.prepare(root)
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                                channels: 2, interleaved: true))
        let ring = try CaptureRing(input: format)
        let writer = ChunkWriter(folder: root, format: ring.format, seconds: 1)
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
        let samples = try #require(input.floatChannelData?[0])
        input.frameLength = 480
        var original = [UInt32]()
        // This fixture calls the production digital path directly. No AVAudioEngine,
        // voice processor or physical device contributes samples.
        let processors: [String] = []
        for packet in 0..<130 {
            for i in 0..<960 {
                let value = Float(((packet * 960 + i) * 997) % 65536 - 32768) / 32768
                samples[i] = packet % 4 == 0 ? value * 0.00001 : value
                original.append(samples[i].bitPattern)
            }
            ring.push(input.audioBufferList, sampleTime: Double(packet * 480))
            let owned = try #require(try ring.pull())
            try writer.write(owned)
        }
        try writer.finish()
        let files = try AudioEpoch.chunks(in: root)
        var returned = [UInt32]()
        for url in files {
            let file = try AVAudioFile(forReading: url)
            try #require(file.processingFormat == ring.format)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: ring.format, frameCapacity: UInt32(file.length)))
            try file.read(into: buffer)
            let channels = try #require(buffer.floatChannelData)
            for i in 0..<Int(buffer.frameLength) {
                returned.append(channels[0][i].bitPattern)
                returned.append(channels[1][i].bitPattern)
            }
        }
        func sha(_ bits: [UInt32]) -> String {
            bits.withUnsafeBytes { SHA256.hash(data: Data($0)).map { String(format: "%02x", $0) }.joined() }
        }
        let mismatch = zip(original,returned).filter { $0 != $1 }.count + abs(original.count - returned.count)
        let before = sha(original), after = sha(returned)
        try #require(files.count == 2 && mismatch == 0 && before == after && ring.dropped == 0)
        try emit("T-A02-1", ["sampleMismatch": mismatch, "NS": processors.contains("NS"),
                            "AEC": processors.contains("AEC"), "AGC": processors.contains("AGC")],
                 ["path": "interleaved PCM through CaptureRing and ChunkWriter, no optional nodes",
                  "inputSHA256": before, "outputSHA256": after, "samples": original.count,
                  "frames": writer.written, "rate": ring.format.sampleRate, "chunks": files.count])
    }
}
