import WorldModel

package enum StructureContainer: CaseIterable, Equatable, Sendable {
    case java, alpha, litematic, bedrock, sponge, wrappedSponge

    package var isSponge: Bool { self == .sponge || self == .wrappedSponge }

    package func content(_ root: NBT) -> NBT { self == .wrappedSponge ? root["Schematic"] ?? root : root }

    package func matches(_ root: NBT) -> Bool {
        switch self {
        case .java:
            return root["size"] != nil && (root["palette"] != nil || root["palettes"] != nil || root["blocks"] != nil)
        case .alpha:
            return dimensions(root) && root["Materials"] != nil && root["Blocks"] != nil && root["Data"] != nil
        case .litematic:
            return root["Version"] != nil && root["MinecraftDataVersion"] != nil && root["Regions"] != nil
        case .bedrock:
            return root["format_version"] != nil && root["size"] != nil && root["structure_world_origin"] != nil && root["structure"] != nil
        case .sponge:
            return dimensions(root) && root["Version"] != nil
                && (!Self.alpha.matches(root) || root["Palette"] != nil || root["BlockData"] != nil || root["Blocks"]?.tag == 10)
        case .wrappedSponge:
            return root["Schematic"].map { Self.sponge.matches($0) } ?? false
        }
    }

    package static func detect(_ root: NBT) throws -> Self {
        let headers = allCases.filter { $0.matches(root) }
        guard headers.count <= 1 else { throw WorldError.invalid("Ambiguous structure container: multiple format headers") }
        if let header = headers.first { return header }
        if root["format_version"] != nil { return .bedrock }
        if root["Materials"] != nil { return .alpha }
        if root["Regions"] != nil { return .litematic }
        if root["Schematic"]?["Version"] != nil { return .wrappedSponge }
        if root["Version"] != nil { return .sponge }
        if root["size"] != nil { return .java }
        throw WorldError.unsupportedStructureFormat
    }

    private func dimensions(_ root: NBT) -> Bool {
        root["Width"] != nil && root["Height"] != nil && root["Length"] != nil
    }
}
