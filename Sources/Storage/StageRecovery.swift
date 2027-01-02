import Foundation

extension Library {
    /// Called once under the application's exclusive instance lock, before
    /// opening a library or starting a backup. Other library readers must
    /// never infer that an active backup is abandoned.
    @discardableResult
    public static func removeInterruptedStages(in root: URL) throws -> Int {
        let fm = FileManager.default
        let allowed: Set<String> = ["library.sqlite3", "library.sqlite3-wal",
                                    "library.sqlite3-shm", "library.sqlite3-journal"]
        var removed = 0
        for name in try fm.contentsOfDirectory(atPath: root.path) where name.hasPrefix("stage-") {
            guard let id = UUID(uuidString: String(name.dropFirst(6))),
                  name == "stage-" + id.uuidString else { continue }
            let folder = root.appendingPathComponent(name)
            guard try fm.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType == .typeDirectory
            else { continue }
            let names = try fm.contentsOfDirectory(atPath: folder.path)
            guard allowed.isSuperset(of: names) else { continue }
            let files = names.map { folder.appendingPathComponent($0) }
            guard try files.allSatisfy({
                try fm.attributesOfItem(atPath: $0.path)[.type] as? FileAttributeType == .typeRegular
            }) else { continue }
            for path in files { try fm.removeItem(at: path) }
            guard rmdir(folder.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            removed += 1
        }
        return removed
    }
}
