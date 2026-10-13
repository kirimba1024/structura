import Voxel
import Meshing
import MapsCore
import FileIO
import Minecraft
import Formats
import WorldModel
import Foundation
import CryptoKit

package enum PlayerStorage {
    package static func list(_ input: URL,check: () throws -> Void = {}) throws -> [PlayerData] {
        try catalog(input,check: check).items
    }

    package static func catalog(_ input: URL,check: () throws -> Void = {}) throws -> FileCatalog<PlayerData> {
        let world = try WorldDirectory(input).profileRoot.resolvingSymlinksInPath().standardizedFileURL
        let worldDirectory = try WorldDirectory(world)
        let parent = world.deletingLastPathComponent()
        let caches = (parent.lastPathComponent == "saves" ? [parent.deletingLastPathComponent().appendingPathComponent("usercache.json")] : []) +
            [parent.appendingPathComponent("usercache.json"),world.appendingPathComponent("usercache.json")]
        var names: [String:String] = [:]
        for cache in caches {
            try check()
            guard let size = try? cache.resourceValues(forKeys: [.fileSizeKey]).fileSize,size <= 4 << 20,
                  let bytes = try? Data(contentsOf: cache),let values = try? JSONDecoder().decode([CachedName].self,from: bytes) else { continue }
            for value in values where UUID(uuidString: value.uuid) != nil { names[value.uuid.lowercased()] = value.name }
        }
        let levelFile = world.appendingPathComponent("level.dat")
        var catalog = FileCatalog<PlayerData>()
        var level: NBT?,levelBytes: Data?,localID: String?
        do {
            let bytes = try WorldMetadata.bytes(levelFile)
            var reader = NBTReader(try Inflater.decode(bytes,limit: WorldMetadata.limit))
            let root = try reader.read()
            localID = try WorldMetadata.singleplayerID(root)
            level = root; levelBytes = bytes
        } catch { catalog.issues.append(FileReadIssue(file: levelFile,message: error.localizedDescription)) }
        let directory = WorldMetadata.playerDirectory(worldDirectory,level: level)
        let listing = FileCatalog<URL>.directory(directory,keys: [.isRegularFileKey])
        catalog.issues += listing.issues
        let legacy = world.appendingPathComponent("playerdata")
        if directory != legacy,FileManager.default.fileExists(atPath: legacy.path) {
            catalog.issues.append(FileReadIssue(file: legacy,message: "Both player directories exist; profiles were read from players/data"))
        }
        let files = listing.items.filter { $0.pathExtension == "dat" }
        guard files.count <= 4096 else { throw WorldError.invalid("This world has more than 4,096 player files") }
        if let localID,!files.contains(where: { $0.lastPathComponent == localID+".dat" }) {
            catalog.issues.append(FileReadIssue(file: directory.appendingPathComponent(localID+".dat"),message: "The local player profile is missing"))
        }
        var identities = Set<String>()
        for file in [levelFile]+files.sorted(by: { $0.path < $1.path }) {
            try check()
            do {
                let nested = file == levelFile
                let compressed: Data,root: NBT
                if nested {
                    guard let level,let levelBytes else { continue }
                    compressed = levelBytes; root = level
                } else {
                    compressed = try WorldMetadata.bytes(file)
                    var reader = NBTReader(try Inflater.decode(compressed,limit: WorldMetadata.limit))
                    root = try reader.read()
                }
                guard let node = nested ? root["Data"]?["Player"] : root else { continue }
                guard case .compound = node else { throw WorldError.invalid("Invalid player data in \(file.lastPathComponent)") }
                let uuid = EntityIdentity(node)?.uuid.uuidString.lowercased() ?? (nested ? "local" : file.deletingPathExtension().lastPathComponent.lowercased())
                if file.lastPathComponent == localID.map({ $0+".dat" }),EntityIdentity(node)?.uuid.uuidString.lowercased() != localID {
                    throw WorldError.invalid("The local player UUID does not match its profile")
                }
                guard identities.insert(uuid).inserted else { continue }
                let name = names[uuid] ?? node["Name"]?.text ?? (nested || uuid == localID ? "Local player" : uuid)
                catalog.items.append(PlayerData(id: uuid,name: name,file: file,world: world,nested: nested,root: root,player: node,
                    digest: Data(SHA256.hash(data: compressed)),dataVersion: root["DataVersion"]?.integer ?? root["Data"]?["DataVersion"]?.integer ?? 0))
            } catch is CancellationError { throw CancellationError() }
            catch { catalog.issues.append(FileReadIssue(file: file,message: error.localizedDescription)) }
        }
        try check()
        catalog.items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return catalog
    }

    private struct CachedName: Decodable { let uuid: String; let name: String }

    @discardableResult  package static func save(_ value: PlayerData,_ updated: NBT) throws -> PlayerData {
        guard JavaWriteSupport.playerVersions.contains(value.dataVersion) else { throw WorldError.invalid("Player saving supports confirmed Java versions through \(MinecraftTarget.name); an unknown or newer profile is read-only") }
        guard case .compound = updated else { throw WorldError.invalid("Player NBT must remain a compound") }
        let candidate = PlayerData(id: value.id,name: value.name,file: value.file,world: value.world,nested: value.nested,root: value.root,player: updated,digest: value.digest,dataVersion: value.dataVersion)
        guard candidate.position != nil else { throw WorldError.invalid("Keep a valid player Pos list of three numbers") }
        let root = value.world.resolvingSymlinksInPath().standardizedFileURL
        let file = value.file.standardizedFileURL
        let prefixes = [value.world.standardizedFileURL.path+"/",root.path+"/"]
        guard prefixes.contains(where: { file.path.hasPrefix($0) }) else {
            throw WorldError.invalid("Player file does not belong to this world")
        }
        let lease = try SaveLease(document: value.world,isWorld: true)
        defer { lease.release() }
        guard try DurableFile.digest(value.file) == value.digest else { throw WorldError.invalid("Player data changed outside Structura. Reload before saving.") }
        var saved = updated
        if value.nested {
            guard case .compound(var fields) = value.root,case .compound(var data)? = fields["Data"] else { throw WorldError.invalid("Invalid level.dat player") }
            data["Player"] = updated; fields["Data"] = .compound(data); saved = .compound(fields)
        }
        let bytes = try Deflater.encode(NBTWriter.encode(saved),gzip: true)
        guard try DurableFile.digest(value.file) == value.digest else { throw WorldError.invalid("Player data changed outside Structura. Reload before saving.") }
        try DurableFile.removeAbandonedWrites(in: value.file.deletingLastPathComponent())
        try DurableFile.write(bytes,to: value.file)
        return PlayerData(id: value.id,name: value.name,file: value.file,world: value.world,nested: value.nested,
            root: saved,player: updated,digest: Data(SHA256.hash(data: bytes)),dataVersion: value.dataVersion)
    }
}
