import Foundation

struct ViewOptions: Equatable, Sendable {
    var fullbright = false
    var faceShading = true
    var ambientOcclusion = true
    var animatedTextures = true
    var showsCreatures = true
    var chunkColumns = false
    var sectionGrid = false

    var shaderFlags: Float {
        Float((fullbright ? 1 : 0) | (faceShading ? 0 : 2) | (ambientOcclusion ? 0 : 4) | (showsCreatures ? 0 : 8))
    }
}
