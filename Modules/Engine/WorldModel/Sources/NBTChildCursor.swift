package struct NBTChildCursor {
    package let value: NBT
    package let depth: Int
    private let sortedFieldNames: [String]
    package private(set) var index = 0

    package init(_ value: NBT, depth: Int) {
        self.value = value
        self.depth = depth
        if case .compound(let fields) = value {
            sortedFieldNames = fields.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        } else {
            sortedFieldNames = []
        }
    }

    package mutating func next() -> (String?, NBT)? {
        defer { index += 1 }
        switch value {
        case .compound(let fields): return index < sortedFieldNames.count ? (sortedFieldNames[index], fields[sortedFieldNames[index]]!) : nil
        case .list(_, let items): return index < items.count ? (nil, items[index]) : nil
        default: return nil
        }
    }
}
