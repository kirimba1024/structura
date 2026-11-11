import Formats
import Foundation
import WorldModel

package enum WorldMetadata {
    package static let limit = 8 << 20

    package static func bytes(_ file: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard try handle.seekToEnd() <= UInt64(limit) else { throw WorldError.invalid("NBT file exceeds 8 MiB: \(file.lastPathComponent)") }
        try handle.seek(toOffset: 0)
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw WorldError.invalid("NBT file exceeds 8 MiB: \(file.lastPathComponent)") }
        return data
    }

    package static func read(_ file: URL) throws -> NBT {
        do {
            var reader = NBTReader(try Inflater.decode(bytes(file), limit: limit))
            return try reader.read()
        } catch { throw WorldError.invalid("Cannot read \(file.lastPathComponent): \(error.localizedDescription)") }
    }

    package static func generation(_ directory: WorldDirectory, level: NBT) throws -> NBT? {
        let embedded = level["Data"]?["WorldGenSettings"]
        let file = directory.root.appendingPathComponent("data/minecraft/world_gen_settings.dat")
        if FileManager.default.fileExists(atPath: file.path) {
            guard embedded == nil else { throw WorldError.invalid("Both world generation settings files exist; opening is ambiguous") }
            let settings = try read(file)
            guard case .compound? = settings["data"], case .compound? = settings["data"]?["dimensions"] else {
                throw WorldError.invalid("world_gen_settings.dat has no data.dimensions compound")
            }
            return settings["data"]
        }
        guard !directory.usesDimensionFolders else { throw WorldError.invalid("Missing world_gen_settings.dat for this world layout") }
        return embedded
    }

    package static func singleplayerID(_ level: NBT) throws -> String? {
        guard let value = level["Data"]?["singleplayer_uuid"] else { return nil }
        guard case .ints(let words) = value, words.count == 4,
            let identity = EntityIdentity(.compound(["UUID": value]))
        else { throw WorldError.invalid("Invalid singleplayer_uuid in level.dat") }
        guard level["Data"]?["Player"] == nil else { throw WorldError.invalid("Both local player formats exist in level.dat") }
        return identity.uuid.uuidString.lowercased()
    }

    package static func playerDirectory(_ directory: WorldDirectory, level: NBT?) -> URL {
        let modern = directory.root.appendingPathComponent("players/data")
        return directory.usesDimensionFolders || level?["Data"]?["singleplayer_uuid"] != nil || FileManager.default.fileExists(atPath: modern.path)
            ? modern : directory.root.appendingPathComponent("playerdata")
    }

    package static func localPlayer(_ directory: WorldDirectory, level: NBT) throws -> NBT? {
        guard let uuid = try singleplayerID(level) else { return level["Data"]?["Player"] }
        let file = playerDirectory(directory, level: level).appendingPathComponent(uuid + ".dat")
        let player = try read(file)
        guard EntityIdentity(player)?.uuid.uuidString.lowercased() == uuid else {
            throw WorldError.invalid("The local player UUID does not match \(file.lastPathComponent)")
        }
        return player
    }
}
