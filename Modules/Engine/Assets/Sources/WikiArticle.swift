import Foundation

package enum WikiArticle {
    private static let titles: [WikiSchema.Resource: String] = [.init(resourceID: "minecraft:wither", kind: .effect): "Wither (effect)"]

    package static func resource(for title: String) -> WikiSchema.Resource? {
        let title = title.replacingOccurrences(of: "_", with: " ").lowercased()
        if title == "wither (status effect)" { return .init(resourceID: "minecraft:wither", kind: .effect) }
        return titles.first { $0.value.lowercased() == title }?.key
    }

    package static func source(_ title: String, resource: WikiSchema.Resource? = nil) -> URL {
        var value = URLComponents()
        value.scheme = "https"
        value.host = "minecraft.wiki"
        value.path = "/w/" + (resource.flatMap { titles[$0] } ?? title).replacingOccurrences(of: " ", with: "_")
        return value.url!
    }

    package static func title(from url: URL) -> String? {
        guard url.scheme == "https", url.host == "minecraft.wiki", url.path.hasPrefix("/w/") else { return nil }
        let title = String(url.path.dropFirst(3)).replacingOccurrences(of: "_", with: " ")
        guard !title.isEmpty, !title.contains(":"), title.count <= 240 else { return nil }
        return title
    }
}
