import RenderStyle

package struct SurfaceMaterial: Hashable, Decodable, Sendable {
    package enum Alpha: Equatable, Sendable { case opaque, cutout, blend }
    package var flags: UInt32
    package var alpha: Alpha { flags & RenderSurfaceOpaque != 0 ? .opaque : flags & RenderSurfaceBlend != 0 ? .blend : .cutout }
    package var cutoff: Float { RenderSurfaceAlphaCutoff(flags) }
    package var mipmapped: Bool { flags & RenderSurfaceMipmap != 0 }
    package var singleSided: Bool { flags & RenderSurfaceSingleSided != 0 }
    package var limitsOpacity: Bool { flags & RenderSurfaceLegacyOpacity != 0 }
    package var emissive: Bool { flags & RenderSurfaceEmissive != 0 }
    package var shaded: Bool { flags & RenderSurfaceUnshaded == 0 }
    package var fadesToBlack: Bool { flags & RenderSurfaceFadeFog != 0 }
    package var usesHurtOverlay: Bool { flags & RenderSurfaceNoOverlay == 0 }
    package func opacity(_ alpha: Float) -> Float { RenderSurfaceOpacity(alpha, flags) }

    package init(
        alpha: Alpha, cutoff: Float = 0.5, mipmapped: Bool = false, singleSided: Bool = false, limitsOpacity: Bool = false, emissive: Bool = false,
        shaded: Bool = true, fadesToBlack: Bool = false, hurtOverlay: Bool = true
    ) {
        flags =
            (singleSided ? RenderSurfaceSingleSided : RenderSurfaceTwoSided)
            | (alpha == .opaque ? RenderSurfaceOpaque : alpha == .blend ? RenderSurfaceBlend : 0)
            | (cutoff > 0 && cutoff < 0.5 ? RenderSurfaceLowAlphaCutoff : 0) | (mipmapped ? RenderSurfaceMipmap : 0)
            | (limitsOpacity ? RenderSurfaceLegacyOpacity : 0) | (emissive ? RenderSurfaceEmissive : 0) | (shaded ? 0 : RenderSurfaceUnshaded)
            | (fadesToBlack ? RenderSurfaceFadeFog : 0) | (hurtOverlay ? 0 : RenderSurfaceNoOverlay)
    }

    package init(flags: UInt32) { self.flags = flags }
}

package enum BlockSurface: UInt32, Sendable, Decodable {
    case legacyOpaque = 0
    case cutoutMipped = 1
    case legacyTranslucent = 2
    case legacyCross = 3
    case opaque = 4
    case cutout = 5
    case translucent = 6
    case tripwire = 7

    package var material: SurfaceMaterial { SurfaceMaterial(flags: RenderSurfaceFlagsForTerrain(rawValue)) }
    package var kind: MaterialKind {
        if self == .legacyCross { return .cross }
        switch material.alpha {
        case .opaque: return .opaque
        case .cutout: return .cutout
        case .blend: return .translucent
        }
    }
    package static func legacy(_ kind: MaterialKind) -> Self { Self(rawValue: kind.rawValue)! }
}
