import AVFoundation
import Synchronization

/// Owned by SessionController. Only a local file the user selected is eligible
/// for transport control. Other apps and live sessions never receive commands.
public final class LecturePlayer {
    public struct PauseToken: Sendable, Equatable {
        fileprivate let playback: UUID
        fileprivate let pause: UUID
        fileprivate let time: TimeInterval
    }

    public enum Failure: LocalizedError {
        case notLocal, notReady, playback

        public var errorDescription: String? {
            switch self {
            case .notLocal: "Choose a local audio file."
            case .notReady: "The lecture is no longer ready to play."
            case .playback: "Could not play the lecture. Check the file and output device."
            }
        }
    }

    // The delegate never touches the owner's state. Replacing a player also
    // replaces its completion flag, so stale callbacks cannot end a new lecture.
    private nonisolated final class Completion: NSObject, AVAudioPlayerDelegate {
        let result = Atomic<Int>(0)
        nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
            result.store(flag ? 1 : -1, ordering: .releasing)
        }
        nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
            result.store(-1, ordering: .releasing)
        }
    }

    private var player: AVAudioPlayer?
    private var completion: Completion?
    private var playback = UUID()
    private var pending: PauseToken?
    private var armed = false
    private let volume: Float

    public var isPrepared: Bool { player != nil }
    public var isPlaying: Bool { player?.isPlaying == true }
    public var ended: Bool { completion?.result.load(ordering: .acquiring) == 1 }
    public var failed: Bool { completion?.result.load(ordering: .acquiring) == -1 }

    public init() { volume = 1 }
    init(volume: Float) { self.volume = volume }

    public func prepare(_ url: URL) throws {
        stop()
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw Failure.notLocal }
        let candidate = try AVAudioPlayer(contentsOf: url)
        let observer = Completion()
        candidate.delegate = observer
        candidate.volume = volume
        guard candidate.duration > 0, candidate.prepareToPlay() else { throw Failure.playback }
        completion = observer
        player = candidate
    }

    /// Called once after the process tap has been acquired and recording authorized.
    public func arm() throws {
        guard let player, !armed, !failed, !ended else { throw Failure.notReady }
        guard player.play() else { throw Failure.playback }
        armed = true
    }

    /// A pre-existing user pause never yields a resumption right.
    public func suspend() -> PauseToken? {
        guard let player, armed, player.isPlaying, !ended, !failed else { return nil }
        player.pause()
        guard !player.isPlaying, !ended, !failed else { return nil }
        let token = PauseToken(playback: playback, pause: UUID(), time: player.currentTime)
        pending = token
        return token
    }

    @discardableResult
    public func resume(_ token: PauseToken?) throws -> Bool {
        guard let token, token == pending, token.playback == playback else { return false }
        pending = nil
        guard let player, armed, !player.isPlaying, !ended, !failed,
              abs(player.currentTime - token.time) < 0.001 else { return false }
        guard player.play() else { throw Failure.playback }
        return true
    }

    /// Explicit transport intent supersedes any pending automatic resume.
    public func toggle() throws {
        pending = nil
        guard let player, armed, !ended, !failed else { throw Failure.notReady }
        if player.isPlaying { player.pause() }
        else if !player.play() { throw Failure.playback }
    }

    public func stop() {
        pending = nil
        playback = UUID()
        armed = false
        player?.delegate = nil
        player?.stop()
        player = nil
        completion = nil
    }
}
