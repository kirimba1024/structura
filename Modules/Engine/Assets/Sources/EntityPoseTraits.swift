import CryptoKit
import Foundation
import WorldModel

package struct EntityPoseTraits: Sendable {
    private struct Profile: Decodable {
        let version: String
        let piglinLoved: Set<String>
        private enum CodingKeys: String, CodingKey {
            case version
            case piglinLoved = "piglin_loved"
        }
    }
    package let piglinLoved: Set<String>
    package let fingerprint: Data

    package static let java1211 = Result<Self, Error> {
        guard let url = AssetsResources.bundle.url(forResource: "EntityPoseTraits", withExtension: "json") else {
            throw WorldError.invalid("Creature pose traits are missing")
        }
        let data = try Data(contentsOf: url)
        let profile = try JSONDecoder().decode(Profile.self, from: data)
        guard profile.version == "1.21.1", !profile.piglinLoved.isEmpty else { throw WorldError.invalid("Creature pose traits have an unsupported version") }
        return Self(piglinLoved: profile.piglinLoved, fingerprint: Data(SHA256.hash(data: data)))
    }
}
