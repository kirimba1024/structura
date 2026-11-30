import WorldModel

package struct LitematicLayout: Sendable {
    private struct Frame: Sendable {
        let name: String
        let position: SIMD3<Int>
        let size: SIMD3<Int>
        let ticks: [String: NBT]
    }
    private let named: String?
    private let frames: [Frame]

    package init(_ root: NBT, region: String? = nil) throws {
        named = region
        frames = try LitematicFormat.regions(root, named: region).map { region in
            var ticks: [String: NBT] = [:]
            for key in ["PendingBlockTicks", "PendingFluidTicks"] { ticks[key] = region.root[key] }
            return Frame(name: region.name, position: region.position, size: region.signedSize, ticks: ticks)
        }
    }

    package func regions(in root: NBT, named: String?) throws -> [LitematicFormat.Region] {
        guard self.named.map({ NBTString($0) }) == named.map({ NBTString($0) }), case .compound(let values)? = root["Regions"] else {
            throw WorldError.invalid("The Litematic layout changed")
        }
        return try frames.map { frame in
            guard let value = values[frame.name] else { throw WorldError.invalid("An original Litematic region disappeared: " + frame.name) }
            guard case .compound(var fields) = value else { throw WorldError.invalid("Invalid Litematic region") }
            fields.merge(frame.ticks) { _, original in original }
            return LitematicFormat.Region(name: frame.name, root: .compound(fields), position: frame.position, signedSize: frame.size)
        }
    }
}
