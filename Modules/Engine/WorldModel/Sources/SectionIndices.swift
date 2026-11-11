import Foundation

package struct SectionIndices: RandomAccessCollection, Equatable, Codable, Sendable {
    package let count: Int
    @usableFromInline let bits: Int
    @usableFromInline let uniform: UInt16
    @usableFromInline let words: [UInt64]
    package var startIndex: Int { 0 }
    package var endIndex: Int { count }
    package var byteCount: Int { words.count * MemoryLayout<UInt64>.stride }
    package var uniformValue: UInt16? { bits == 0 ? uniform : nil }
    package var packedData: Data {
        var serializedWords = [UInt64(count), UInt64(bits), UInt64(uniform)] + words
        for wordIndex in serializedWords.indices { serializedWords[wordIndex] = serializedWords[wordIndex].littleEndian }
        return serializedWords.withUnsafeBytes { Data($0) }
    }

    package init(_ values: [UInt16]) {
        count = values.count
        let firstValue = values.first ?? 0
        guard values.contains(where: { $0 != firstValue }) else {
            bits = 0
            uniform = firstValue
            words = []
            return
        }
        bits = UInt16.bitWidth - (values.max() ?? 0).leadingZeroBitCount
        uniform = 0
        var packedWords = [UInt64](repeating: 0, count: (count * bits + UInt64.bitWidth - 1) / UInt64.bitWidth)
        for (index, value) in values.enumerated() {
            let bitOffset = index * bits
            let wordIndex = bitOffset / UInt64.bitWidth
            let bitShift = bitOffset % UInt64.bitWidth
            packedWords[wordIndex] |= UInt64(value) << bitShift
            if bitShift + bits > UInt64.bitWidth { packedWords[wordIndex + 1] |= UInt64(value) >> (UInt64.bitWidth - bitShift) }
        }
        words = packedWords
    }

    @inlinable package subscript(index: Int) -> UInt16 {
        precondition(index >= 0 && index < count)
        guard bits > 0 else { return uniform }
        let bitOffset = index * bits
        let wordIndex = bitOffset / UInt64.bitWidth
        let bitShift = bitOffset % UInt64.bitWidth
        var unpackedValue = words[wordIndex] >> bitShift
        if bitShift + bits > UInt64.bitWidth { unpackedValue |= words[wordIndex + 1] << (UInt64.bitWidth - bitShift) }
        return UInt16(unpackedValue & ((1 << bits) - 1))
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.count == rhs.count && lhs.bits == rhs.bits && lhs.uniform == rhs.uniform && lhs.words == rhs.words
    }

    package init(from decoder: any Decoder) throws {
        self.init(try decoder.singleValueContainer().decode([UInt16].self))
    }

    package func encode(to encoder: any Encoder) throws {
        var container = encoder.unkeyedContainer()
        for value in self { try container.encode(value) }
    }
}
