import Formats
import Foundation
import Minecraft
import WorldModel

package enum MinecraftClient {
    package static let preferredVersion = MinecraftTarget.name
    package static let resourceVersions =
        [preferredVersion, "26.3", "26.2", "26.1.2", "26.1.1", "26.1"] + (2...11).reversed().map { "1.21.\($0)" } + ["1.21", "1.20.6", "1.20.5", "1.20.4"]
    package static let resourceRange = "1.20.4–1.21.11 and 26.1–26.3"
    package static let versions = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions")

    package static func jar(_ version: String, in directory: URL = versions) -> URL {
        directory.appendingPathComponent(version).appendingPathComponent(version + ".jar")
    }

    package static func automatic(in directory: URL = versions) -> URL? {
        resourceVersions.map { jar($0, in: directory) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    package static func version(of jar: URL) -> String { jar.deletingPathExtension().lastPathComponent }

    package static func resourceVersion(_ archive: ZipArchive) throws -> String? {
        guard let metadata = try archive.read("version.json") else { return nil }
        guard let fields = try JSONSerialization.jsonObject(with: metadata) as? [String: Any], let version = fields["id"] as? String else {
            throw WorldError.invalid("Minecraft client version metadata is invalid")
        }
        guard resourceVersions.contains(version) else {
            throw WorldError.invalid("Block resources support Minecraft Java \(resourceRange); selected \(version)")
        }
        return version
    }

    package static let missing =
        "Minecraft Java \(resourceRange) resources were not found. Install a supported version or choose its client JAR in Resources → Choose Minecraft client… Full creature models use \(preferredVersion)."
}
