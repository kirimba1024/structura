import Foundation
import WorldModel

package struct NBTListRecords: Sendable {
    package let elementType: UInt8
    package var count: Int { records.count }
    private let source: Data
    private let payload: Range<Int>
    private let records: [Range<Int>]
    private let littleEndian: Bool

    package static func read(_ data: Data, at path: [String], littleEndian: Bool = false, check: @Sendable () throws -> Void = {}) throws -> Self? {
        try check()
        guard data.count <= 64 << 20 else { throw WorldError.invalid("NBT exceeds its size limit") }
        var reader = NBTReader(data, littleEndian: littleEndian)
        guard let ranges = try reader.readListRanges(at: path, check: check) else { return nil }
        try check()
        return Self(elementType: ranges.type, source: Data(data), payload: ranges.payload, records: ranges.records, littleEndian: littleEndian)
    }

    package func record(_ index: Int) throws -> Data {
        guard records.indices.contains(index) else { throw WorldError.invalid("NBT record index is outside the list") }
        return source.subdata(in: records[index])
    }

    package func replacing(with records: [Data], elementType: UInt8? = nil, check: @Sendable () throws -> Void = {}) throws -> Data {
        try check()
        let type = elementType ?? self.elementType
        guard type <= 12, type != 0 || records.isEmpty, records.count <= 8_388_608 else { throw WorldError.invalid("Invalid NBT record list") }
        var list = Data([type])
        var count = littleEndian ? Int32(records.count).littleEndian : Int32(records.count).bigEndian
        withUnsafeBytes(of: &count) { list.append(contentsOf: $0) }
        let remaining = (64 << 20) - (source.count - payload.count)
        for record in records {
            try check()
            guard record.count <= remaining - list.count else { throw WorldError.invalid("NBT exceeds its size limit") }
            list.append(record)
        }
        guard list.count <= remaining else { throw WorldError.invalid("NBT exceeds its size limit") }
        var result = source
        result.replaceSubrange(payload, with: list)
        var reader = NBTReader(result, littleEndian: littleEndian)
        _ = try reader.read()
        try check()
        return result
    }
}
