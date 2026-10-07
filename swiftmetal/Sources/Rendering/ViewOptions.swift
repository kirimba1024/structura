import Foundation

struct ViewOptions: Equatable, Sendable {
    var faceShading = true
    var ambientOcclusion = true
    var animatedTextures = true
    var fluidFog = true
    var showsCreatures = true
    var chunkColumns = false
    var sectionGrid = false
    var surfaceGrid = false

    var shaderFlags: Float {
        Float((faceShading ? 0 : 2) | (ambientOcclusion ? 0 : 4) | (showsCreatures ? 0 : 8) | (surfaceGrid ? 16 : 0))
    }
}
