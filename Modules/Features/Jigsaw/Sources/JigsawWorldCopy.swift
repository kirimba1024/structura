import CryptoKit
import Darwin
import FileIO
import Formats
import Foundation
import JigsawCore
import WorldFiles
import WorldModel

package enum JigsawWorldCopy {
    package static func copy(_ source: URL, to destination: URL, check: () throws -> Void = {}) throws -> [String: String] {
        guard try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw WorldError.invalid("Choose a regular source world") }
        let source = source.standardizedFileURL.resolvingSymlinksInPath()
        guard !destination.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(source.path + "/"),
            !FileManager.default.fileExists(atPath: destination.path)
        else { throw WorldError.invalid("Choose a regular source world and a new, separate test directory") }
        let lockURL = source.appendingPathComponent("session.lock")
        var descriptor: Int32 = -1
        if FileManager.default.fileExists(atPath: lockURL.path) {
            descriptor = Darwin.open(lockURL.path, O_RDONLY | O_NOFOLLOW)
            guard descriptor >= 0 else { throw WorldError.invalid("Cannot read the Minecraft world lock") }
            var lock = flock(l_start: 0, l_len: 0, l_pid: 0, l_type: Int16(F_RDLCK), l_whence: Int16(SEEK_SET))
            guard fcntl(descriptor, F_SETLK, &lock) != -1 else {
                Darwin.close(descriptor)
                throw WorldError.invalid("Close this world in Minecraft before copying it for a test")
            }
        }
        defer { if descriptor >= 0 { Darwin.close(descriptor) } }
        let level = try WorldMetadata.read(source.appendingPathComponent("level.dat"))
        guard level["Data"]?["DataVersion"]?.integer == JigsawProfile.dataVersion else {
            throw WorldError.invalid("Terrain-copy tests require a Minecraft 1.21.1 world; the source will not be upgraded")
        }
        let before = try inventory(source, check: check)
        try DurableFile.createDirectory(destination)
        for path in before.keys.sorted() where path != "session.lock" {
            try check()
            let target = destination.appendingPathComponent(path)
            try DurableFile.createDirectory(target.deletingLastPathComponent())
            try FileManager.default.copyItem(at: source.appendingPathComponent(path), to: target)
        }
        guard try inventory(source, check: check) == before else {
            throw WorldError.invalid("The source world changed while it was being copied; discard this test copy")
        }
        let after = try inventory(destination, check: check)
        guard after == before.filter({ $0.key != "session.lock" }) else { throw WorldError.invalid("The test copy does not match its read-only source") }
        return before
    }

    package static func inventory(_ directory: URL, check: () throws -> Void = {}) throws -> [String: String] {
        let directory = directory.standardizedFileURL.resolvingSymlinksInPath()
        var failure: Error?
        guard
            let enumerator = FileManager.default.enumerator(
                at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey], options: [],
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
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
            guard entries <= 65_536, values.isSymbolicLink != true, values.isRegularFile == true || values.isDirectory == true else {
                throw WorldError.invalid("Test worlds must contain at most 65536 regular entries, with no symbolic links")
            }
            if values.isRegularFile == true {
                total += values.fileSize ?? 0
                guard total <= 4 << 30 else { throw WorldError.invalid("The test world exceeds the 4 GiB copy budget") }
                let prefix = directory.path + "/"
                let resolved = file.resolvingSymlinksInPath().path
                guard resolved.hasPrefix(prefix) else { throw WorldError.invalid("A world entry escaped its source directory") }
                let relative = String(resolved.dropFirst(prefix.count))
                try JigsawProjectFiles.validateRelativePath(relative)
                let input = try FileHandle(forReadingFrom: file)
                defer { try? input.close() }
                var digest = SHA256()
                var read = 0
                while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
                    try check()
                    read += chunk.count
                    guard read <= (values.fileSize ?? 0) else { throw WorldError.invalid("The source world changed during its snapshot") }
                    digest.update(data: chunk)
                }
                guard read == values.fileSize else { throw WorldError.invalid("The source world changed during its snapshot") }
                result[relative] = digest.finalize().map { String(format: "%02x", $0) }.joined()
            }
        }
        if let failure { throw failure }
        return result
    }
}
