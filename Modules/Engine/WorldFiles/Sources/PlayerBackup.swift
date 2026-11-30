import Formats
import Foundation
import Minecraft
import WorldModel

package enum PlayerBackup {
    package static func read(_ file: URL, for player: PlayerData, check: () throws -> Void = {}) throws -> NBT {
        try read(file, for: player, decodeRoot: decodeRoot, check: check)
    }

    static func read(_ file: URL, for player: PlayerData, decodeRoot: (Data) throws -> NBT, check: () throws -> Void = {}) throws -> NBT {
        try check()
        let expected = try checkedIdentity(player.player, name: player.file.lastPathComponent)?.uuid ?? UUID(uuidString: player.id)
        var directory: ObjCBool = false
        let manager = FileManager.default
        if manager.fileExists(atPath: file.path, isDirectory: &directory), directory.boolValue {
            var inputs: [(String, Data)] = []
            for path in profilePaths(expected) where manager.fileExists(atPath: file.appendingPathComponent(path).path) {
                try check()
                inputs.append((path, try WorldMetadata.bytes(file.appendingPathComponent(path), check: check)))
            }
            return try choose(inputs, for: player, expected: expected, decodeRoot: decodeRoot, check: check)
        }
        if file.pathExtension.lowercased() == "zip" {
            let archive = try ZipArchive(url: file)
            let levels = archive.entries.keys.filter { $0 == "level.dat" || $0.hasSuffix("/level.dat") }
            guard levels.count == 1, let level = levels.first else { throw WorldError.invalid("Choose a ZIP containing exactly one world backup") }
            let prefix = String(level.dropLast("level.dat".count))
            var inputs: [(String, Data)] = []
            for path in profilePaths(expected) {
                try check()
                if let bytes = try archive.read(prefix + path, limit: WorldMetadata.limit) { inputs.append((path, bytes)) }
            }
            return try choose(inputs, for: player, expected: expected, decodeRoot: decodeRoot, check: check)
        }
        let bytes = try WorldMetadata.bytes(file, check: check)
        try check()
        let root = try decodeRoot(bytes)
        return try verify(root, name: file.lastPathComponent, for: player, expected: expected, check: check)
    }

    private static func profilePaths(_ id: UUID?) -> [String] {
        let files = id.map { ["players/data/\($0.uuidString.lowercased()).dat", "playerdata/\($0.uuidString.lowercased()).dat"] } ?? []
        return files + ["level.dat", "level.dat_old"]
    }

    private static func choose(
        _ inputs: [(String, Data)], for player: PlayerData, expected: UUID?, decodeRoot: (Data) throws -> NBT, check: () throws -> Void
    ) throws -> NBT {
        var found: NBT?
        for (path, bytes) in inputs {
            try check()
            let name = URL(fileURLWithPath: path).lastPathComponent
            if name == "level.dat_old", inputs.contains(where: { $0.0 == "level.dat" }) { continue }
            let root = try decodeRoot(bytes)
            if name == "level.dat" || name == "level.dat_old" {
                guard let local = root["Data"]?["Player"] else { continue }
                let identity = try checkedIdentity(local, name: name)?.uuid
                if identity != expected { continue }
                if identity == nil, !player.nested || player.id != "local" { continue }
            }
            let candidate = try verify(root, name: name, for: player, expected: expected, check: check)
            guard found == nil || found == candidate else {
                throw WorldError.invalid("This backup contains different matching player profiles. Choose the exact .dat file to restore.")
            }
            found = candidate
        }
        guard let found else { throw WorldError.invalid("This backup has no verified profile for \(player.name). Choose the exact player file if needed.") }
        return found
    }

    static func decodeRoot(_ bytes: Data) throws -> NBT {
        var reader = NBTReader(try Inflater.decode(bytes, limit: WorldMetadata.limit))
        return try reader.read()
    }

    private static func verify(_ root: NBT, name: String, for player: PlayerData, expected: UUID?, check: () throws -> Void) throws -> NBT {
        let nested = name == "level.dat" || name == "level.dat_old"
        guard let data = nested ? root["Data"]?["Player"] : root, case .compound = data else {
            throw WorldError.invalid("The backup has no readable player profile")
        }
        let version = root["DataVersion"]?.integer ?? root["Data"]?["DataVersion"]?.integer ?? 0
        guard version == player.dataVersion else {
            throw WorldError.invalid("Use a backup with the same player DataVersion (\(player.dataVersion)); this backup uses \(version)")
        }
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
