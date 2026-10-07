import Foundation

struct ModelPart: Decodable,Sendable {
    struct Cube: Decodable,Sendable { let quads: [[[Float]]] }
    let transform: [Float]
    let cubes: [Cube]
    let children: [String: ModelPart]
    var visible: Bool? = nil
}

