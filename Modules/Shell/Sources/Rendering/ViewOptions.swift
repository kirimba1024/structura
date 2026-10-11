import RenderStyle
import Foundation

struct RenderFlags: OptionSet, Sendable {
    let rawValue: UInt32
    static let disableFaceShading = Self(rawValue: RenderDisableFaceShading)
    static let disableAmbientOcclusion = Self(rawValue: RenderDisableAmbientOcclusion)
    static let hideCreatures = Self(rawValue: RenderHideCreatures)
    static let showSurfaceGrid = Self(rawValue: RenderShowSurfaceGrid)
}

struct ViewOptions: Equatable, Sendable {
    var faceShading = true
    var ambientOcclusion = true
    var animatedTextures = true
    var fluidFog = true
    var showsCreatures = true
    var chunkColumns = false
    var sectionGrid = false
    var surfaceGrid = false

    var renderFlags: RenderFlags {
        var flags: RenderFlags = []
        if !faceShading { flags.insert(.disableFaceShading) }
        if !ambientOcclusion { flags.insert(.disableAmbientOcclusion) }
        if !showsCreatures { flags.insert(.hideCreatures) }
        if surfaceGrid { flags.insert(.showSurfaceGrid) }
        return flags
    }

    var shaderFlags: Float { Float(renderFlags.rawValue) }
}
