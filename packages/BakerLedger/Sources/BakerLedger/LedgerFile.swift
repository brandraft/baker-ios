import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

struct LedgerFileStamp: Equatable {
    let size: Int64
    let modified: Duration
    let inode: UInt64

    private init(_ info: stat) {
        size = Int64(info.st_size)
        inode = UInt64(info.st_ino)
        #if canImport(Darwin)
        let time = info.st_mtimespec
        #else
        let time = info.st_mtim
        #endif
        modified = .seconds(time.tv_sec) + .nanoseconds(time.tv_nsec)
    }

    static func at(_ url: URL) throws -> Self? {
        var info = stat()
        guard stat(url.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw posixError()
        }
        return Self(info)
    }

    private static func of(_ handle: FileHandle) throws -> Self {
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0 else { throw posixError() }
        return Self(info)
    }

    /// Bind the bytes and stamp to the same inode even if the path changes during open.
    static func read(_ url: URL) throws -> (data: Data, stamp: Self?)? {
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            throw posixError()
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        let before = try of(handle)
        let data = try handle.readToEnd() ?? Data()
        let after = try of(handle)
        return (data, before == after ? after : nil)
    }

    // Directory locks keep a second store opening this diary from sweeping a live writer's temp file.
    static func removeStaleTemporaryFiles(in directory: URL) {
        let fd = open(directory.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0,
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where name.hasPrefix(".ledger-") && name.hasSuffix(".tmp") {
            let path = directory.appendingPathComponent(name).path
            _ = unlink(path)
        }
    }

    static func replace(_ url: URL, with data: Data, checkingDestination: () throws -> Void) throws -> Self {
        let temp = url.deletingLastPathComponent().appendingPathComponent(".ledger-\(UUID().uuidString).tmp")
        let fd = open(url.deletingLastPathComponent().path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw posixError() }
        defer { close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            guard errno == EINTR else { throw posixError() }
        }
        var renamed = false
        defer { if !renamed { try? FileManager.default.removeItem(at: temp) } }
        // Match the original atomic write: same-directory rename, without fsync.
        try data.write(to: temp, options: .withoutOverwriting)
        guard let stamp = try at(temp) else { throw POSIXError(.ENOENT) }
        try checkingDestination()
        guard rename(temp.path, url.path) == 0 else { throw posixError() }
        renamed = true
        // A later replacement has its own inode. Never adopt a stamp by looking up the final path.
        return stamp
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
