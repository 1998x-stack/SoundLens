import Audio
import Foundation
import Storage

public struct AudioFiles: Sendable {
    public let url: URL
    public init(root: URL) throws {
        var location = root.appendingPathComponent("Audio", isDirectory: true)
        try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try location.setResourceValues(values)
        url = location
    }

    public func chunks(_ id: String) throws -> [URL] {
        guard UUID(uuidString: id)?.uuidString == id else { throw CocoaError(.fileReadInvalidFileName) }
        return try AudioEpoch.chunks(in: url.appendingPathComponent(id))
    }

    public func discard(_ source: SourceInfo) throws {
        guard !source.retain, source.incomplete, UUID(uuidString: source.id)?.uuidString == source.id
        else { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.removeItem(at: url.appendingPathComponent(source.id))
    }

    // Run only during startup or exclusive maintenance. Never follow a restored path.
    public func reconcile(_ sources: [SourceInfo], now: Date = Date()) throws -> [SourceInfo] {
        let files = FileManager.default
        let known = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0) })
        var pending = [SourceInfo]()
        for path in try files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
            let id = path.lastPathComponent
            guard UUID(uuidString: id)?.uuidString == id else { continue }
            let info = try path.resourceValues(forKeys: [.isSymbolicLinkKey, .contentModificationDateKey])
            guard info.isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
            if let source = known[id] {
                if source.retain { continue }
                if source.incomplete, let date = info.contentModificationDate,
                   now.timeIntervalSince(date) < 86400 {
                    pending.append(source)
                    continue
                }
            }
            try files.removeItem(at: path)
        }
        return pending
    }
}
