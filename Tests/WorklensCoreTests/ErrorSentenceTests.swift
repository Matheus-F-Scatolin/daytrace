import Foundation
import GRDB
import Testing
@testable import WorklensCore

@Suite("Error sentences (A2)")
struct ErrorSentenceTests {
    /// A real GRDB error, thrown by SQLite itself, so the test sees the shape the app sees.
    private func sqliteError(_ code: ResultCode) -> Error {
        GRDB.DatabaseError(resultCode: code, message: "database is locked", sql: "DELETE FROM frames WHERE captured_at >= ?")
    }

    @Test("SQLite's codes become the cause a person can act on")
    func sqliteCodes() {
        #expect(ErrorSentence.cause(of: sqliteError(.SQLITE_BUSY)) == .busy)
        #expect(ErrorSentence.cause(of: sqliteError(.SQLITE_LOCKED)) == .busy)
        #expect(ErrorSentence.cause(of: sqliteError(.SQLITE_BUSY_TIMEOUT)) == .busy)
        #expect(ErrorSentence.cause(of: sqliteError(.SQLITE_FULL)) == .diskFull)
        #expect(ErrorSentence.cause(of: sqliteError(.SQLITE_READONLY)) == .accessRefused)
        #expect(ErrorSentence.cause(of: sqliteError(.SQLITE_PERM)) == .accessRefused)
        #expect(ErrorSentence.cause(of: sqliteError(.SQLITE_CORRUPT)) == .unexpected)
    }

    @Test("a real busy database, held by another writer, reads as busy")
    func realBusyDatabase() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("error-sentence-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("db.sqlite").path
        let holder = try DatabaseQueue(path: path)
        try holder.write { try $0.execute(sql: "CREATE TABLE t (x INTEGER)") }
        var config = Configuration()
        config.busyMode = .immediateError
        let other = try DatabaseQueue(path: path, configuration: config)
        var thrown: Error?
        try holder.inDatabase { db in
            try db.execute(sql: "BEGIN EXCLUSIVE")
            do { try other.write { try $0.execute(sql: "INSERT INTO t VALUES (1)") } } catch { thrown = error }
            try db.execute(sql: "COMMIT")
        }
        let error = try #require(thrown)
        #expect(ErrorSentence.cause(of: error) == .busy)
        #expect(ErrorSentence.clause(for: error) == "the database was busy")
    }

    @Test("an unopenable database is a gone folder or a refused one, decided by the folder")
    func cantOpen() throws {
        let gone = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/data")
        #expect(ErrorSentence.cause(of: sqliteError(.SQLITE_CANTOPEN), folder: gone) == .folderGone)
        #expect(ErrorSentence.cause(of: sqliteError(.SQLITE_CANTOPEN)) == .unexpected)
    }

    @Test("POSIX and Cocoa file errors, wrapped or not")
    func fileErrors() {
        #expect(ErrorSentence.cause(of: POSIXError(.ENOSPC)) == .diskFull)
        #expect(ErrorSentence.cause(of: POSIXError(.EACCES)) == .accessRefused)
        #expect(ErrorSentence.cause(of: POSIXError(.EPERM)) == .accessRefused)
        #expect(ErrorSentence.cause(of: POSIXError(.ENOENT)) == .folderGone)
        #expect(ErrorSentence.cause(of: CocoaError(.fileWriteOutOfSpace)) == .diskFull)
        #expect(ErrorSentence.cause(of: CocoaError(.fileWriteNoPermission)) == .accessRefused)
        #expect(ErrorSentence.cause(of: CocoaError(.fileNoSuchFile)) == .folderGone)
        let wrapped = NSError(
            domain: NSCocoaErrorDomain, code: 512,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))])
        #expect(ErrorSentence.cause(of: wrapped) == .accessRefused)
        #expect(ErrorSentence.cause(of: URLError(.timedOut)) == .unexpected)
    }

    @Test("no clause quotes SQL, a code or a path, and each fits a menu subtitle")
    func clausesArePlain() {
        for cause in ErrorSentence.Cause.allCases {
            for words in [cause.clause, cause.standalone] {
                #expect(!words.contains("SQL"))
                #expect(!words.contains("/"))
                #expect(words.allSatisfy { !$0.isNumber })
                #expect(words.count <= MenuLine.titleLimit)
            }
        }
    }

    @Test("a folder is named by its last part and its parent, never the whole path")
    func folderName() {
        let url = URL(fileURLWithPath: "/Users/you/Library/Application Support/Worklens/data")
        #expect(ErrorSentence.folderName(url) == "Worklens/data")
        #expect(ErrorSentence.folderName(URL(fileURLWithPath: "/data")) == "data")
    }
}

@Suite("Menu lines (A2)")
struct MenuLineTests {
    @Test("an unwritten sentence splits at its first colon, without the full stop")
    func splitting() {
        let line = MenuLine.splitting("Could not relaunch: the app bundle is missing.")
        #expect(line.title == "Could not relaunch")
        #expect(line.subtitle == "The app bundle is missing")
        #expect(MenuLine.splitting("No data directory is open.") == MenuLine(title: "No data directory is open"))
        #expect(MenuLine.splitting("Failed: macOS said no").subtitle == "macOS said no")
    }

    @Test("a long sentence never stretches the menu")
    func longSentence() {
        let long = String(repeating: "word ", count: 40)
        let line = MenuLine.splitting(long)
        #expect(line.title.count <= MenuLine.fallbackLimit)
    }

    @Test("a notice's menu line is the caller's own, or the split sentence")
    func noticeMenuLine() throws {
        let written = Notice(
            kind: .problem, message: "Couldn't delete the last hour: the database was busy",
            action: .tryAgain,
            menu: MenuLine(title: "Couldn't delete the last hour", subtitle: "The database was busy"))
        #expect(written.menuLine.subtitle == "The database was busy")
        let unwritten = Notice(kind: .problem, message: "Could not relaunch: no bundle.")
        #expect(unwritten.menuLine == MenuLine(title: "Could not relaunch", subtitle: "No bundle"))

        let data = try JSONEncoder().encode([written, unwritten])
        let decoded = try JSONDecoder().decode([Notice].self, from: data)
        #expect(decoded == [written, unwritten])
    }

    @Test("a log stored before menu lines existed still decodes")
    func oldLogDecodes() throws {
        let json = #"[{"id":"7F0C5A62-3A6B-4B3C-9C51-2D7A0C8E1F11","kind":"problem","message":"Sync failed: offline","at":0}]"#
        let decoded = try JSONDecoder().decode([Notice].self, from: Data(json.utf8))
        #expect(decoded.first?.menu == nil)
        #expect(decoded.first?.menuLine.title == "Sync failed")
    }

    @Test("the menu shows the problem as two lines, not the sentence trimmed in half")
    func menuModelUsesMenuLine() {
        var state = MenuState(scheduler: .running)
        state.notices = [Notice(
            kind: .problem, message: "Couldn't free disk space: macOS refused access to the folder",
            action: .tryAgain,
            menu: MenuLine(title: "Couldn't free disk space", subtitle: "macOS refused access to the folder"))]
        let menu = MenuModel(state: state)
        #expect(menu.problemMenu?.title == "Couldn't free disk space")
        #expect(menu.problemMenu?.subtitle == "macOS refused access to the folder")
        #expect(menu.problem?.action == .tryAgain)
    }
}
