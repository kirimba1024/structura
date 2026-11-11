import Foundation

extension NBT {
    private enum TagKind: String, CodingKey {
        case byte, short, int, long, float, double, bytes, string, list, compound, ints, longs
    }
    private enum PayloadKey: String, CodingKey { case _0, _1, type, bits }

    package init(from decoder: any Decoder) throws {
        let rootContainer = try decoder.container(keyedBy: TagKind.self)
        guard rootContainer.allKeys.count == 1, let tagKind = rootContainer.allKeys.first else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Expected one NBT tag"))
        }
        let tagContainer = try rootContainer.nestedContainer(keyedBy: PayloadKey.self, forKey: tagKind)
        switch tagKind {
        case .byte: self = .byte(try tagContainer.decode(Int8.self, forKey: ._0))
        case .short: self = .short(try tagContainer.decode(Int16.self, forKey: ._0))
        case .int: self = .int(try tagContainer.decode(Int32.self, forKey: ._0))
        case .long: self = .long(try tagContainer.decode(Int64.self, forKey: ._0))
        case .float:
            if tagContainer.contains(.bits) {
                self = .float(Float(bitPattern: try tagContainer.decode(UInt32.self, forKey: .bits)))
            } else {
                self = .float(try tagContainer.decode(Float.self, forKey: ._0))
            }
        case .double:
            if tagContainer.contains(.bits) {
                self = .double(Double(bitPattern: try tagContainer.decode(UInt64.self, forKey: .bits)))
            } else {
                self = .double(try tagContainer.decode(Double.self, forKey: ._0))
            }
        case .bytes: self = .bytes(try tagContainer.decode(Data.self, forKey: ._0))
        case .string: self = .string(try tagContainer.decode(String.self, forKey: ._0))
        case .list: self = .list(type: try tagContainer.decode(UInt8.self, forKey: .type), try tagContainer.decode([NBT].self, forKey: ._1))
        case .compound: self = .compound(try tagContainer.decode(NBTCompound.self, forKey: ._0))
        case .ints: self = .ints(try tagContainer.decode([Int32].self, forKey: ._0))
        case .longs: self = .longs(try tagContainer.decode([UInt64].self, forKey: ._0))
        }
    }

    package func encode(to encoder: any Encoder) throws {
        var rootContainer = encoder.container(keyedBy: TagKind.self)
        func encodePayload<T: Encodable>(_ payload: T, _ tagKind: TagKind, _ payloadKey: PayloadKey = ._0) throws {
            var tagContainer = rootContainer.nestedContainer(keyedBy: PayloadKey.self, forKey: tagKind)
            try tagContainer.encode(payload, forKey: payloadKey)
        }
        switch self {
        case .byte(let payload): try encodePayload(payload, .byte)
        case .short(let payload): try encodePayload(payload, .short)
        case .int(let payload): try encodePayload(payload, .int)
        case .long(let payload): try encodePayload(payload, .long)
        case .float(let payload):
            if payload.isFinite { try encodePayload(payload, .float) } else { try encodePayload(payload.bitPattern, .float, .bits) }
        case .double(let payload):
            if payload.isFinite { try encodePayload(payload, .double) } else { try encodePayload(payload.bitPattern, .double, .bits) }
        case .bytes(let payload): try encodePayload(payload, .bytes)
        case .string(let payload): try encodePayload(payload, .string)
        case .list(let type, let values):
            var tagContainer = rootContainer.nestedContainer(keyedBy: PayloadKey.self, forKey: .list)
            try tagContainer.encode(type, forKey: .type)
            try tagContainer.encode(values, forKey: ._1)
        case .compound(let payload): try encodePayload(payload, .compound)
        case .ints(let payload): try encodePayload(payload, .ints)
        case .longs(let payload): try encodePayload(payload, .longs)
        }
    }
}
