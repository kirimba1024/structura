import CryptoKit
import Foundation
import WorldModel

package struct NativePot: Sendable {
    private struct Capture: Decodable {
        private enum CodingKeys: String, CodingKey {
            case version
            case clientSha1 = "client_sha1"
            case decoratedPot = "decorated_pot"
        }

        let version: String
        let clientSha1: String
        let decoratedPot: Pot
        struct Pot: Decodable {
            let parts: [Part]
            struct Part: Decodable {
                let name: String
                let vertices: [[Float]]
            }
        }
    }
    package let faces: [ObjectFace]
    package let fingerprint: Data
    private static let captured = Result { () throws -> Self in
        guard let url = AssetsResources.bundle.url(forResource: "NativePot", withExtension: "json") else {
            throw WorldError.invalid("Native pot model is missing")
        }
        let data = try Data(contentsOf: url)
        let capture = try JSONDecoder().decode(Capture.self, from: data)
        guard capture.version == "1.21.1", capture.clientSha1 == "30c73b1c5da787909b2f73340419fdf13b9def88" else {
            throw WorldError.invalid("Unsupported native pot model")
        }
        let order = ["back", "left", "right", "front", "neck", "top", "bottom"]
        var faces: [ObjectFace] = []
        for name in order {
            guard let part = capture.decoratedPot.parts.first(where: { $0.name == name }), part.vertices.count % 4 == 0,
                part.vertices.allSatisfy({ $0.count == 5 && $0.allSatisfy(\.isFinite) })
            else { throw WorldError.invalid("Invalid native pot part") }
            let side = ["back": "north", "left": "west", "right": "east", "front": "south"][name]
            let texture = "entity/decorated_pot/decorated_pot_" + (side == nil ? "base" : "side")
            let size: Float = side == nil ? 32 : 16
            for index in stride(from: 0, to: part.vertices.count, by: 4) {
                let vertices = part.vertices[index..<index + 4].map { [$0[0], $0[1], $0[2], $0[3] * size, $0[4] * size] }
                faces.append(
                    ObjectFace(texture: texture, direction: side ?? name, vertices: vertices, tint: nil, surface: .init(alpha: .opaque, singleSided: true)))
            }
        }
        guard faces.count == 28 else { throw WorldError.invalid("Incomplete native pot model") }
        return Self(faces: faces, fingerprint: Data(SHA256.hash(data: data)))
    }
    package static func load() throws -> Self { try captured.get() }
}
