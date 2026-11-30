import Darwin
import Foundation

package final class DirectoryStage: Sendable {
    package struct Conflict: LocalizedError {
        package var errorDescription: String? { "The source directory changed while preparing the atomic write" }
    }

    private struct Entry: Equatable, Sendable {
        let device: Int32
        let inode: UInt64
        let mode: UInt16
        let size: Int64
        let seconds: Int
        let nanoseconds: Int
        var kind: UInt16 { mode & UInt16(S_IFMT) }
    }
    package let source: URL
    package let directory: URL
    private let original: [String: Entry]
    private let checkSource: @Sendable () throws -> Void

    package init(_ input: URL, checkSource: @escaping @Sendable () throws -> Void = {}) throws {
        self.checkSource = checkSource
        source = input.resolvingSymlinksInPath().standardizedFileURL
        original = try Self.entries(source)
        guard original[""]?.kind == UInt16(S_IFDIR) else { throw Self.error("The atomic source must be a directory") }
        directory = source.deletingLastPathComponent().appendingPathComponent(".structura-directory-\(getpid())-" + UUID().uuidString)
        try DurableFile.createDirectory(directory)
        do {
            for path in original.keys.filter({ !$0.isEmpty }).sorted() {
                let from = source.appendingPathComponent(path)
                let to = directory.appendingPathComponent(path)
                switch original[path]!.kind {
                case UInt16(S_IFDIR): try FileManager.default.createDirectory(at: to, withIntermediateDirectories: false)
                case UInt16(S_IFREG):
                    guard link(from.path, to.path) == 0 else { throw Self.posix("Unable to stage " + from.lastPathComponent) }
                case UInt16(S_IFLNK):
                    try FileManager.default.createSymbolicLink(
                        atPath: to.path, withDestinationPath: FileManager.default.destinationOfSymbolicLink(atPath: from.path))
                default: throw Self.error("Unsupported file type in the atomic directory: " + path)
                }
            }
            for (path, entry) in original where entry.kind == UInt16(S_IFDIR) {
                let file = path.isEmpty ? directory : directory.appendingPathComponent(path)
                try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: entry.mode & 0o7777)], ofItemAtPath: file.path)
            }
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    package func exchange() throws {
        for path in original.keys.sorted(by: { $0.count > $1.count }) where original[path]?.kind == UInt16(S_IFDIR) {
            try DurableFile.synchronize(path.isEmpty ? directory : directory.appendingPathComponent(path), directory: true)
        }
        try DurableFile.synchronize(directory.deletingLastPathComponent(), directory: true)
        guard try Self.entries(source) == original else { throw Conflict() }
        try checkSource()
        guard renameatx_np(AT_FDCWD, directory.path, AT_FDCWD, source.path, UInt32(RENAME_SWAP)) == 0 else {
            throw Self.posix("Unable to exchange the prepared directory")
        }
        try DurableFile.synchronize(source.deletingLastPathComponent(), directory: true)
    }

    package func discard() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
        try DurableFile.synchronize(directory.deletingLastPathComponent(), directory: true)
    }

    private static func entries(_ root: URL) throws -> [String: Entry] {
        var result: [String: Entry] = [:]
        func visit(_ file: URL, path: String, depth: Int) throws {
            guard depth < 64, result.count < 100_000 else { throw error("The atomic directory exceeds its entry or depth limit") }
            var info = stat()
            guard lstat(file.path, &info) == 0 else { throw posix("Unable to inspect " + file.lastPathComponent) }
            let entry = Entry(
                device: info.st_dev, inode: info.st_ino, mode: info.st_mode, size: info.st_size,
                seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)
            result[path] = entry
            if entry.kind == UInt16(S_IFDIR) {
                for child in try FileManager.default.contentsOfDirectory(at: file, includingPropertiesForKeys: nil) {
                    try visit(child, path: path.isEmpty ? child.lastPathComponent : path + "/" + child.lastPathComponent, depth: depth + 1)
                }
            }
        }
        try visit(root, path: "", depth: 0)
        return result
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [NSLocalizedDescriptionKey: message])
    }
    private static func posix(_ message: String) -> NSError {
        let code = errno
        return NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSLocalizedDescriptionKey: message + ": " + String(cString: strerror(code))])
    }
}
