import CryptoKit
import Darwin
import Foundation

package enum DurableFile {
    package enum Publication: Equatable, Sendable {
        case replace, create
    }

    package static func digest(_ file: URL) throws -> Data? {
        let handle: FileHandle
        do { handle = try FileInput.open(file).handle } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        defer { try? handle.close() }
        var hash = SHA256()
        while let bytes = try handle.read(upToCount: 1 << 20), !bytes.isEmpty { hash.update(data: bytes) }
        return Data(hash.finalize())
    }

    package static func synchronize(_ file: URL, directory: Bool = false) throws {
        let descriptor = open(file.path, O_RDONLY)
        guard descriptor >= 0 else { throw syncError(file, code: errno) }
        defer { close(descriptor) }
        while fsync(descriptor) != 0 {
            let code = errno
            if code != EINTR { throw syncError(file, code: code) }
        }
        if !directory {
            while fcntl(descriptor, F_FULLFSYNC) != 0 {
                let code = errno
                if code != EINTR { throw syncError(file, code: code) }
            }
        }
    }

    private static func syncError(_ file: URL, code: Int32) -> NSError {
        NSError(
            domain: NSPOSIXErrorDomain, code: Int(code),
            userInfo: [
                NSLocalizedDescriptionKey:
                    "Unable to synchronize \(file.lastPathComponent): \(String(cString: strerror(code)))"
            ])
    }

    package static func createDirectory(_ directory: URL) throws {
        let manager = FileManager.default
        var missing: [URL] = []
        var parent = directory.standardizedFileURL
        while !manager.fileExists(atPath: parent.path) {
            missing.append(parent)
            parent = parent.deletingLastPathComponent()
        }
        guard !missing.isEmpty else { return }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        for created in missing { try synchronize(created, directory: true) }
        try synchronize(parent, directory: true)
    }

    package static func write(_ data: Data, to file: URL, publication: Publication = .replace, checkDestination: () throws -> Void = {}) throws {
        let parent = file.deletingLastPathComponent()
        try createDirectory(parent)
        let temporary = parent.appendingPathComponent(".structura-write-\(getpid())-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try data.write(to: temporary, options: .withoutOverwriting)
        if publication == .replace, FileManager.default.fileExists(atPath: file.path),
            let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions]
        {
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: temporary.path)
        }
        try publish(temporary, to: file, publication: publication, checkDestination: checkDestination)
    }

    package static func remove(_ file: URL) throws {
        guard unlink(file.path) == 0 else {
            let code = errno
            throw NSError(
                domain: NSPOSIXErrorDomain, code: Int(code),
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Unable to remove \(file.lastPathComponent): \(String(cString: strerror(code)))"
                ])
        }
        try synchronize(file.deletingLastPathComponent(), directory: true)
    }

    package static func removeAbandonedWrites(in directory: URL) throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files where file.lastPathComponent.hasPrefix(".structura-write-") {
            let parts = file.lastPathComponent.dropFirst(".structura-write-".count).split(separator: "-", maxSplits: 1)
            guard parts.count == 2, let process = Int32(parts[0]), process > 0, UUID(uuidString: String(parts[1])) != nil,
                kill(process, 0) == -1, errno == ESRCH
            else { continue }
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            try remove(file)
        }
    }

    package static func publish(
        _ temporary: URL, to target: URL, publication: Publication = .replace, directory: Bool = false, checkDestination: () throws -> Void = {}
    ) throws {
        try synchronize(temporary, directory: directory)
        try checkDestination()
        let result =
            publication == .create
            ? renameatx_np(AT_FDCWD, temporary.path, AT_FDCWD, target.path, UInt32(RENAME_EXCL))
            : rename(temporary.path, target.path)
        guard result == 0 else {
            let code = errno
            throw NSError(
                domain: NSPOSIXErrorDomain, code: Int(code),
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Unable to publish \(target.lastPathComponent): \(String(cString: strerror(code)))"
                ])
        }
        try synchronize(target.deletingLastPathComponent(), directory: true)
    }
}
