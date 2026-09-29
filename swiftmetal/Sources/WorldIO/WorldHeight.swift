import Foundation

struct WorldHeight: Sendable,Equatable {
    let minimum: Int
    let height: Int
    var maximum: Int { minimum+height }
    static let overworld = WorldHeight(minimum: -64,height: 384)

    static func read(_ directory: WorldDirectory,level: NBT) throws -> Self {
        let type = level["Data"]?["WorldGenSettings"]?["dimensions"]?[directory.dimension.id]?["type"]
        func checked(_ minimum: Int?,_ height: Int?) throws -> Self {
            guard let minimum,let height,minimum >= -2048,minimum <= 2032,height > 0,height <= 4096,
                  minimum%16 == 0,height%16 == 0,minimum+height <= 2048 else { throw WorldError.invalid("Invalid dimension height") }
            return Self(minimum: minimum,height: height)
        }
        if case .compound = type { return try checked(type?["min_y"]?.integer,type?["height"]?.integer) }
        let id = type?.text ?? directory.dimension.id
        if id == "minecraft:overworld" || id == "minecraft:overworld_caves" { return .overworld }
        if id == "minecraft:the_nether" || id == "minecraft:the_end" { return Self(minimum: 0,height: 256) }
        let parts = id.split(separator: ":",maxSplits: 1)
        guard parts.count == 2,!parts[1].split(separator: "/").contains("..") else { throw WorldError.invalid("Invalid dimension type") }
        let path = "data/\(parts[0])/dimension_type/\(parts[1]).json"
        let packs = (try? FileManager.default.contentsOfDirectory(at: directory.root.appendingPathComponent("datapacks"),includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        var found: WorldHeight?
        for pack in packs.prefix(128) {
            let data: Data?
            if pack.pathExtension.lowercased() == "zip" { data = try ZipArchive(url: pack).read(path) }
            else {
                let file = pack.appendingPathComponent(path)
                data = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 <= 1 << 20 ? try? Data(contentsOf: file) : nil }
            }
            if let data,let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let candidate = try checked(fields["min_y"] as? Int,fields["height"] as? Int)
                guard found == nil || found == candidate else { throw WorldError.invalid("Conflicting dimension heights in data packs") }
                found = candidate
            }
        }
        guard let found else { throw WorldError.invalid("The custom dimension type is unavailable: \(id)") }
        return found
    }
}
