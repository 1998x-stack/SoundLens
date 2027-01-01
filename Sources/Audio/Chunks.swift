import AVFoundation
import CryptoKit

/// File-first journal. A numbered metadata record is the commit point for a
/// chunk. A final count distinguishes a clean close from an interrupted epoch.
final class ChunkWriter {
    private struct Record: Codable {
        let sequence: Int
        let startFrame: Int64
        let frames: Int64
        let sampleRate: Double
        let channels: UInt32
        let digest: Data
    }

    let folder: URL
    private let format: AVAudioFormat
    private let chunkFrames: Int64
    private var output: AVAudioFile?
    private var start: Int64 = 0
    private var synced: Int64 = 0
    private var sequence = 0
    private(set) var written: Int64 = 0

    static func checkSpace(_ folder: URL) throws {
        let disk = try FileManager.default.attributesOfFileSystem(forPath: folder.path)
        guard let free = disk[.systemFreeSize] as? NSNumber, free.int64Value >= 64 << 20
        else { throw AudioFault.disk }
    }

    static func prepare(_ folder: URL) throws {
        guard folder.isFileURL else { throw AudioFault.folder }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let attrs = try folder.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard attrs.isDirectory == true, attrs.isSymbolicLink != true,
              try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty
        else { throw AudioFault.folder }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try checkSpace(folder)
    }

    init(folder: URL, format: AVAudioFormat, seconds: Int64 = 10) {
        self.folder = folder
        self.format = format
        self.chunkFrames = Int64(format.sampleRate) * seconds
    }

    private static func name(_ seq: Int) -> String { String(format: "%08d", seq) }

    private var staging: URL {
        folder.appendingPathComponent(Self.name(sequence) + ".partial.caf")
    }

    private static func hash(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var sha = SHA256()
        while let block = try file.read(upToCount: 256 << 10), !block.isEmpty {
            sha.update(data: block)
        }
        return Data(sha.finalize())
    }

    private func sync(_ url: URL) throws {
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.synchronize()
    }

    func write(_ buffer: AVAudioPCMBuffer) throws {
        if output == nil {
            try Self.checkSpace(folder)
            output = try AVAudioFile(forWriting: staging, settings: format.settings)
        }
        guard let output else { throw AudioFault.archive }
        try output.write(from: buffer)
        written += Int64(buffer.frameLength)
        if written - start >= chunkFrames {
            try seal()
        } else if written - synced >= Int64(format.sampleRate) {
            try sync(staging)
            synced = written
            try Self.checkSpace(folder)
        }
    }

    private func publish(_ data: Data, at url: URL) throws {
        try data.write(to: url, options: .atomic)
        try sync(url)
        let dir = open(folder.path, O_RDONLY | O_DIRECTORY)
        guard dir >= 0 else { throw AudioFault.archive }
        defer { close(dir) }
        guard fsync(dir) == 0 else { throw AudioFault.archive }
    }

    private func seal() throws {
        guard let output else { return }
        output.close()
        self.output = nil
        try sync(staging)
        let item = Record(sequence: sequence, startFrame: start, frames: written - start,
                          sampleRate: format.sampleRate, channels: format.channelCount,
                          digest: try Self.hash(staging))
        let prefix = folder.appendingPathComponent(Self.name(sequence))
        try FileManager.default.moveItem(at: staging, to: prefix.appendingPathExtension("caf"))
        try publish(JSONEncoder().encode(item), at: prefix.appendingPathExtension("json"))
        start = written
        synced = written
        sequence += 1
    }

    func finish() throws {
        try seal()
        try publish(JSONEncoder().encode(sequence), at: folder.appendingPathComponent("count"))
    }

    private static func validate(_ url: URL, maxBytes: Int) throws {
        let attrs = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true,
              let size = attrs.fileSize, size > 0, size <= maxBytes else { throw AudioFault.archive }
    }

    /// Only return complete, committed PCM files. If interrupted, the caller
    /// must keep the incomplete marker visible even when a prefix is readable.
    static func chunks(in folder: URL) throws -> [URL] {
        let attrs = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attrs.isDirectory == true, attrs.isSymbolicLink != true else { throw AudioFault.folder }
        let entries = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let count = entries.filter { $0.hasSuffix(".json") }.count
        guard count <= 100_000 else { throw AudioFault.archive }
        if entries.contains("count") {
            let marker = folder.appendingPathComponent("count")
            try validate(marker, maxBytes: 16)
            guard try JSONDecoder().decode(Int.self, from: Data(contentsOf: marker)) == count,
                  entries.count == count * 2 + 1 else { throw AudioFault.archive }
        }
        var start: Int64 = 0
        var format: AVAudioFormat?
        return try (0..<count).map { sequence in
            let prefix = folder.appendingPathComponent(name(sequence))
            let url = prefix.appendingPathExtension("caf")
            let metadata = prefix.appendingPathExtension("json")
            try validate(metadata, maxBytes: 1024)
            try validate(url, maxBytes: 80 << 20)
            let item = try JSONDecoder().decode(Record.self, from: Data(contentsOf: metadata))
            guard item.sequence == sequence, item.startFrame == start,
                  item.digest == (try hash(url)) else { throw AudioFault.archive }
            let file = try AVAudioFile(forReading: url)
            guard file.length == item.frames, item.frames > 0, item.frames <= 2_000_000,
                  file.processingFormat.sampleRate == item.sampleRate,
                  file.processingFormat.channelCount == item.channels,
                  format == nil || format == file.processingFormat else { throw AudioFault.archive }
            format = file.processingFormat
            start += file.length
            return url
        }
    }
}
