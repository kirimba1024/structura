import Formats
import Foundation

package enum VillagerHat: String, Decodable, Sendable {
    case none, partial, full

    package static func load(_ archive: ZipArchive) -> (hats: [String: Self], issues: [String]) {
        struct Metadata: Decodable {
            struct Section: Decodable { let hat: VillagerHat? }
            let villager: Section?
        }
        let prefix = "assets/minecraft/textures/"
        var hats: [String: Self] = [:]
        var issues: [String] = []
        for name in archive.entries.keys.sorted()
        where name.hasSuffix(".png.mcmeta") && ["villager", "zombie_villager"].contains(where: { name.hasPrefix(prefix + "entity/" + $0 + "/") }) {
            guard archive.entries[String(name.dropLast(7))] != nil else { continue }
            do {
                guard let data = try archive.read(name) else { continue }
                if let hat = try JSONDecoder().decode(Metadata.self, from: data).villager?.hat {
                    hats[String(name.dropFirst(prefix.count).dropLast(11))] = hat
                }
            } catch { issues.append("Villager hat metadata unavailable: " + name + " · " + error.localizedDescription) }
        }
        return (hats, issues)
    }
}
