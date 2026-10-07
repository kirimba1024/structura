import Foundation

enum HistoryPayload {
    static func encode<Value: Encodable>(_ value: Value) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(value)
        guard data.count <= 128 << 20 else { throw WorldError.invalid("Undo history record exceeds 128 MiB") }
        return try Deflater.encode(data,gzip: true)
    }

    static func decode<Value: Decodable>(_ type: Value.Type,from data: Data) throws -> Value {
        let decoded = data.starts(with: [0x1f,0x8b]) ? try Inflater.decode(data,limit: 128 << 20) : data
        return try JSONDecoder().decode(type,from: decoded)
    }
}
