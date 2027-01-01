import AVFoundation
import Speech
import os

/// The converter retains its resampling state for exactly one physical epoch.
/// It is only called by the disk writer, never by either audio callback.
final class StreamingConverter {
    private let converter: AVAudioConverter
    private let capacity: AVAudioFrameCount

    init(from input: AVAudioFormat, to output: AVAudioFormat) throws {
        guard let converter = AVAudioConverter(from: input, to: output) else {
            throw AudioFault.format
        }
        self.converter = converter
        self.capacity = AVAudioFrameCount(output.sampleRate / 10)
    }

    // A nil buffer is the one explicit end-of-input flush.
    func convert(_ buffer: AVAudioPCMBuffer?) throws -> [AnalyzerInput] {
        // The Sendable input block is only valid within convert(). This slot
        // transfers each buffer once even if the converter calls back repeatedly.
        let slot = OSAllocatedUnfairLock(uncheckedState: buffer)
        let finishing = buffer == nil
        var inputs: [AnalyzerInput] = []
        while true {
            guard let out = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity)
            else { throw AudioFault.format }
            var error: NSError?
            let status = converter.convert(to: out, error: &error) { _, state in
                slot.withLockUnchecked { value in
                    if let supplied = value {
                        value = nil
                        state.pointee = .haveData
                        return supplied
                    }
                    state.pointee = finishing ? .endOfStream : .noDataNow
                    return nil
                }
            }
            guard error == nil, status != .error else { throw AudioFault.format }
            if out.frameLength > 0 { inputs.append(AnalyzerInput(buffer: out)) }
            if status == .endOfStream || status == .inputRanDry { return inputs }
            guard out.frameLength > 0 else { throw AudioFault.format }
        }
    }
}

// Backpressure is per producer (one speech reader, one level reader, one writer).
// Keep asynchronous sink calls ordered even if the client suspends to commit SQL.
actor EventDelivery {
    typealias Sink = @Sendable (AudioEpoch.Event) async throws -> Void
    private let sink: Sink
    private var tail: Task<Void, Error>?

    init(_ sink: @escaping Sink) { self.sink = sink }

    func send(_ event: AudioEpoch.Event) async throws {
        let next = Task { [tail, sink] in
            _ = await tail?.result
            try await sink(event)
        }
        tail = next
        do { try await next.value }
        catch { throw AudioFault.sink }
    }
}
