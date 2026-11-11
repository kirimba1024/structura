import Assets

package struct ResourceSuggestions {
    package init() {}
    private var query: String?
    private var entries: [ResourceGuide.Entry] = []
    private var submitted: String?

    package mutating func cancelSubmission() { submitted = nil }

    package func matching(_ query: String) -> [ResourceGuide.Entry] { self.query == query ? entries : [] }

    package mutating func submit(_ query: String) -> ResourceGuide.Entry? {
        guard self.query == query else {
            submitted = query
            return nil
        }
        return entries.first
    }

    package mutating func receive(_ entries: [ResourceGuide.Entry], for query: String, current: String) -> ResourceGuide.Entry? {
        guard query == current else { return nil }
        self.query = query
        self.entries = entries
        guard submitted == query else {
            submitted = nil
            return nil
        }
        submitted = nil
        return entries.first
    }
}
