import Foundation

package struct EntityIdentity: Hashable, Sendable {
    package let words: [Int32]
    package var uuid: UUID {
        let value = words.map { String(format: "%08x", UInt32(bitPattern: $0)) }.joined()
        let boundaries = [8, 12, 16, 20]
        let formatted = value.enumerated().map { (boundaries.contains($0.offset) ? "-" : "") + String($0.element) }.joined()
        return UUID(uuidString: formatted)!
    }

    package init?(_ node: NBT) {
        if case .ints(let words)? = node["UUID"], words.count == 4 {
            self.words = words
        } else if case .long(let most)? = node["UUIDMost"], case .long(let least)? = node["UUIDLeast"] {
            self.words = [
                Int32(truncatingIfNeeded: most >> 32), Int32(truncatingIfNeeded: most),
                Int32(truncatingIfNeeded: least >> 32), Int32(truncatingIfNeeded: least),
            ]
        } else {
            return nil
        }
    }

    package init(uuid: UUID) {
        let bytes = withUnsafeBytes(of: uuid.uuid) { Array($0) }
        words = stride(from: 0, to: 16, by: 4).map { start in
            bytes[start..<start + 4].reduce(Int32(0)) { ($0 << 8) | Int32($1) }
        }
    }

    package static func indexed(_ nodes: [NBT]) -> [Self: NBT]? {
        var roots: [Self: NBT] = [:]
        var seen = Set<Self>()
        func visit(_ node: NBT) -> Bool {
            guard let identity = Self(node), seen.insert(identity).inserted else { return false }
            return (node["Passengers"]?.items ?? []).allSatisfy(visit)
        }
        for node in nodes {
            guard visit(node), let identity = Self(node) else { return nil }
            roots[identity] = node
        }
        return roots
    }
}
