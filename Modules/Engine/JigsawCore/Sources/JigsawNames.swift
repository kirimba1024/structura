import Foundation
import WorldModel

package enum JigsawNames {
    package static func checked(_ name: String) throws -> String {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 80, !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw WorldError.invalid("Choose a name with 1–80 characters")
        }
        return value
    }

    package static func slug(_ name: String) -> String {
        let latin = (name.applyingTransform(.toLatin, reverse: false) ?? name).folding(
            options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let pieces = latin.lowercased().unicodeScalars.split { !(97...122).contains($0.value) && !(48...57).contains($0.value) }
        let value = pieces.map(String.init).joined(separator: "_")
        return value.isEmpty ? "structures" : String(value.prefix(64))
    }

    package static func label(_ id: String) -> String {
        String(id.split(separator: ":").last ?? Substring(id)).replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "/", with: " / ").capitalized
    }

    package static func project(_ name: String) throws -> JigsawProject {
        let name = try checked(name)
        var project = JigsawProject(id: slug(name) + ":main", description: name)
        project.displayName = name
        return project
    }

    package static func partID(_ name: String, in project: JigsawProject) throws -> String {
        let namespace = String(try JigsawID.canonical(project.id).split(separator: ":")[0])
        let base = slug(try checked(name))
        let used = Set(project.parts.map(\.id))
        var id = namespace + ":" + base
        var suffix = 2
        while used.contains(id) {
            id = namespace + ":" + base + "_\(suffix)"
            suffix += 1
        }
        return id
    }
}
