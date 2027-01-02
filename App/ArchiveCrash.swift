import Foundation
import GRDB

// Compiled only in a private copy of Storage by App/archive.py.
@main enum ArchiveCrash {
    static func cut(_ point: String) {
        guard CommandLine.arguments[1] == point else { return }
        kill(getpid(), SIGKILL)
        exit(30)
    }

    static func seed(_ store: Library, _ name: String) throws {
        try store.begin(session: name, segment: "part", retain: false)
        try store.openSource(session: name, source: "a", epoch: 1, kind: "external", at: 0, thought: false)
        try store.append(session: name, source: "a", event: "1", start: 0, end: 1, text: name)
        try store.finish(session: name, at: 1, incomplete: false)
    }

    static func verify(_ store: Library, _ expected: String) throws {
        guard try store.sessions().map(\.id) == [expected],
              try store.search(expected).map(\.session) == [expected],
              try store.search(expected == "previous" ? "incoming" : "previous").isEmpty
        else { exit(32) }
        try store.pool.write { db in
            guard try String.fetchAll(db, sql: "PRAGMA integrity_check") == ["ok"],
                  try Row.fetchOne(db, sql: "PRAGMA foreign_key_check") == nil else { exit(33) }
            try db.execute(sql: "INSERT INTO search_fts(search_fts,rank) VALUES('integrity-check',1)")
        }
    }

    static func main() throws {
        guard CommandLine.arguments.count == 3 else { exit(64) }
        let dir = URL(filePath: CommandLine.arguments[2], directoryHint: .isDirectory)
        if CommandLine.arguments[1] == "clean" {
            let first = try ["live","incoming"].map { try Library.removeInterruptedStages(in: dir.appending(path: $0)) }
            let second = try ["live","incoming"].map { try Library.removeInterruptedStages(in: dir.appending(path: $0)) }
            guard first.reduce(0,+) == 1, second == [0,0] else { exit(35) }
            return
        }
        let live = try Library(root: dir.appending(path: "live"))
        let zip = dir.appending(path: "saved.zip")
        let next = dir.appending(path: "new.zip")
        switch CommandLine.arguments[1] {
        case "setup":
            try seed(live, "previous")
            try live.backup(to: zip)
            let incoming = try Library(root: dir.appending(path: "incoming"))
            try seed(incoming, "incoming")
            try incoming.backup(to: next)
        case "publish":
            let incoming = try Library(root: dir.appending(path: "incoming"))
            try incoming.backup(to: zip)
        case "check":
            try verify(live, "previous")
            let restored = try Library(root: dir.appending(path: "restored"))
            try restored.restore(from: zip)
            try verify(restored, "previous")
        case "retry", "midway", "staged", "committed":
            try live.restore(from: next)
            try verify(live, "incoming")
        case "reopen":
            try verify(live, "incoming")
        default: exit(64)
        }
    }
}
