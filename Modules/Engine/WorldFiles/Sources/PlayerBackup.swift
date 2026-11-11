import Formats
import Foundation
import Minecraft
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
        let expected = try checkedIdentity(player.player, name: player.file.lastPathComponent)?.uuid ?? UUID(uuidString: player.id)
        if let identity = try checkedIdentity(data, name: name)?.uuid {
            guard identity == expected else { throw WorldError.invalid("This backup belongs to a different player") }
        } else if !nested {
            let identity = name.hasSuffix(".dat_old") ? String(name.dropLast(8)) : URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
            guard let identity = UUID(uuidString: identity), identity == expected else {
                throw WorldError.invalid("Choose this player's UUID profile from the backup")
            }
        } else {
            guard expected == nil, player.nested, player.id == "local", JavaWriteSupport.playerVersions.contains(version) else {
                throw WorldError.invalid("The backup's local player has no confirmed UUID matching this profile: " + name)
            }
        }
        try check()
        return data
    }

    private static func checkedIdentity(_ data: NBT, name: String) throws -> EntityIdentity? {
        var modern: EntityIdentity?
        var legacy: EntityIdentity?
        if let value = data["UUID"] {
            guard case .ints(let words) = value, words.count == 4 else { throw WorldError.invalid("Invalid player UUID in " + name) }
            modern = EntityIdentity(.compound(["UUID": value]))
        }
        if data["UUIDMost"] != nil || data["UUIDLeast"] != nil {
            guard case .long? = data["UUIDMost"], case .long? = data["UUIDLeast"] else { throw WorldError.invalid("Invalid legacy player UUID in " + name) }
            legacy = EntityIdentity(.compound(["UUIDMost": data["UUIDMost"]!, "UUIDLeast": data["UUIDLeast"]!]))
        }
        guard modern == nil || legacy == nil || modern == legacy else { throw WorldError.invalid("Conflicting player UUID fields in " + name) }
        return modern ?? legacy
    }
}
