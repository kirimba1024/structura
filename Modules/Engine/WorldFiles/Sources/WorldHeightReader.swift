import Formats
import Foundation
import Voxel
import WorldModel

extension WorldHeight {
    package static func read(_ directory: WorldDirectory, level: NBT) throws -> Self {
        let settings = try WorldMetadata.generation(directory, level: level)
        let type = settings?["dimensions"]?[directory.dimension.id]?["type"]
        if directory.usesDimensionFolders, type == nil { throw WorldError.invalid("World generation settings have no type for \(directory.dimension.id)") }
        if case .compound = type { return try checked(type?["min_y"]?.integer, type?["height"]?.integer) }
        guard type == nil || type?.text != nil else { throw WorldError.invalid("Invalid dimension type") }
        let id = type?.text ?? directory.dimension.id
        let parts = id.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, validName(parts[0], slash: false), validName(parts[1], slash: true),
            !parts[1].split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
        else {
            throw WorldError.invalid("Invalid dimension type: \(id)")
        }
        let path = "data/\(parts[0])/dimension_type/\(parts[1]).json"
        for name in try enabledPacks(level).reversed() {
            if name == "vanilla", let height = builtin(id, version: level["Data"]?["DataVersion"]?.integer) { return height }
            guard name.hasPrefix("file/") else { continue }
            let filename = String(name.dropFirst(5))
            guard !filename.isEmpty, filename != ".", filename != "..", !filename.contains("/"), !filename.contains("\\") else {
                throw WorldError.invalid("Invalid enabled data pack: \(name)")
            }
            let pack = directory.root.appendingPathComponent("datapacks").appendingPathComponent(filename)
            do {
                guard FileManager.default.fileExists(atPath: pack.path) else { throw WorldError.invalid("Enabled data pack is unavailable") }
                if let data = try packData(pack, path: path) {
                    let fields = try JSONDecoder().decode(HeightFields.self, from: data)
                    return try checked(fields.minY, fields.height)
                }
            } catch {
                throw WorldError.invalid("Cannot read dimension type \(id) from \(name): \(error.localizedDescription)")
            }
        }
        throw WorldError.invalid("The dimension type is unavailable in enabled data packs: \(id)")
    }

    private static func checked(_ minimum: Int?, _ height: Int?) throws -> Self {
        guard let minimum, let height, minimum >= -2048, minimum <= 2032, height > 0, height <= 4096,
            minimum % 16 == 0, height % 16 == 0, minimum + height <= 2048
        else { throw WorldError.invalid("Invalid dimension height") }
        return Self(minimum: minimum, height: height)
    }

    private static func builtin(_ id: String, version: Int?) -> Self? {
        switch id {
        case "minecraft:overworld", "minecraft:overworld_caves": version.map { $0 < 2860 } == true ? Self(minimum: 0, height: 256) : .overworld
        case "minecraft:the_nether", "minecraft:the_end": Self(minimum: 0, height: 256)
        default: nil
        }
    }

    private static func enabledPacks(_ level: NBT) throws -> [String] {
        guard let packs = level["Data"]?["DataPacks"] else { return ["vanilla"] }
        guard case .list(let type, let values)? = packs["Enabled"], type == 8 || type == 0 && values.isEmpty,
            values.count <= 128, values.allSatisfy({ $0.text != nil })
        else { throw WorldError.invalid("Invalid enabled data pack list") }
        return values.compactMap(\.text)
    }

    private static func validName(_ value: Substring, slash: Bool) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || [95, 45, 46].contains($0) || slash && $0 == 47 }
    }

    private static func packData(_ pack: URL, path: String) throws -> Data? {
        let limit = 1 << 20
        let archive = pack.pathExtension.lowercased() == "zip" ? try ZipArchive(url: pack) : nil
        func read(_ path: String) throws -> Data? {
            if let archive { return try archive.read(path, limit: limit) }
            return try fileData(pack.appendingPathComponent(path), limit: limit)
        }
        if let metadata = try read("pack.mcmeta") {
            guard let fields = try JSONSerialization.jsonObject(with: metadata) as? [String: Any] else {
                throw WorldError.invalid("Invalid data pack metadata")
            }
            guard fields["overlays"] == nil, fields["filter"] == nil else {
                throw WorldError.invalid("Data pack overlays and filters are not supported for dimension heights")
            }
        }
        return try read(path)
    }

    private static func fileData(_ file: URL, limit: Int) throws -> Data? {
        let attributes: URLResourceValues
        do { attributes = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]) } catch CocoaError.fileReadNoSuchFile { return nil }
        guard attributes.isRegularFile == true, let size = attributes.fileSize, size <= limit else {
            throw WorldError.invalid("Dimension type exceeds 1 MiB or is not a regular file")
        }
        let data = try Data(contentsOf: file)
        guard data.count <= limit else { throw WorldError.invalid("Dimension type exceeds 1 MiB") }
        return data
    }

    private struct HeightFields: Decodable {
        private enum CodingKeys: String, CodingKey {
            case minY = "min_y"
            case height
        }

        let minY: Int
        let height: Int
    }
}
