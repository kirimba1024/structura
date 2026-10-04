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
        guard descriptor >= 0 else { throw WorldError.invalid("Unable to synchronize \(file.lastPathComponent)") }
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

    private static func syncError(_ file: URL,code: Int32) -> WorldError {
        .invalid("Unable to synchronize \(file.lastPathComponent): \(String(cString: strerror(code)))")
    }

    static func write(_ data: Data,to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),withIntermediateDirectories: true)
        try data.write(to: file,options: .atomic)
        try synchronize(file); try synchronize(file.deletingLastPathComponent(),directory: true)
    }

    static func install(_ source: URL,to target: URL) throws {
        let manager = FileManager.default,parent = target.deletingLastPathComponent()
        try manager.createDirectory(at: parent,withIntermediateDirectories: true)
        let temporary = parent.appendingPathComponent(".structura-install-"+UUID().uuidString)
        defer { try? manager.removeItem(at: temporary) }
        try manager.copyItem(at: source,to: temporary)
        try synchronize(temporary)
        guard rename(temporary.path,target.path) == 0 else { throw WorldError.invalid("Unable to replace \(target.lastPathComponent)") }
        try synchronize(parent,directory: true)
    }
}
