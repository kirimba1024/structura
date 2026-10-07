import Foundation
import CryptoKit

enum PlayerStorage {
    static func list(_ input: URL,check: () throws -> Void = {}) throws -> [PlayerData] {
        try catalog(input,check: check).items
    }

    static func catalog(_ input: URL,check: () throws -> Void = {}) throws -> FileCatalog<PlayerData> {
        let world = try WorldDirectory(input).root.resolvingSymlinksInPath().standardizedFileURL
        let parent = world.deletingLastPathComponent()
        let caches = (parent.lastPathComponent == "saves" ? [parent.deletingLastPathComponent().appendingPathComponent("usercache.json")] : [])+[world.appendingPathComponent("usercache.json")]
        var names: [String:String] = [:]
        for cache in caches {
            try check()
            guard let size = try? cache.resourceValues(forKeys: [.fileSizeKey]).fileSize,size <= 4 << 20,
                  let bytes = try? Data(contentsOf: cache),let values = try? JSONDecoder().decode([CachedName].self,from: bytes) else { continue }
            for value in values where UUID(uuidString: value.uuid) != nil { names[value.uuid.lowercased()] = value.name }
        }
        let directory = world.appendingPathComponent("playerdata")
        let listing = FileCatalog<URL>.directory(directory,keys: [.isRegularFileKey])
        let files = listing.items.filter { $0.pathExtension == "dat" }
        guard files.count <= 4096 else { throw WorldError.invalid("This world has more than 4,096 player files") }
        var catalog = FileCatalog<PlayerData>(issues: listing.issues)
        var identities = Set<String>()
        for file in [world.appendingPathComponent("level.dat")]+files.sorted(by: { $0.path < $1.path }) {
            try check()
            do {
                let nested = file.lastPathComponent == "level.dat"
                let compressed = try Data(contentsOf: file)
                var reader = NBTReader(try Inflater.decode(compressed,limit: 8 << 20))
                let root = try reader.read()
                guard let node = nested ? root["Data"]?["Player"] : root else { continue }
                guard case .compound = node else { throw WorldError.invalid("Invalid player data in \(file.lastPathComponent)") }
                let uuid = EntityIdentity(node).map { identity -> String in
                    let compact = identity.words.map { String(format: "%08x",UInt32(bitPattern: $0)) }.joined()
                    let parts = [8,4,4,4,12]
                    var offset = compact.startIndex
                    return parts.map { length in
                        let end = compact.index(offset,offsetBy: length)
                        defer { offset = end }
                        return String(compact[offset..<end])
                    }.joined(separator: "-")
                } ?? (nested ? "local" : file.deletingPathExtension().lastPathComponent.lowercased())
                guard identities.insert(uuid).inserted else { continue }
                let name = names[uuid] ?? node["Name"]?.text ?? (nested ? "Local player" : uuid)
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

    static func save(_ value: PlayerData,_ updated: NBT,draft: any HistoryStore) throws {
        guard case .compound = updated else { throw WorldError.invalid("Player NBT must remain a compound") }
        let candidate = PlayerData(id: value.id,name: value.name,file: value.file,world: value.world,nested: value.nested,root: value.root,player: updated,digest: value.digest,dataVersion: value.dataVersion)
        guard candidate.position != nil else { throw WorldError.invalid("Keep a valid player Pos list of three numbers") }
        let root = value.world.resolvingSymlinksInPath().standardizedFileURL
        let file = value.file.standardizedFileURL
        let prefixes = [value.world.standardizedFileURL.path+"/",root.path+"/"]
        guard let prefix = prefixes.first(where: { file.path.hasPrefix($0) }) else {
            throw WorldError.invalid("Player file does not belong to this world")
        }
        let path = String(file.path.dropFirst(prefix.count))
        try FileTransaction.recover(document: value.world,isWorld: true,draft: draft)
        let lease = try SaveLease(document: value.world,isWorld: true)
        defer { lease.release() }
        guard try DurableFile.digest(value.file) == value.digest else { throw WorldError.invalid("Player data changed outside Structura. Reload before saving.") }
        var saved = updated
        if value.nested {
            guard case .compound(var fields) = value.root,case .compound(var data)? = fields["Data"] else { throw WorldError.invalid("Invalid level.dat player") }
            data["Player"] = updated; fields["Data"] = .compound(data); saved = .compound(fields)
        }
        var transaction = try FileTransaction(document: value.world,isWorld: true,draft: draft,paths: [path],lease: lease)
        do {
            let bytes = try Deflater.encode(NBTWriter.encode(saved),gzip: true)
            try DurableFile.write(bytes,to: transaction.staging.appendingPathComponent(path))
            try transaction.seal()
            try transaction.install()
            try transaction.finish()
        } catch {
            try transaction.rollback()
            throw error
        }
    }
}
