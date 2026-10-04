import Foundation
import CryptoKit

enum EntityTree {
    static func roots(_ entities: [WorldEntity]) throws -> [NBT] {
        var descendants: [Data: Int] = [:]
        for entity in entities {
            for child in entity.data["Passengers"]?.items ?? [] {
                descendants[try digest(child),default: 0] += 1
            }
        }
        var result: [NBT] = []
        for entity in entities {
            let key = try digest(entity.data)
            if descendants[key,default: 0] > 0 { descendants[key]! -= 1 }
            else { result.append(entity.data) }
        }
        return result
    }

    static func position(_ node: NBT) throws -> SIMD3<Double> {
        let values = node["Pos"]?.items.compactMap(\.number) ?? []
        guard values.count == 3,values.allSatisfy({ $0.isFinite && abs($0) < 30_000_001 }) else { throw WorldError.invalid("Invalid entity position") }
        return SIMD3(values[0],values[1],values[2])
    }

    static func block(_ node: NBT) throws -> BlockPosition {
        let p = try position(node)
        return BlockPosition(x: Int(floor(p.x)),y: Int(floor(p.y)),z: Int(floor(p.z)))
    }

    static func validate(_ nodes: [NBT]) throws {
        let entities = try WorldEntity.read(.list(type: 10,nodes))
        guard entities.allSatisfy({ !["minecraft:player","Player","player"].contains($0.id) }) else { throw WorldError.invalid("Players cannot be included in an entity operation") }
        guard nodes.reduce(0,{ $0+$1.byteCount }) <= 16 << 20 else { throw WorldError.invalid("Entity data exceeds 16 MiB") }
    }

    static func difference(from before: [NBT],to after: [NBT]) throws -> (added: [NBT],removed: [NBT]) {
        func subtract(_ nodes: [NBT],_ excluded: [NBT]) throws -> [NBT] {
            var counts: [Data: Int] = [:],result: [NBT] = []
            for node in excluded { counts[try digest(node),default: 0] += 1 }
            for node in nodes {
                let key = try digest(node)
                if counts[key,default: 0] > 0 { counts[key]! -= 1 }
                else { result.append(node) }
            }
            return result
        }
        return (try subtract(after,before),try subtract(before,after))
    }

    static func translated(_ nodes: [NBT],by delta: SIMD3<Double>,copy: Bool = false) throws -> [NBT] {
        try validate(nodes)
        var identifiers: [NBTIdentity: NBT] = [:]
        func collect(_ node: NBT) {
            if let identity = NBTIdentity(node["UUID"]) { identifiers[identity] = uuid() }
            for child in node["Passengers"]?.items ?? [] { collect(child) }
        }
        if copy { for node in nodes { collect(node) } }
        func move(_ node: NBT) throws -> NBT {
            guard case .compound(var fields) = node else { throw WorldError.invalid("Invalid entity compound") }
            let p = try position(node)+delta
            fields["Pos"] = .list(type: 6,[.double(p.x),.double(p.y),.double(p.z)])
            let anchored = try ObjectAnchors.map(.compound(fields)) { point in
                let values = [Double(point.x)+delta.x,Double(point.y)+delta.y,Double(point.z)+delta.z]
                guard values.allSatisfy({ $0.rounded() == $0 && abs($0) <= 30_000_000 }) else { throw WorldError.invalid("Entity anchor cannot be translated") }
                return BlockPosition(x: Int(values[0]),y: Int(values[1]),z: Int(values[2]))
            }
            if case .compound(let moved) = anchored { fields = moved }
            if copy {
                fields["UUID"] = NBTIdentity(fields["UUID"]).flatMap { identifiers[$0] } ?? uuid()
                fields["UUIDMost"] = nil; fields["UUIDLeast"] = nil
                for key in ["Owner","OwnerUUID","LoveCause","AngryAt"] {
                    if let id = NBTIdentity(fields[key]),let replacement = identifiers[id] { fields[key] = replacement }
                }
                for key in ["Leash","leash"] {
                    if case .compound(var leash)? = fields[key],let id = NBTIdentity(leash["UUID"]),let replacement = identifiers[id] {
                        leash["UUID"] = replacement; fields[key] = .compound(leash)
                    }
                }
                if case .list(let type,let trusted)? = fields["Trusted"] {
                    fields["Trusted"] = .list(type: type,trusted.map { value in NBTIdentity(value).flatMap { identifiers[$0] } ?? value })
                }
            }
            if let passengers = fields["Passengers"] { fields["Passengers"] = .list(type: 10,try passengers.compounds("Passengers").map(move)) }
            return .compound(fields)
        }
        let result = try nodes.map(move)
        try validate(result)
        return result
    }

    private static func digest(_ node: NBT) throws -> Data { Data(SHA256.hash(data: try NBTWriter.encode(node))) }
    private static func uuid() -> NBT {
        let bytes = withUnsafeBytes(of: UUID().uuid) { Array($0) }
        var words: [Int32] = []
        for i in stride(from: 0,to: 16,by: 4) {
            var word: UInt32 = 0
            for j in i..<(i+4) { word = word << 8 | UInt32(bytes[j]) }
            words.append(Int32(bitPattern: word))
        }
        return .ints(words)
    }
}

private struct NBTIdentity: Hashable {
    let words: [Int32]
    init?(_ value: NBT?) {
        guard case .ints(let words)? = value,words.count == 4 else { return nil }
        self.words = words
    }
}
