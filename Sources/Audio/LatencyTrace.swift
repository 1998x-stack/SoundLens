import Foundation
import Synchronization

/// One opt-in trace per recording. Retain first observations only. Never called
/// from device callbacks and never receives transcript text or device IDs.
public final class LatencyTrace: Sendable {
    public enum Stage: String, Sendable {
        case session, epoch, assets, format, analyzerInit, prepared, started
        case acquiring, acquired, buffer, converting, converted, input
        case partial, projected, main, drawn, panelVisible, visible, final, persisted, finished
    }

    private struct State {
        var times: [String:Double] = ["intent": 0]
        var frames: Int64 = 0
        var dropped = 0
        var depth = 0
        var high = 0
        var retries = 0
    }
    private let origin = ContinuousClock.now
    private let state = Mutex(State())

    package let cues: AcousticCues?
    // Used to observe the real asynchronous final-reader lifetime on file replay.
    package let afterFinal: (@Sendable () async -> Void)?

    public init() { cues = nil; afterFinal = nil }

    package init(cues: AcousticCues, afterFinal: (@Sendable () async -> Void)? = nil) {
        self.cues = cues
        self.afterFinal = afterFinal
    }

    public func mark(_ stage: Stage) {
        state.withLock { value in
            guard value.times[stage.rawValue] == nil else { return }
            let time = origin.duration(to: .now).components
            value.times[stage.rawValue] = Double(time.seconds) + Double(time.attoseconds) / 1e18
        }
    }

    func wrote(frames: Int64) { state.withLock { $0.frames += frames } }
    func lost(buffers: Int) { state.withLock { $0.dropped += buffers } }
    func retried() { state.withLock { $0.retries += 1 } }
    func enqueued(depth: Int) {
        state.withLock {
            $0.depth = depth
            $0.high = max($0.high, depth)
        }
    }

    public var timestamps: [String:Double] { state.withLock { $0.times } }

    /// Depth after the latest successful yield, not a sample of the consumer.
    public var counters: [String:Int64] {
        state.withLock {
            ["queueDepth": Int64($0.depth), "queueHighWater": Int64($0.high),
             "retries": Int64($0.retries), "frames": $0.frames, "droppedBuffers": Int64($0.dropped)]
        }
    }
}
