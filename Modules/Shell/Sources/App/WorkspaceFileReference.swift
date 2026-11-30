import Foundation

struct WorkspaceFileReference: Codable, Equatable {
    private var url: URL
    private var bookmark: Data?
    var location: URL { url }

    init(_ url: URL) {
        self.url = url
        bookmark = try? url.bookmarkData()
    }

    init(from decoder: Decoder) throws {
        if let legacy = try? decoder.singleValueContainer().decode(String.self) {
            if legacy.hasPrefix("/") { url = URL(fileURLWithPath: legacy) } else { url = try decoder.singleValueContainer().decode(URL.self) }
            bookmark = nil
        } else {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            url = try values.decode(URL.self, forKey: .url)
            bookmark = try? values.decode(Data.self, forKey: .bookmark)
        }
    }

    mutating func resolve() -> URL {
        if let bookmark {
            var stale = false
            if let resolved = try? URL(
                resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                relativeTo: nil, bookmarkDataIsStale: &stale)
            {
                url = resolved
                if stale { self.bookmark = (try? resolved.bookmarkData()) ?? bookmark }
                return resolved
            }
        }
        bookmark = try? url.bookmarkData()
        return url
    }
}
