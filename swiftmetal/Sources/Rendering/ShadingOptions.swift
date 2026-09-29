import Foundation

struct ShadingOptions: Equatable, Sendable {
    var fullbright = false
    var faceShading = true
    var ambientOcclusion = true
    var animatedTextures = true

    var shaderFlags: Float {
        Float((fullbright ? 1 : 0) | (faceShading ? 0 : 2) | (ambientOcclusion ? 0 : 4))
    }
}
