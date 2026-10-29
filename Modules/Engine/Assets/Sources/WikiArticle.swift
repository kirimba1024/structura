import Foundation

package enum WikiArticle {
    package static func source(_ title: String) -> URL {
        var value = URLComponents()
        value.scheme = "https"; value.host = "minecraft.wiki"
        value.path = "/w/"+title.replacingOccurrences(of: " ",with: "_")
        return value.url!
    }

    package static func title(from url: URL) -> String? {
        guard url.scheme == "https",url.host == "minecraft.wiki",url.path.hasPrefix("/w/") else { return nil }
        let title = String(url.path.dropFirst(3)).replacingOccurrences(of: "_",with: " ")
        guard !title.isEmpty,!title.contains(":"),title.count <= 240 else { return nil }
        return title
    }
}
