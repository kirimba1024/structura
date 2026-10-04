import Foundation
import CryptoKit

struct PlayerData: Identifiable, Sendable {
    let id: String
    let name: String
    let file: URL
    let world: URL
    let nested: Bool
    let root: NBT
    let player: NBT
    let digest: Data
    let dataVersion: Int
    var position: SIMD3<Double>? {
        let values = player["Pos"]?.items.compactMap(\.number) ?? []
        guard values.count == 3,values.allSatisfy(\.isFinite),abs(values[0]) <= 30_000_000,abs(values[2]) <= 30_000_000,abs(values[1]) < 2048 else { return nil }
        return SIMD3(values[0],values[1],values[2])
    }
    var dimension: String {
        if let name = player["Dimension"]?.text { return name }
        switch player["Dimension"]?.integer {
        case -1: return "minecraft:the_nether"
        case 1: return "minecraft:the_end"
        default: return "minecraft:overworld"
        }
    }

    static func list(_ input: URL,check: () throws -> Void = {}) throws -> [Self] {
        let world = try WorldDirectory(input).root,manager = FileManager.default
        let cache = world.appendingPathComponent("usercache.json")
        let names = ((try? Data(contentsOf: cache)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [[String: Any]] ?? [])
            .reduce(into: [String: String]()) { result,value in
                if let uuid = value["uuid"] as? String,let name = value["name"] as? String { result[uuid.lowercased()] = name }
            }
        let directory = world.appendingPathComponent("playerdata")
        let files = (try? manager.contentsOfDirectory(at: directory,includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        guard files.count <= 4096 else { throw WorldError.invalid("This world has more than 4,096 player files") }
        var players: [Self] = []
        var identities = Set<String>()
        for file in [world.appendingPathComponent("level.dat")]+files.filter({ $0.pathExtension == "dat" }).sorted(by: { $0.path < $1.path }) {
            try check()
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
            players.append(Self(id: uuid,name: name,file: file,world: world,nested: nested,root: root,player: node,
                digest: Data(SHA256.hash(data: compressed)),dataVersion: root["DataVersion"]?.integer ?? root["Data"]?["DataVersion"]?.integer ?? 0))
        }
        return players.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func save(_ updated: NBT,draft: DocumentDraft) throws {
        guard case .compound = updated else { throw WorldError.invalid("Player NBT must remain a compound") }
        let candidate = Self(id: id,name: name,file: file,world: world,nested: nested,root: root,player: updated,digest: digest,dataVersion: dataVersion)
        guard candidate.position != nil else { throw WorldError.invalid("Keep a valid player Pos list of three numbers") }
        let lease = try SaveLease(document: world,isWorld: true)
        defer { lease.release() }
        guard try DurableFile.digest(file) == digest else { throw WorldError.invalid("Player data changed outside Structura. Reload before saving.") }
        var saved = updated
        if nested {
            guard case .compound(var fields) = root,case .compound(var data)? = fields["Data"] else { throw WorldError.invalid("Invalid level.dat player") }
            data["Player"] = updated; fields["Data"] = .compound(data); saved = .compound(fields)
        }
        let path = String(file.path.dropFirst(world.path.count+1))
        var transaction = try FileTransaction(document: world,isWorld: true,draft: draft,paths: [path],lease: lease)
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
