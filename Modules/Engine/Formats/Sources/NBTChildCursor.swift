import WorldModel

struct NBTChildCursor {
    let value: NBT
    let depth: Int
    private let names: [String]
    private(set) var index = 0

    init(_ value: NBT,depth: Int) {
        self.value = value; self.depth = depth
        if case .compound(let fields) = value { names = fields.keys.sorted() } else { names = [] }
    }

    mutating func next() -> (String?,NBT)? {
        defer { index += 1 }
        switch value {
        case .compound(let fields): return index < names.count ? (names[index],fields[names[index]]!) : nil
        case .list(_,let items): return index < items.count ? (nil,items[index]) : nil
        default: return nil
        }
    }
}
