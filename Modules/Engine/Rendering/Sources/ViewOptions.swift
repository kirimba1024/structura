import RenderStyle
import Foundation

package struct RenderFlags: OptionSet, Sendable {
    package let rawValue: UInt32
    package static let disableFaceShading = Self(rawValue: RenderDisableFaceShading)
    package static let disableAmbientOcclusion = Self(rawValue: RenderDisableAmbientOcclusion)
    package static let hideCreatures = Self(rawValue: RenderHideCreatures)
    package static let showSurfaceGrid = Self(rawValue: RenderShowSurfaceGrid)
    package init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
}

package struct ViewOptions: Equatable, Codable, Sendable {
    package var faceShading = true
    package var ambientOcclusion = true
    package var animatedTextures = true
    package var fluidFog = true
    package var showsCreatures = true
    package var chunkColumns = false
    package var sectionGrid = false
    package var surfaceGrid = false

    package var renderFlags: RenderFlags {
        var flags: RenderFlags = []
        if !faceShading { flags.insert(.disableFaceShading) }
        if !ambientOcclusion { flags.insert(.disableAmbientOcclusion) }
        if !showsCreatures { flags.insert(.hideCreatures) }
        if surfaceGrid { flags.insert(.showSurfaceGrid) }
        return flags
    }

    package var shaderFlags: Float { Float(renderFlags.rawValue) }
    package init(faceShading: Bool = true, ambientOcclusion: Bool = true, animatedTextures: Bool = true, fluidFog: Bool = true, showsCreatures: Bool = true, chunkColumns: Bool = false, sectionGrid: Bool = false, surfaceGrid: Bool = false) {
        self.faceShading = faceShading
        self.ambientOcclusion = ambientOcclusion
        self.animatedTextures = animatedTextures
        self.fluidFog = fluidFog
        self.showsCreatures = showsCreatures
        self.chunkColumns = chunkColumns
        self.sectionGrid = sectionGrid
        self.surfaceGrid = surfaceGrid
    }
}
