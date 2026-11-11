import CryptoKit
import Darwin
import FileIO
import Formats
import Foundation
import JigsawCore
import WorldFiles
import WorldModel

package enum JigsawWorldCopy {
    private struct SessionLock {
        let handle: FileHandle
        let info: stat

        init(_ file: URL) throws {
            let handle = try FileInput.open(file, followingSymlinks: false).handle
            do {
                var info = stat()
                guard fstat(handle.fileDescriptor, &info) == 0 else { throw WorldError.invalid("Cannot inspect the Minecraft world lock") }
                var lock = flock(l_start: 0, l_len: 0, l_pid: 0, l_type: Int16(F_RDLCK), l_whence: Int16(SEEK_SET))
                guard fcntl(handle.fileDescriptor, F_SETLK, &lock) != -1 else {
                    throw WorldError.invalid("Close this world in Minecraft before copying it for a test")
                }
                self.handle = handle
                self.info = info
            } catch {
                try? handle.close()
                throw error
            }
        }

        func matches(_ other: stat) -> Bool { info.st_dev == other.st_dev && info.st_ino == other.st_ino }
    }

    package static func copy(_ source: URL, to destination: URL, check: () throws -> Void = {}) throws -> [String: String] {
        try check()
        guard try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw WorldError.invalid("Choose a regular source world") }
        let source = source.standardizedFileURL.resolvingSymlinksInPath()
        guard !destination.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(source.path + "/"),
            !FileManager.default.fileExists(atPath: destination.path)
        else { throw WorldError.invalid("Choose a regular source world and a new, separate test directory") }
        let lock: SessionLock?
        do { lock = try SessionLock(source.appendingPathComponent("session.lock")) } catch CocoaError.fileReadNoSuchFile { lock = nil }
        defer { try? lock?.handle.close() }
        let level = try WorldMetadata.read(source.appendingPathComponent("level.dat"))
        guard level["Data"]?["DataVersion"]?.integer == JigsawProfile.dataVersion else {
            throw WorldError.invalid("Terrain-copy tests require a Minecraft 1.21.1 world; the source will not be upgraded")
        }
        let before = try inventory(source, lock: lock, check: check)
        guard (lock != nil) == (before["session.lock"] != nil) else { throw WorldError.invalid("The Minecraft world lock changed during its snapshot") }
        try DurableFile.createDirectory(destination)
        for path in before.keys.sorted() where path != "session.lock" {
            try check()
            let target = destination.appendingPathComponent(path)
            try DurableFile.createDirectory(target.deletingLastPathComponent())
            try FileManager.default.copyItem(at: source.appendingPathComponent(path), to: target)
        }
        guard try inventory(source, lock: lock, check: check) == before else {
            throw WorldError.invalid("The source world changed while it was being copied; discard this test copy")
        }
        let after = try inventory(destination, check: check)
        guard after == before.filter({ $0.key != "session.lock" }) else { throw WorldError.invalid("The test copy does not match its read-only source") }
        return before
    }

    package static func inventory(_ directory: URL, check: () throws -> Void = {}) throws -> [String: String] {
        try inventory(directory, lock: nil, check: check)
    }

    private static func inventory(_ directory: URL, lock: SessionLock?, check: () throws -> Void) throws -> [String: String] {
        let directory = directory.standardizedFileURL.resolvingSymlinksInPath()
        var failure: Error?
        guard
            let enumerator = FileManager.default.enumerator(
                at: directory, includingPropertiesForKeys: nil, options: [],
                errorHandler: { _, error in
                    failure = error
                    return false
                })
        else { throw WorldError.invalid("Cannot enumerate the test world") }
        var result: [String: String] = [:]
        var total = 0
        var entries = 0
        for case let file as URL in enumerator {
            try check()
            entries += 1
            var info = stat()
            guard lstat(file.path, &info) == 0 else { throw WorldError.invalid("Cannot inspect the test world: " + String(cString: strerror(errno))) }
            let type = info.st_mode & UInt16(S_IFMT)
            guard entries <= 65_536, type == UInt16(S_IFREG) || type == UInt16(S_IFDIR) else {
                throw WorldError.invalid("Test worlds must contain at most 65536 regular entries, with no symbolic links")
            }
            if type == UInt16(S_IFREG) {
                guard info.st_size >= 0, info.st_size <= Int64((4 << 30) - total) else {
                    throw WorldError.invalid("The test world exceeds the 4 GiB copy budget")
                }
                total += Int(info.st_size)
                let prefix = directory.path + "/"
                let resolved = file.resolvingSymlinksInPath().path
                guard resolved.hasPrefix(prefix) else { throw WorldError.invalid("A world entry escaped its source directory") }
                let relative = String(resolved.dropFirst(prefix.count))
                try JigsawProjectFiles.validateRelativePath(relative)
                let input: FileHandle
                if let lock, lock.matches(info) {
                    guard relative == "session.lock" else { throw WorldError.invalid("Test world entries must not share the Minecraft session lock") }
                    input = lock.handle
                    try input.seek(toOffset: 0)
                } else {
                    guard lock == nil || relative != "session.lock" else { throw WorldError.invalid("The Minecraft world lock changed during its snapshot") }
                    input = try FileInput.open(file, followingSymlinks: false).handle
                }
                defer { if input !== lock?.handle { try? input.close() } }
                var digest = SHA256()
                var read = 0
                while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
                    try check()
                    read += chunk.count
                    guard read <= info.st_size else { throw WorldError.invalid("The source world changed during its snapshot") }
                    digest.update(data: chunk)
                }
                guard read == info.st_size else { throw WorldError.invalid("The source world changed during its snapshot") }
                result[relative] = digest.finalize().map { String(format: "%02x", $0) }.joined()
            }
        }
        if let failure { throw failure }
        return result
    }
}
