import Foundation
import WorldModel

package struct EntityAnimationLibrary: Sendable {
    private struct Capture: Decodable {
        let version: String
        let clientSHA256: String
        let mappingSHA1: String
        let clips: [String: [String: EntityAnimationDefinition]]
        private enum CodingKeys: String, CodingKey {
            case version, clips
            case clientSHA256 = "client_sha256"
            case mappingSHA1 = "mapping_sha1"
        }
    }
    package let clips: [String: [String: EntityAnimationDefinition]]
    private static let captured = Result { () throws -> Self in
        guard let url = AssetsResources.bundle.url(forResource: "EntityAnimations", withExtension: "json") else {
            throw WorldError.invalid("The native creature animation catalog is missing")
        }
        let data = try Data(contentsOf: url)
        let capture = try JSONDecoder().decode(Capture.self, from: data)
        guard capture.version == "1.21.1",
            capture.clientSHA256 == "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99",
            capture.mappingSHA1 == "2244b6f072256667bcd9a73df124d6c58de77992",
            !capture.clips.isEmpty, capture.clips.values.allSatisfy({ !$0.isEmpty && $0.values.allSatisfy(\.valid) })
        else { throw WorldError.invalid("Invalid native creature animation catalog") }
        return Self(clips: capture.clips)
    }
    package static func load() throws -> Self { try captured.get() }
}
