import Foundation
import GRDB

/// A failure, in the few words a person can act on (A2).
///
/// Six error paths used to paste the raw error into the menu, so a busy database read
/// `SQLite error 5: database is locked - while executing DELETE …`, and the menu's 90-character
/// trim cut that in half. The raw error tells a reader nothing they can do; what they can do
/// depends on a handful of causes, and this names which one it was. Anything it does not
/// recognise is "something unexpected went wrong", and the raw error goes to the log at debug
/// level, where whoever is debugging can still find it.
///
/// The caller words the action, so the sentence reads `Couldn't delete the last hour: the
/// database was busy`. Nothing here quotes SQL, a path or a response body.
public enum ErrorSentence {
    /// What went wrong, as far as a person needs to know.
    public enum Cause: String, Sendable, Equatable, CaseIterable {
        /// Another connection held the lock (`SQLITE_BUSY`, `SQLITE_LOCKED`). Trying again
        /// usually works.
        case busy
        /// No room left on the volume (`SQLITE_FULL`, `ENOSPC`).
        case diskFull
        /// macOS said no (`EACCES`, `EPERM`, a read-only database).
        case accessRefused
        /// The folder or file is not there any more (`ENOENT`).
        case folderGone
        /// Anything else.
        case unexpected

        /// The clause after a colon: `the database was busy`.
        public var clause: String {
            switch self {
            case .busy: return L10n.string("the database was busy")
            case .diskFull: return L10n.string("the disk is full")
            case .accessRefused: return L10n.string("macOS refused access to the folder")
            case .folderGone: return L10n.string("the folder is gone")
            case .unexpected: return L10n.string("something unexpected went wrong")
            }
        }

        /// The same words standing alone, for a menu row's grey second line.
        public var standalone: String {
            switch self {
            case .busy: return L10n.string("The database was busy")
            case .diskFull: return L10n.string("The disk is full")
            case .accessRefused: return L10n.string("macOS refused access to the folder")
            case .folderGone: return L10n.string("The folder is gone")
            case .unexpected: return L10n.string("Something unexpected went wrong")
            }
        }
    }

    /// Which cause `error` is. `folder`, when given, settles the one SQLite answer that does not
    /// say which it means: "unable to open database file" is a folder that is gone or a folder
    /// macOS will not open, and only the folder itself can tell the two apart.
    public static func cause(
        of error: Error, folder: URL? = nil, fileManager: FileManager = .default
    ) -> Cause {
        if let database = error as? GRDB.DatabaseError {
            switch database.resultCode {
            case .SQLITE_BUSY, .SQLITE_LOCKED: return .busy
            case .SQLITE_FULL: return .diskFull
            case .SQLITE_PERM, .SQLITE_READONLY, .SQLITE_AUTH: return .accessRefused
            case .SQLITE_CANTOPEN:
                return folder.map { cause(ofUnopenable: $0, fileManager: fileManager) } ?? .unexpected
            default: return .unexpected
            }
        }
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain, let known = cause(posix: ns.code) { return known }
        if ns.domain == NSCocoaErrorDomain, let known = cause(cocoa: ns.code) { return known }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error {
            return cause(of: underlying, folder: folder, fileManager: fileManager)
        }
        return .unexpected
    }

    /// `the database was busy`, for the end of a sentence the caller starts.
    public static func clause(for error: Error, folder: URL? = nil) -> String {
        cause(of: error, folder: folder).clause
    }

    /// The last part of a folder, with its parent: `Worklens/data`, never the whole path. A
    /// path in a menu row is as wide as a window and says nothing the folder's name does not.
    public static func folderName(_ url: URL) -> String {
        let name = url.lastPathComponent
        let parent = url.deletingLastPathComponent().lastPathComponent
        guard !parent.isEmpty, parent != "/" else { return name }
        return "\(parent)/\(name)"
    }

    private static func cause(ofUnopenable folder: URL, fileManager: FileManager) -> Cause {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory) else {
            return .folderGone
        }
        return fileManager.isWritableFile(atPath: folder.path) ? .unexpected : .accessRefused
    }

    private static func cause(posix code: Int) -> Cause? {
        switch Int32(code) {
        case ENOSPC, EDQUOT: return .diskFull
        case EACCES, EPERM, EROFS: return .accessRefused
        case ENOENT, ENOTDIR: return .folderGone
        case EBUSY: return .busy
        default: return nil
        }
    }

    private static func cause(cocoa code: Int) -> Cause? {
        switch code {
        case NSFileWriteOutOfSpaceError: return .diskFull
        case NSFileReadNoPermissionError, NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError:
            return .accessRefused
        case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return .folderGone
        default: return nil
        }
    }
}
