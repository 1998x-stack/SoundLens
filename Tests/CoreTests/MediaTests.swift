import AVFoundation
import CoreAudio
import Foundation
import Testing
@testable import Core

@Suite(.serialized)
struct MediaTests {
    private func localLecture(seconds: Double = 4) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let count = AVAudioFrameCount(seconds * 16_000)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
        buffer.frameLength = count
        let channel = try #require(buffer.floatChannelData?[0])
        for i in 0..<Int(count) { channel[i] = 0.001 * sin(Float(i) * 0.08) }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        file.close()
        return url
    }

    @Test func ownedPauseOnly() async throws {
        let lecture = try localLecture()
        let media = LecturePlayer(volume: 0)
        defer {
            media.stop()
            try? FileManager.default.removeItem(at: lecture)
        }
        var outcomes: [Bool] = []
        try media.prepare(lecture)
        #expect(media.isPrepared)
        #expect(!media.isPlaying)
        #expect(throws: LecturePlayer.Failure.self) { try media.toggle() }
        var pid = getpid()
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var process = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
            UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process)
        #expect(status == noErr)
        #expect(process != kAudioObjectUnknown)
        try media.arm()
        try await Task.sleep(for: .milliseconds(120))
        #expect(media.isPlaying)
        let token = try #require(media.suspend())
        #expect(!media.isPlaying)
        outcomes.append(try media.resume(token))
        #expect(try !media.resume(token))
        #expect(media.isPlaying)
        try media.toggle()
        #expect(!media.isPlaying)
        outcomes.append(try media.resume(media.suspend()))
        #expect(!media.isPlaying)
        try media.toggle()
        let replaced = try #require(media.suspend())
        try media.prepare(lecture)
        outcomes.append(try media.resume(replaced))
        #expect(!media.isPlaying)
        media.stop()
        let unsupported = LecturePlayer(volume: 0)
        outcomes.append(try unsupported.resume(unsupported.suspend()))
        #expect(!unsupported.isPrepared)
        print("Owned lecture, prior pause, replacement and unsupported resume decisions \(outcomes)")
        #expect(outcomes == [true, false, false, false])
    }

    @Test func stopAndManualChangeRevokeAutomaticResume() throws {
        let lecture = try localLecture()
        let media = LecturePlayer(volume: 0)
        defer {
            media.stop()
            try? FileManager.default.removeItem(at: lecture)
        }
        try media.prepare(lecture)
        try media.arm()
        let token = try #require(media.suspend())
        try media.toggle()
        try media.toggle()
        #expect(try !media.resume(token))
        #expect(!media.isPlaying)
        try media.toggle()
        let fresh = try #require(media.suspend())
        media.stop()
        #expect(try !media.resume(fresh))
        #expect(!media.isPrepared)
        #expect(throws: LecturePlayer.Failure.self) {
            try media.prepare(URL(string: "https://example.invalid/lecture")!)
        }
    }

    @Test func naturalEnd() async throws {
        let lecture = try localLecture(seconds: 0.25)
        let media = LecturePlayer(volume: 0)
        defer {
            media.stop()
            try? FileManager.default.removeItem(at: lecture)
        }
        try media.prepare(lecture)
        try media.arm()
        let deadline = ContinuousClock.now + .seconds(5)
        while !media.ended && !media.failed && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(media.ended)
        #expect(!media.failed)
        #expect(!media.isPlaying)
        #expect(media.suspend() == nil)
        #expect(throws: LecturePlayer.Failure.self) { try media.toggle() }
    }
}
