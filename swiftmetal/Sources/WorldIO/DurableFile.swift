import Foundation
import CryptoKit
import Darwin

enum DurableFile {
    static func digest(_ file: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let bytes = try handle.read(upToCount: 1 << 20),!bytes.isEmpty { hash.update(data: bytes) }
        return Data(hash.finalize())
    }

    static func synchronize(_ file: URL,directory: Bool = false) throws {
        let descriptor = open(file.path,O_RDONLY)
        guard descriptor >= 0 else { throw syncError(file,code: errno) }
        defer { close(descriptor) }
        while fsync(descriptor) != 0 {
            let code = errno
            if code != EINTR { throw syncError(file,code: code) }
        }
        if !directory {
            while fcntl(descriptor,F_FULLFSYNC) != 0 {
                let code = errno
                if code != EINTR { throw syncError(file,code: code) }
            }
        }
    }

    private static func syncError(_ file: URL,code: Int32) -> NSError {
        NSError(domain: NSPOSIXErrorDomain,code: Int(code),userInfo: [NSLocalizedDescriptionKey:
            "Unable to synchronize \(file.lastPathComponent): \(String(cString: strerror(code)))"])
    }

    static func createDirectory(_ directory: URL) throws {
        let manager = FileManager.default
        var missing: [URL] = [],parent = directory.standardizedFileURL
        while !manager.fileExists(atPath: parent.path) {
            missing.append(parent)
            parent = parent.deletingLastPathComponent()
        }
        guard !missing.isEmpty else { return }
        try manager.createDirectory(at: directory,withIntermediateDirectories: true)
        for created in missing { try synchronize(created,directory: true) }
        try synchronize(parent,directory: true)
    }

    static func write(_ data: Data,to file: URL) throws {
        try createDirectory(file.deletingLastPathComponent())
        try data.write(to: file,options: .atomic)
        try synchronize(file); try synchronize(file.deletingLastPathComponent(),directory: true)
    }

    static func install(_ source: URL,to target: URL) throws {
        let manager = FileManager.default,parent = target.deletingLastPathComponent()
        try createDirectory(parent)
        let temporary = parent.appendingPathComponent(".structura-install-"+UUID().uuidString)
        defer { try? manager.removeItem(at: temporary) }
        try manager.copyItem(at: source,to: temporary)
        try synchronize(temporary)
        guard rename(temporary.path,target.path) == 0 else {
            let code = errno
            throw NSError(domain: NSPOSIXErrorDomain,code: Int(code),userInfo: [NSLocalizedDescriptionKey:
                "Unable to replace \(target.lastPathComponent): \(String(cString: strerror(code)))"])
        }
        try synchronize(parent,directory: true)
    }
}
