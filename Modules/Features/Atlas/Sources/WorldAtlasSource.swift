import AtlasCore
import CryptoKit
import Foundation
import WorldModel

package struct WorldAtlasSource: Equatable, Sendable {
    private struct Stamp: Equatable {
        let size: Int
        let modified: Date
        let inode: UInt64
    }
    package let fingerprint: String
    package let files: [URL]
    package let bytes: UInt64

    package static func read(world: URL, check: () throws -> Void = {}, progress: (Int, Int) -> Void = { _, _ in }) throws -> Self {
        let directory = world.appendingPathComponent("region", isDirectory: true)
        let entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.range(of: #"^(r\.-?\d+\.-?\d+\.mca|c\.-?\d+\.-?\d+\.mcc)$"#, options: .regularExpression) != nil }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !entries.isEmpty, entries.count <= 2_004_096 else {
            throw WorldError.invalid("No saved terrain regions were found, or the atlas source exceeds its file limit")
        }
        var fingerprint = SHA256()
        var total: UInt64 = 0
        for (index, file) in entries.enumerated() {
            try check()
            let before = try stamp(file)
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            var hash = SHA256()
            var read = 0
            while try autoreleasepool(invoking: {
                guard let data = try handle.read(upToCount: 256 << 10), !data.isEmpty else { return false }
                try check()
                hash.update(data: data)
                read += data.count
                return true
            }) {}
            guard read == before.size, try stamp(file) == before else { throw changed() }
            let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
            fingerprint.update(data: Data("\(file.lastPathComponent):\(before.size):\(before.modified.timeIntervalSince1970):\(before.inode):\(digest)\n".utf8))
            total += UInt64(read)
            progress(index + 1, entries.count)
        }
        return Self(fingerprint: fingerprint.finalize().map { String(format: "%02x", $0) }.joined(), files: entries, bytes: total)
    }
    package static func changed() -> WorldError {
        .invalid("The saved world changed while the atlas was being prepared. Refresh the atlas to use the new saved terrain")
    }

    private static func stamp(_ file: URL) throws -> Stamp {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.resolvingSymlinksInPath().path)
        guard let size = attributes[.size] as? Int, size >= 0, let modified = attributes[.modificationDate] as? Date,
            let inode = attributes[.systemFileNumber] as? NSNumber
        else { throw WorldError.invalid("The atlas cannot verify a saved terrain file") }
        return Stamp(size: size, modified: modified, inode: inode.uint64Value)
    }
}
