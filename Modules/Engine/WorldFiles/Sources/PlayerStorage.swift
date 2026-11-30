import CryptoKit
import FileIO
import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

package enum PlayerStorage {
    package static func list(_ input: URL, check: () throws -> Void = {}) throws -> [PlayerData] {
        try catalog(input, check: check).items
    }

    package static func catalog(_ input: URL, check: () throws -> Void = {}) throws -> FileCatalog<PlayerData> {
        let references = try index(input, check: check)
        var catalog = FileCatalog<PlayerData>(issues: references.issues)
        var identities = Set<String>()
        for reference in references.items {
            try check()
            do {
                let player = try load(reference, check: check)
                if identities.insert(player.id).inserted { catalog.items.append(player) }
            } catch is CancellationError { throw CancellationError() } catch {
                catalog.issues.append(FileReadIssue(file: reference.file, message: error.localizedDescription))
            }
        }
        catalog.items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return catalog
    }

    package static func index(_ input: URL, limit: Int = 100_000, check: () throws -> Void = {}) throws -> FileCatalog<PlayerReference> {
        guard limit > 0 else { throw WorldError.invalid("The player catalog limit must be positive") }
        let world = try WorldDirectory(input).resolvedProfileRoot
        let worldDirectory = try WorldDirectory(world)
        let parent = world.deletingLastPathComponent()
        let caches =
            (parent.lastPathComponent == "saves" ? [parent.deletingLastPathComponent().appendingPathComponent("usercache.json")] : []) + [
                parent.appendingPathComponent("usercache.json"), world.appendingPathComponent("usercache.json"),
            ]
        var names: [String: String] = [:]
        for cache in caches {
            try check()
            guard let bytes = try? BoundedFile.read(cache, limit: 4 << 20, reason: "Player name cache exceeds 4 MiB"),
                let values = try? JSONDecoder().decode([CachedName].self, from: bytes)
            else { continue }
            for value in values where UUID(uuidString: value.uuid) != nil { names[value.uuid.lowercased()] = value.name }
        }
        let levelFile = world.appendingPathComponent("level.dat")
        var catalog = FileCatalog<PlayerReference>()
        var level: NBT?
        var localID: String?
        do {
            let root = try WorldMetadata.read(levelFile)
            localID = try WorldMetadata.singleplayerID(root)
            level = root
            if let player = root["Data"]?["Player"] {
                guard case .compound = player else { throw WorldError.invalid("Invalid player data in level.dat") }
                let id = EntityIdentity(player)?.uuid.uuidString.lowercased() ?? "local"
                catalog.items.append(PlayerReference(id: id, file: levelFile, world: world, nested: true, cachedName: names[id] ?? player["Name"]?.text))
            }
        } catch { catalog.issues.append(FileReadIssue(file: levelFile, message: error.localizedDescription)) }
        let directory = WorldMetadata.playerDirectory(worldDirectory, level: level)
        let legacy = world.appendingPathComponent("playerdata")
        if directory != legacy, FileManager.default.fileExists(atPath: legacy.path) {
            catalog.issues.append(FileReadIssue(file: legacy, message: "Both player directories exist; profiles were read from players/data"))
        }
        if let localID, !FileManager.default.fileExists(atPath: directory.appendingPathComponent(localID + ".dat").path) {
            catalog.issues.append(FileReadIssue(file: directory.appendingPathComponent(localID + ".dat"), message: "The local player profile is missing"))
        }
        var enumerationIssues: [FileReadIssue] = []
        var identities = Set(catalog.items.map(\.id))
        if let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles],
            errorHandler: { file, error in
                if (error as NSError).code != NSFileReadNoSuchFileError {
                    enumerationIssues.append(FileReadIssue(file: file, message: error.localizedDescription))
                }
                return false
            })
        {
            for case let file as URL in enumerator {
                try check()
                guard file.pathExtension == "dat" else { continue }
                let id = file.deletingPathExtension().lastPathComponent.lowercased()
                guard !identities.contains(id) else { continue }
                if catalog.items.count == limit {
                    catalog.issues.append(FileReadIssue(file: directory, message: "The player catalog is partial: showing up to \(limit.formatted()) profiles"))
                    break
                }
                do {
                    guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                        throw WorldError.invalid("Player profile is not a regular file")
                    }
                    identities.insert(id)
                    catalog.items.append(PlayerReference(id: id, file: file, world: world, nested: false, cachedName: names[id], localID: localID))
                } catch { catalog.issues.append(FileReadIssue(file: file, message: error.localizedDescription)) }
            }
        }
        catalog.issues += enumerationIssues
        try check()
        catalog.items.sort {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        return catalog
    }

    package static func load(_ reference: PlayerReference, check: () throws -> Void = {}) throws -> PlayerData {
        let player = try read(reference, check: check)
        return PlayerData(
            id: reference.id, name: player.name, file: player.file, world: player.world, nested: player.nested,
            root: player.root, player: player.player, digest: player.digest, dataVersion: player.dataVersion)
    }

    private static func read(_ reference: PlayerReference, check: () throws -> Void) throws -> PlayerData {
        try check()
        let compressed = try WorldMetadata.bytes(reference.file, check: check)
        var reader = NBTReader(try Inflater.decode(compressed, limit: WorldMetadata.limit))
        let root = try reader.read()
        guard let player = reference.nested ? root["Data"]?["Player"] : root, case .compound = player else {
            throw WorldError.invalid("Invalid player data in \(reference.file.lastPathComponent)")
        }
        let uuid = EntityIdentity(player)?.uuid.uuidString.lowercased()
        if reference.id == reference.localID, uuid != reference.localID { throw WorldError.invalid("The local player UUID does not match its profile") }
        let id = reference.id
        let name = reference.cachedName ?? player["Name"]?.text ?? (reference.nested || reference.id == reference.localID ? "Local player" : id)
        try check()
        return PlayerData(
            id: id, name: name, file: reference.file, world: reference.world, nested: reference.nested, root: root, player: player,
            digest: Data(SHA256.hash(data: compressed)), dataVersion: root["DataVersion"]?.integer ?? root["Data"]?["DataVersion"]?.integer ?? 0)
    }

    private struct CachedName: Decodable {
        let uuid: String
        let name: String
    }

    package static func rootForEdit(_ value: PlayerData, _ updated: NBT) throws -> NBT {
        guard case .compound = updated else { throw WorldError.invalid("Player NBT must remain a compound") }
        var saved = updated
        if value.nested {
            guard case .compound(var fields) = value.root, case .compound(var data)? = fields["Data"] else {
                throw WorldError.invalid("Invalid level.dat player")
            }
            data["Player"] = updated
            fields["Data"] = .compound(data)
            saved = .compound(fields)
        }
        guard (saved["DataVersion"] ?? saved["Data"]?["DataVersion"]) == (value.root["DataVersion"] ?? value.root["Data"]?["DataVersion"]) else {
            throw WorldError.invalid("Keep the profile's original DataVersion. Editing its header does not convert the player data.")
        }
        guard value.replacing(updated).position != nil else {
            throw WorldError.invalid("Player Pos must contain three Double values, for example [100d, 70d, 200d]")
        }
        return saved
    }

    package static func validatedRoot(_ value: PlayerData, _ updated: NBT) throws -> NBT {
        guard JavaWriteSupport.playerVersions.contains(value.dataVersion) else {
            throw WorldError.invalid("Player saving supports confirmed Java versions through \(MinecraftTarget.name); an unknown or newer profile is read-only")
        }
        let saved = try rootForEdit(value, updated)
        guard (saved["DataVersion"] ?? saved["Data"]?["DataVersion"])?.integer == value.dataVersion else {
            throw WorldError.invalid("The saved profile must keep its confirmed DataVersion")
        }
        return saved
    }

    @discardableResult package static func save(
        _ value: PlayerData, _ updated: NBT,
        installFile: (FileWrite) throws -> Void = { try $0.install() }
    ) throws -> PlayerData {
        let saved = try validatedRoot(value, updated)
        let root = value.world.resolvingSymlinksInPath().standardizedFileURL
        let file = value.file.standardizedFileURL
        let prefixes = [value.world.standardizedFileURL.path + "/", root.path + "/"]
        guard prefixes.contains(where: { file.path.hasPrefix($0) }) else {
            throw WorldError.invalid("Player file does not belong to this world")
        }
        let lease = try SaveLease(document: value.world, isWorld: true)
        defer { lease.release() }
        guard try DurableFile.digest(value.file) == value.digest else {
            throw WorldError.invalid("Player data changed outside Structura. Reload before saving.")
        }
        let bytes = try Deflater.encode(NBTWriter.encode(saved), gzip: true)
        try DurableFile.removeAbandonedWrites(in: value.file.deletingLastPathComponent())
        let savedPlayer = PlayerData(
            id: value.id, name: value.name, file: value.file, world: value.world, nested: value.nested,
            root: saved, player: updated, digest: Data(SHA256.hash(data: bytes)), dataVersion: value.dataVersion)
        let write = FileWrite(file: value.file, data: bytes, expected: value.digest)
        do { try installFile(write) } catch {
            if (try? write.wasInstalled(after: error)) == true { throw PlayerSaveInstallationFailure(player: savedPlayer, cause: error) }
            throw error
        }
        return savedPlayer
    }
}

package struct PlayerSaveInstallationFailure: LocalizedError {
    package let player: PlayerData
    package let cause: any Error
    package var errorDescription: String? { "The player file was written, but saving did not finish. Try saving again. " + cause.localizedDescription }
}
