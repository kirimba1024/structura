import FileIO
import Foundation
import WorldModel

package struct ZipArchive: Sendable {
    package struct Entry: Sendable {
        package let offset: Int
        package let compressed: Int
        package let expanded: Int
        package let method: UInt16
        package let checksum: UInt32
        package init(offset: Int, compressed: Int, expanded: Int, method: UInt16, checksum: UInt32) {
            self.offset = offset
            self.compressed = compressed
            self.expanded = expanded
            self.method = method
            self.checksum = checksum
        }
    }
    package let data: Data
    package private(set) var entries: [String: Entry]
    private let localEntries: [String: Entry]
    private var overlays: [ZipArchive] = []

    package init(url: URL) throws {
        try self.init(data: BoundedFile.map(url, limit: (1 << 30) - 1, reason: "Invalid resource archive size"))
    }

    package init(data: Data) throws {
        guard data.count >= 22, data.count < 1 << 30 else { throw WorldError.invalid("Invalid resource archive size") }
        let data = data.startIndex == 0 ? data : Data(data)
        self.data = data
        func u16(_ at: Int) -> UInt16 { UInt16(data[at]) | UInt16(data[at + 1]) << 8 }
        func u32(_ at: Int) -> UInt32 { UInt32(u16(at)) | UInt32(u16(at + 2)) << 16 }
        guard
            let end = stride(from: data.count - 22, through: max(0, data.count - 65557), by: -1).first(where: {
                u32($0) == 0x0605_4b50 && $0 + 22 + Int(u16($0 + 20)) == data.count
            })
        else { throw WorldError.invalid("Resource ZIP directory is missing") }
        guard u16(end + 4) == 0, u16(end + 6) == 0, u16(end + 8) == u16(end + 10) else { throw WorldError.invalid("Multi-volume ZIP is unsupported") }
        guard u16(end + 10) != 0xffff, u32(end + 12) != 0xffff_ffff, u32(end + 16) != 0xffff_ffff else { throw WorldError.invalid("ZIP64 is unsupported") }
        let directoryEnd = Int(u32(end + 16)) + Int(u32(end + 12))
        var offset = Int(u32(end + 16))
        var result: [String: Entry] = [:]
        guard directoryEnd <= end else { throw WorldError.invalid("Invalid ZIP directory bounds") }
        for _ in 0..<Int(u16(end + 10)) {
            guard offset + 46 <= directoryEnd, u32(offset) == 0x0201_4b50 else { throw WorldError.invalid("Invalid ZIP entry") }
            guard u32(offset + 20) != 0xffff_ffff, u32(offset + 24) != 0xffff_ffff, u32(offset + 42) != 0xffff_ffff else {
                throw WorldError.invalid("ZIP64 is unsupported")
            }
            let nameCount = Int(u16(offset + 28))
            let extra = Int(u16(offset + 30))
            let comment = Int(u16(offset + 32))
            let next = offset + 46 + nameCount + extra + comment
            guard next <= directoryEnd, u16(offset + 8) & 1 == 0 else { throw WorldError.invalid("Encrypted or truncated ZIP entry") }
            guard let name = String(data: data[(offset + 46)..<(offset + 46 + nameCount)], encoding: .utf8) else {
                throw WorldError.invalid("Invalid resource path")
            }
            result[name] = Entry(
                offset: Int(u32(offset + 42)), compressed: Int(u32(offset + 20)), expanded: Int(u32(offset + 24)), method: u16(offset + 10),
                checksum: u32(offset + 16))
            offset = next
        }
        entries = result
        localEntries = result
    }

    package init(url: URL, packs: [URL]) throws {
        try self.init(url: url)
        guard packs.count <= 8 else { throw WorldError.invalid("Use at most eight resource packs") }
        overlays = try packs.map { try ZipArchive(url: $0) }
        guard overlays.reduce(data.count, { $0 + $1.data.count }) <= 1 << 30 else { throw WorldError.invalid("Resource packs exceed 1 GiB") }
        for archive in overlays { entries.merge(archive.entries) { _, new in new } }
    }

    package func read(_ name: String, limit: Int = 64 << 20) throws -> Data? {
        for archive in overlays.reversed() { if let bytes = try archive.read(name, limit: limit) { return bytes } }
        return try readLocal(name, limit: limit)
    }

    package func readLayers(_ names: [String], limit: Int = 64 << 20, consume: (Data) throws -> Void) throws {
        for name in names {
            if let bytes = try readLocal(name, limit: limit) { try consume(bytes) }
        }
        for archive in overlays { try archive.readLayers(names, limit: limit, consume: consume) }
    }

    private func readLocal(_ name: String, limit: Int) throws -> Data? {
        guard let entry = localEntries[name] else { return nil }
        let o = entry.offset
        guard o >= 0, o + 30 <= data.count, data[o..<o + 4].elementsEqual([0x50, 0x4b, 3, 4]) else { throw WorldError.invalid("Invalid local ZIP header") }
        func u16(_ at: Int) -> Int { Int(data[at]) | Int(data[at + 1]) << 8 }
        let start = o + 30 + u16(o + 26) + u16(o + 28)
        guard limit >= 0, entry.expanded <= limit, entry.compressed <= limit,
            entry.compressed <= data.count - start, start <= data.count
        else { throw WorldError.invalid("Invalid ZIP resource size") }
        let compressed = Data(data[start..<(start + entry.compressed)])
        let result: Data
        switch entry.method {
        case 0: result = compressed
        case 8: result = try Inflater.decode(compressed, windowBits: -15, limit: limit)
        default: throw WorldError.invalid("Unsupported ZIP compression: \(entry.method)")
        }
        guard result.count == entry.expanded, Inflater.checksum(result) == entry.checksum else { throw WorldError.invalid("Resource ZIP checksum mismatch") }
        return result
    }
}
