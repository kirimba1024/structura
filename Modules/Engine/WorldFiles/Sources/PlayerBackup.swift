import Formats
import Foundation
import WorldModel

package enum PlayerBackup {
    package static func read(_ file: URL, for player: PlayerData, check: () throws -> Void = {}) throws -> NBT {
        try check()
        var directory: ObjCBool = false
        let manager = FileManager.default
        if manager.fileExists(atPath: file.path, isDirectory: &directory), directory.boolValue {
            let paths = profilePaths(player)
            guard let path = paths.first(where: { manager.fileExists(atPath: file.appendingPathComponent($0).path) }) else {
                throw WorldError.invalid("This backup folder has no saved profile for \(player.name)")
            }
            return try read(file.appendingPathComponent(path), for: player, check: check)
        }
        if file.pathExtension.lowercased() == "zip" {
            let archive = try ZipArchive(url: file)
            let levels = archive.entries.keys.filter { $0 == "level.dat" || $0.hasSuffix("/level.dat") }
            guard levels.count == 1, let level = levels.first else { throw WorldError.invalid("Choose a ZIP containing exactly one world backup") }
            let prefix = String(level.dropLast("level.dat".count))
            for path in profilePaths(player) {
                try check()
                if let bytes = try archive.read(prefix + path, limit: WorldMetadata.limit) {
                    return try decode(bytes, name: path, for: player, check: check)
                }
            }
            throw WorldError.invalid("This backup ZIP has no saved profile for \(player.name)")
        }
        return try decode(WorldMetadata.bytes(file), name: file.lastPathComponent, for: player, check: check)
    }

    private static func profilePaths(_ player: PlayerData) -> [String] {
        player.nested ? ["level.dat", "level.dat_old"] : ["players/data/\(player.id).dat", "playerdata/\(player.id).dat"]
    }

    private static func decode(_ bytes: Data, name: String, for player: PlayerData, check: () throws -> Void) throws -> NBT {
        try check()
        var reader = NBTReader(try Inflater.decode(bytes, limit: WorldMetadata.limit))
        let root = try reader.read()
        let nested = name == "level.dat" || name == "level.dat_old"
        guard let data = nested ? root["Data"]?["Player"] : root, case .compound = data else {
            throw WorldError.invalid("The backup has no readable player profile")
        }
        let version = root["DataVersion"]?.integer ?? root["Data"]?["DataVersion"]?.integer ?? 0
        guard version == player.dataVersion else {
            throw WorldError.invalid("Use a backup with the same player DataVersion (\(player.dataVersion)); this backup uses \(version)")
        }
        let expected = EntityIdentity(player.player)?.uuid.uuidString.lowercased() ?? UUID(uuidString: player.id)?.uuidString.lowercased()
        if let identity = EntityIdentity(data)?.uuid.uuidString.lowercased() {
            guard identity == expected else { throw WorldError.invalid("This backup belongs to a different player") }
        } else if !nested {
            let identity = name.hasSuffix(".dat_old") ? String(name.dropLast(8)) : URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
            guard identity.lowercased() == player.id.lowercased() else { throw WorldError.invalid("Choose this player's UUID profile from the backup") }
        } else if !player.nested {
            throw WorldError.invalid("The backup's local player cannot be matched to this profile")
        }
        try check()
        return data
    }
}
