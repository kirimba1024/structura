import Foundation
import WorldModel

package struct EntityCopy {
    private var identifiers: [EntityIdentity: EntityIdentity] = [:]

    package init(_ nodes: [NBT]) throws {
        func collect(_ node: NBT) throws {
            if let identity = EntityIdentity(node) {
                guard identifiers[identity] == nil else { throw WorldError.invalid("Cannot copy entities with duplicate UUIDs; repair their identities first") }
                identifiers[identity] = EntityIdentity(uuid: UUID())
            }
            for child in node["Passengers"]?.items ?? [] { try collect(child) }
        }
        for node in nodes { try collect(node) }
    }

    package func fields(_ original: NBTCompound) -> NBTCompound {
        var fields = original
        let identity = EntityIdentity(.compound(original)).flatMap { identifiers[$0] } ?? EntityIdentity(uuid: UUID())
        write(identity, to: &fields)
        for key in ["Owner", "OwnerUUID", "LoveCause", "AngryAt"] {
            if let value = fields[key] { fields[key] = replacing(value) }
        }
        for key in ["Leash", "leash"] {
            guard case .compound(var leash)? = fields[key] else { continue }
            if let previous = EntityIdentity(.compound(leash)), let identity = identifiers[previous] {
                write(identity, to: &leash)
            } else if let value = leash["UUID"] {
                leash["UUID"] = replacing(value)
            }
            fields[key] = .compound(leash)
        }
        if case .list(let type, let trusted)? = fields["Trusted"] {
            fields["Trusted"] = .list(type: type, trusted.map(replacing))
        }
        return fields
    }

    private func replacing(_ value: NBT) -> NBT {
        let previous: EntityIdentity?
        if case .string(let text) = value, let uuid = UUID(uuidString: text) {
            previous = EntityIdentity(uuid: uuid)
        } else {
            previous = EntityIdentity(.compound(["UUID": value]))
        }
        guard let previous, let identity = identifiers[previous] else { return value }
        return value.tag == 8 ? .string(identity.uuid.uuidString.lowercased()) : .ints(identity.words)
    }

    private func write(_ identity: EntityIdentity, to fields: inout NBTCompound) {
        if fields["UUID"] == nil, fields["UUIDMost"] != nil || fields["UUIDLeast"] != nil {
            let words = identity.words.map { UInt64(UInt32(bitPattern: $0)) }
            fields["UUIDMost"] = .long(Int64(bitPattern: words[0] << 32 | words[1]))
            fields["UUIDLeast"] = .long(Int64(bitPattern: words[2] << 32 | words[3]))
        } else {
            fields["UUID"] = .ints(identity.words)
            fields["UUIDMost"] = nil
            fields["UUIDLeast"] = nil
        }
    }
}
