import Accelerate
import AVFoundation
import Synchronization

/// Developer-only measurements on opt-in file traces. No samples, embeddings
/// or identities are retained. Never run on the device callback. An energy
/// threshold gates only the optional spectral cue, never writer or ASR data.
package final class AcousticCues: Sendable {
    package struct Counts: Sendable {
        package var inspected = 0
        package var belowThreshold = 0
        package var analyzed = 0
        package var changes = 0
        package var failures = 0
        package var analyzerFrames = 0
        fileprivate var previous: Float?
    }

    private let counts = Mutex(Counts())
    private let channel: Int
    private let threshold: Float
    package var observation: Counts { counts.withLock { $0 } }

    package init(channel: Int = 0, threshold: Float = 0.01) {
        self.channel = channel
        self.threshold = threshold
    }

    /// A pitch shift is a candidate acoustic boundary, never a speaker label.
    /// Cap analysis at one 32 ms window per buffer at 16 kHz.
    func observe(_ pcm: AVAudioPCMBuffer) {
        counts.withLock { state in
            guard state.failures == 0 else { return }
            let frames = Int(pcm.frameLength)
            state.inspected += frames
            guard pcm.format.sampleRate == 16000, !pcm.format.isInterleaved,
                  (0..<Int(pcm.format.channelCount)).contains(channel),
                  let samples = pcm.floatChannelData?[channel], frames > 0 else {
                state.failures += 1
                return
            }
            var rms: Float = 0
            vDSP_rmsqv(samples, 1, &rms, vDSP_Length(frames))
            guard rms >= threshold else {
                state.belowThreshold += frames
                state.previous = nil
                return
            }
            guard frames >= 512 else { return }
            // Compare fixed-width windows at 80–320 Hz. Weakly periodic
            // material yields no pitch estimate.
            var power: Float = 0
            vDSP_svesq(samples, 1, &power, 312)
            guard power > 0 else { return }
            var best: Float = 0.7
            var pitch: Float?
            for lag in 50...200 {
                var dot: Float = 0, shifted: Float = 0
                vDSP_dotpr(samples, 1, samples + lag, 1, &dot, 312)
                vDSP_svesq(samples + lag, 1, &shifted, 312)
                guard shifted > 0 else { continue }
                let similarity = dot / sqrt(power * shifted)
                if similarity > best {
                    pitch = 16000 / Float(lag)
                    best = similarity
                }
            }
            state.analyzed += 1
            if let prior = state.previous, let pitch, abs(log2(pitch / prior)) > 0.5 {
                state.changes += 1
            }
            state.previous = pitch
        }
    }

    func submitted(_ frames: Int) { counts.withLock { $0.analyzerFrames += frames } }
}
