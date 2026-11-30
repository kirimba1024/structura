import CryptoKit
import FileIO
import Formats
import Foundation
import Voxel
import WorldModel

package struct FragmentRecord: Codable, Sendable {
    package var format = 1
    package let name: String
    package let tags: [String]
    package let anchor: BlockPosition
    package let clipboard: BlockClipboard
    package init(format: Int = 1, name: String, tags: [String], anchor: BlockPosition, clipboard: BlockClipboard) {
        self.format = format
        self.name = name
        self.tags = tags
        self.anchor = anchor
        self.clipboard = clipboard
    }
}

package struct FragmentItem: Identifiable, Sendable, Equatable {
    package let file: URL
    package let name: String
    package let legacy: Bool
    package let tags: [String]
    package let attributes: CatalogFileAttributes?
    package var id: String { file.path }
    package init(file: URL, name: String, legacy: Bool, tags: [String] = [], attributes: CatalogFileAttributes? = nil) {
        self.file = file
        self.name = name
        self.legacy = legacy
        self.tags = tags
        self.attributes = attributes
    }
}

package enum FragmentLibrary {
    private struct Metadata: Decodable {
        let format: Int
        let name: String
        let tags: [String]

        func validate() throws {
            guard format == 1, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 120,
                tags.count <= 32, tags.allSatisfy({ $0.count <= 80 })
            else { throw WorldError.invalid("Invalid fragment name or tags") }
        }
    }

    package static let itemLimit = 20_000
    private static let nativeKeys = CatalogFileAttributes.keys.union([.isRegularFileKey, .isSymbolicLinkKey])
    package static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Structura/Fragments")
    }
    package static var legacyDirectory: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/structura-edit/fragments") }

    package static func list(at directory: URL = directory, legacy: URL = legacyDirectory) throws -> [FragmentItem] {
        try catalog(at: directory, legacy: legacy).items
    }

    package static func catalog(
        at directory: URL = directory, legacy: URL = legacyDirectory, reusing previous: [FragmentItem] = [],
        check: () throws -> Void = {}
    ) throws -> FileCatalog<FragmentItem> {
        try catalog(
            at: directory, legacy: legacy, reusing: previous,
            readNative: { try BoundedFile.map($0, limit: IOLimits.structureBytes, reason: "Fragment record exceeds 64 MiB") },
            check: check)
    }

    static func catalog(
        at directory: URL, legacy: URL, reusing previous: [FragmentItem], readNative: (URL) throws -> Data, check: () throws -> Void = {}
    ) throws -> FileCatalog<FragmentItem> {
        let previousByPath = Dictionary(previous.lazy.filter { !$0.legacy }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result = FileCatalog<FragmentItem>()
        let native = try FileCatalog<URL>.directory(directory, limit: itemLimit, check: check)
        result.issues += native.issues
        result.limited = native.limited
        for file in native.items where file.pathExtension == "json" {
            try check()
            do {
                let values = try file.resourceValues(forKeys: nativeKeys)
                let attributes = CatalogFileAttributes(values)
                if values.isRegularFile == true, values.isSymbolicLink == false, attributes.canReuse,
                    let item = previousByPath[file.path], item.attributes == attributes
                {
                    result.items.append(item)
                } else {
                    let metadata = try JSONDecoder().decode(Metadata.self, from: readNative(file))
                    try metadata.validate()
                    result.items.append(FragmentItem(file: file, name: metadata.name, legacy: false, tags: metadata.tags, attributes: attributes))
                }
            } catch { result.issues.append(FileReadIssue(file: file, message: error.localizedDescription)) }
            try check()
        }
        let previous = try FileCatalog<URL>.directory(legacy, limit: itemLimit - native.items.count, check: check)
        result.issues += previous.issues
        result.limited = result.limited || previous.limited
        for folder in previous.items {
            try check()
            var file = folder.appendingPathComponent("current.json")
            do {
                guard try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { continue }
                do { _ = try FileManager.default.attributesOfItem(atPath: file.path) } catch let error as CocoaError
                    where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
                { continue }
                let pointer = try json(file)
                guard let current = pointer["current"] as? String, current.utf8.count == 32,
                    current.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) })
                else { throw WorldError.invalid("Invalid legacy fragment pointer") }
                let bundle = folder.appendingPathComponent(current)
                file = bundle.appendingPathComponent("record.json")
                let metadata = try json(file)
                guard metadata["schema"] as? Int == 1, let name = metadata["name"] as? String,
                    !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 120
                else { throw WorldError.invalid("Invalid legacy fragment record") }
                result.items.append(FragmentItem(file: bundle, name: name, legacy: true, tags: metadata["tags"] as? [String] ?? []))
            } catch { result.issues.append(FileReadIssue(file: file, message: error.localizedDescription)) }
        }
        try check()
        result.items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return result
    }

    package static func save(_ record: FragmentRecord, to directory: URL = directory) throws -> URL {
        try validate(record)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(record)
        guard bytes.count <= IOLimits.structureBytes else { throw WorldError.invalid("Fragment exceeds 64 MiB") }
        let file = directory.appendingPathComponent(UUID().uuidString + ".json")
        try DurableFile.write(bytes, to: file)
        return file
    }

    package static func load(_ file: URL, check: () throws -> Void = {}) throws -> FragmentRecord {
        let bytes = try bounded(file, check: check)
        try check()
        return try decode(bytes)
    }

    package static func decode(_ data: Data) throws -> FragmentRecord {
        guard data.count <= IOLimits.structureBytes else { throw WorldError.invalid("Saved structure exceeds 64 MiB") }
        let record = try JSONDecoder().decode(FragmentRecord.self, from: data)
        try validate(record)
        return record
    }

    package static func readStructure(_ file: URL, saved: FragmentItem? = nil, check: () throws -> Void = {}) throws -> FragmentRecord {
        if let saved { return try load(saved, check: check) }
        let value = try StructureFormat.read(file)
        let anchor = value.isEntityOnly ? BlockPosition.zero : BlockPosition(x: value.size.x / 2, y: 0, z: value.size.z / 2)
        return FragmentRecord(name: file.deletingPathExtension().lastPathComponent, tags: [], anchor: anchor, clipboard: value)
    }

    package static func load(_ item: FragmentItem, check: () throws -> Void = {}) throws -> FragmentRecord {
        if !item.legacy { return try load(item.file, check: check) }
        return try loadLegacy(item, check: check) { try bounded($0, check: check) }
    }

    static func loadLegacy(_ item: FragmentItem, check: () throws -> Void = {}, read: (URL) throws -> Data) throws -> FragmentRecord {
        guard let metadata = try JSONSerialization.jsonObject(with: read(item.file.appendingPathComponent("record.json"))) as? [String: Any],
            metadata["schema"] as? Int == 1, let files = metadata["files"] as? [String: String], let anchor = metadata["anchor"] as? [Int], anchor.count == 3
        else { throw WorldError.invalid("Invalid legacy fragment record") }
        var fragment: BlockClipboard?
        var footprint: Any?
        for (name, digest) in files {
            guard !name.contains("/"), name != ".", name != ".." else { throw WorldError.invalid("Invalid legacy fragment path") }
            let bytes = try read(item.file.appendingPathComponent(name))
            try check()
            let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard hash == digest else { throw WorldError.invalid("Legacy fragment checksum mismatch") }
            switch name {
            case "fragment.nbt":
                let loaded = try StructureFormat.load(bytes, format: .nbt)
                fragment = try StructureFormat.read(loaded.root, blocks: loaded.blocks)
            case "footprint.json":
                footprint = try JSONSerialization.jsonObject(with: bytes, options: .fragmentsAllowed)
            default: break
            }
        }
        guard let value = fragment, let masks = footprint else { throw WorldError.invalid("Missing legacy fragment or footprint checksum") }
        var indices = value.indices
        if let entries = masks as? [[Any]] {
            var sections: [SIMD3<Int>: [UInt8]] = [:]
            for entry in entries {
                try check()
                guard entry.count == 2, let key = entry[0] as? [Int], key.count == 3, let hex = entry[1] as? String, hex.count == 1024 else {
                    throw WorldError.invalid("Invalid legacy footprint")
                }
                let chars = Array(hex)
                var bytes: [UInt8] = []
                for i in stride(from: 0, to: chars.count, by: 2) {
                    guard let byte = UInt8(String(chars[i...i + 1]), radix: 16) else { throw WorldError.invalid("Invalid footprint bits") }
                    bytes.append(byte)
                }
                sections[SIMD3(key[0], key[1], key[2])] = bytes
            }
            for i in indices.indices {
                if i & 4095 == 0 { try check() }
                let x = i % value.size.x
                let y = i / (value.size.x * value.size.z)
                let z = i / value.size.x % value.size.z
                let bit = (x & 15) * 256 + (y & 15) * 16 + (z & 15)
                if sections[SIMD3(x / 16, y / 16, z / 16)].map({ $0[bit / 8] & (1 << (7 - bit % 8)) != 0 }) != true { indices[i] = BlockClipboard.omitted }
            }
        } else if !(masks is NSNull) {
            throw WorldError.invalid("Invalid legacy footprint")
        }
        let objects = value.objects.filter {
            indices[$0.position.x + $0.position.z * value.size.x + $0.position.y * value.size.x * value.size.z] != BlockClipboard.omitted
        }
        let clipboard = BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: value.palette, indices: indices, objects: objects, entities: value.entities)
        let record = FragmentRecord(
            name: item.name, tags: metadata["tags"] as? [String] ?? [], anchor: BlockPosition(x: anchor[0], y: anchor[1], z: anchor[2]), clipboard: clipboard)
        try validate(record)
        return record
    }

    private static func validate(_ record: FragmentRecord) throws {
        try Metadata(format: record.format, name: record.name, tags: record.tags).validate()
        try record.clipboard.validate()
        guard record.clipboard.selection(at: BlockPosition.zero).contains(record.anchor) else { throw WorldError.invalid("Invalid fragment anchor") }
    }
    private static func bounded(_ file: URL, check: () throws -> Void = {}) throws -> Data {
        try BoundedFile.read(file, limit: IOLimits.structureBytes, reason: "Fragment record exceeds 64 MiB", check: check)
    }
    private static func json(_ file: URL) throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: bounded(file)) as? [String: Any] else { throw WorldError.invalid("Invalid fragment metadata") }
        return value
    }
}
