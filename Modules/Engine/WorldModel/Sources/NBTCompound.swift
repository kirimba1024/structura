package struct NBTString: Hashable, Sendable {
    package let value: String

    package init(_ value: String) { self.value = value }

    package static func == (lhs: Self, rhs: Self) -> Bool { lhs.value.utf8.elementsEqual(rhs.value.utf8) }

    package func hash(into hasher: inout Hasher) {
        var text = value
        text.withUTF8 { bytes in
            hasher.combine(bytes.count)
            hasher.combine(bytes: UnsafeRawBufferPointer(bytes))
        }
    }
}

package struct NBTCompound: Hashable, Sendable, Sequence, Codable {
    private var storage: [NBTString: NBT] = [:]

    package init(_ fields: [String: NBT] = [:]) {
        storage.reserveCapacity(fields.count)
        for (key, value) in fields { storage[NBTString(key)] = value }
    }

    package var count: Int { storage.count }
    package var isEmpty: Bool { storage.isEmpty }
    package var keys: some Collection<String> { storage.keys.lazy.map(\.value) }
    package var values: some Collection<NBT> { storage.values }

    package subscript(_ key: String) -> NBT? {
        get { storage[NBTString(key)] }
        set { storage[NBTString(key)] = newValue }
        _modify { yield &storage[NBTString(key)] }
    }

    @discardableResult package mutating func updateValue(_ value: NBT, forKey key: String) -> NBT? { storage.updateValue(value, forKey: NBTString(key)) }
    @discardableResult package mutating func removeValue(forKey key: String) -> NBT? { storage.removeValue(forKey: NBTString(key)) }
    package mutating func reserveCapacity(_ count: Int) { storage.reserveCapacity(count) }

    package mutating func merge(_ other: Self, uniquingKeysWith combine: (NBT, NBT) throws -> NBT) rethrows {
        try storage.merge(other.storage, uniquingKeysWith: combine)
    }

    package mutating func merge(_ other: [String: NBT], uniquingKeysWith combine: (NBT, NBT) throws -> NBT) rethrows {
        try merge(Self(other), uniquingKeysWith: combine)
    }

    package func merging(_ other: Self, uniquingKeysWith combine: (NBT, NBT) throws -> NBT) rethrows -> Self {
        var result = self
        try result.merge(other, uniquingKeysWith: combine)
        return result
    }

    package func merging(_ other: [String: NBT], uniquingKeysWith combine: (NBT, NBT) throws -> NBT) rethrows -> Self {
        try merging(Self(other), uniquingKeysWith: combine)
    }

    package func filter(_ included: ((key: String, value: NBT)) throws -> Bool) rethrows -> Self {
        var result = Self()
        for entry in self where try included(entry) { result[entry.key] = entry.value }
        return result
    }

    package struct Iterator: IteratorProtocol {
        private var iterator: Dictionary<NBTString, NBT>.Iterator
        fileprivate init(_ iterator: Dictionary<NBTString, NBT>.Iterator) { self.iterator = iterator }
        package mutating func next() -> (key: String, value: NBT)? { iterator.next().map { ($0.key.value, $0.value) } }
    }

    package func makeIterator() -> Iterator { Iterator(storage.makeIterator()) }

    private struct Entry: Codable {
        let key: String
        let value: NBT
    }

    package init(from decoder: any Decoder) throws {
        if var entries = try? decoder.unkeyedContainer() {
            self.init()
            while !entries.isAtEnd {
                let entry = try entries.decode(Entry.self)
                guard updateValue(entry.value, forKey: entry.key) == nil else {
                    throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Duplicate NBT field: " + entry.key))
                }
            }
        } else {
            self.init(try decoder.singleValueContainer().decode([String: NBT].self))
        }
    }

    package func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        let fields = Dictionary(map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        if fields.count == count {
            try container.encode(fields)
        } else {
            try container.encode(keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.map { Entry(key: $0, value: self[$0]!) })
        }
    }
}
