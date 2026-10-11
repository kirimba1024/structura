package struct RecencyOrder<Key: Hashable & Sendable>: Sendable {
    package init() {}
    private struct Link: Sendable {
        var previous: Key?
        var next: Key?
    }
    private var links: [Key: Link] = [:]
    private var newest: Key?
    package private(set) var oldest: Key?
    package var count: Int { links.count }
    package static var entryBytes: Int { MemoryLayout<Key>.stride*3+96 }

    package mutating func touch(_ key: Key) {
        guard newest != key else { return }
        remove(key)
        links[key] = Link(previous: newest,next: nil)
        if let newest { links[newest]?.next = key }
        else { oldest = key }
        newest = key
    }

    package mutating func remove(_ key: Key) {
        guard let link = links.removeValue(forKey: key) else { return }
        if let previous = link.previous { links[previous]?.next = link.next }
        else { oldest = link.next }
        if let next = link.next { links[next]?.previous = link.previous }
        else { newest = link.previous }
    }

    package mutating func removeAll() {
        links.removeAll(); oldest = nil; newest = nil
    }
}
