import WorldModel

package struct LitematicLayout: Sendable {
    private struct Frame: Sendable {
        let name: String
        let position: SIMD3<Int>
        let size: SIMD3<Int>
    }
    private let named: String?
    private let frames: [Frame]

    package init(_ root: NBT, region: String? = nil) throws {
        named = region
        frames = try LitematicFormat.regions(root, named: region).map { Frame(name: $0.name, position: $0.position, size: $0.signedSize) }
    }

    package func regions(in root: NBT, named: String?) throws -> [LitematicFormat.Region] {
        guard self.named.map({ NBTString($0) }) == named.map({ NBTString($0) }), case .compound(let values)? = root["Regions"] else {
            throw WorldError.invalid("The Litematic layout changed")
        }
        return try frames.map { frame in
            guard let value = values[frame.name] else { throw WorldError.invalid("An original Litematic region disappeared: " + frame.name) }
            return LitematicFormat.Region(name: frame.name, root: value, position: frame.position, signedSize: frame.size)
        }
    }
}
