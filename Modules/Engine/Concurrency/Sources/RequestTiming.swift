package enum RequestTiming {
    package static let resourceSearch: Duration = .milliseconds(60)
}

package struct ResourceSearchInput: Sendable {
    private var query: String?
    package init() {}
    package mutating func receive(_ query: String, typing: Bool = true) -> Bool {
        let changed = self.query != nil && self.query != query
        self.query = query
        return typing && changed
    }
}
