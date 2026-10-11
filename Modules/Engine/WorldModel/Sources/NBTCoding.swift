import Foundation

extension NBT {
    private enum Kind: String,CodingKey {
        case byte,short,int,long,float,double,bytes,string,list,compound,ints,longs
    }
    private enum Field: String,CodingKey { case _0,_1,type,bits }

    package init(from decoder: any Decoder) throws {
        let root = try decoder.container(keyedBy: Kind.self)
        guard root.allKeys.count == 1,let kind = root.allKeys.first else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,debugDescription: "Expected one NBT tag"))
        }
        let value = try root.nestedContainer(keyedBy: Field.self,forKey: kind)
        switch kind {
        case .byte: self = .byte(try value.decode(Int8.self,forKey: ._0))
        case .short: self = .short(try value.decode(Int16.self,forKey: ._0))
        case .int: self = .int(try value.decode(Int32.self,forKey: ._0))
        case .long: self = .long(try value.decode(Int64.self,forKey: ._0))
        case .float:
            if value.contains(.bits) { self = .float(Float(bitPattern: try value.decode(UInt32.self,forKey: .bits))) }
            else { self = .float(try value.decode(Float.self,forKey: ._0)) }
        case .double:
            if value.contains(.bits) { self = .double(Double(bitPattern: try value.decode(UInt64.self,forKey: .bits))) }
            else { self = .double(try value.decode(Double.self,forKey: ._0)) }
        case .bytes: self = .bytes(try value.decode(Data.self,forKey: ._0))
        case .string: self = .string(try value.decode(String.self,forKey: ._0))
        case .list: self = .list(type: try value.decode(UInt8.self,forKey: .type),try value.decode([NBT].self,forKey: ._1))
        case .compound: self = .compound(try value.decode([String: NBT].self,forKey: ._0))
        case .ints: self = .ints(try value.decode([Int32].self,forKey: ._0))
        case .longs: self = .longs(try value.decode([UInt64].self,forKey: ._0))
        }
    }

    package func encode(to encoder: any Encoder) throws {
        var root = encoder.container(keyedBy: Kind.self)
        func scalar<T: Encodable>(_ value: T,_ kind: Kind,_ field: Field = ._0) throws {
            var tag = root.nestedContainer(keyedBy: Field.self,forKey: kind)
            try tag.encode(value,forKey: field)
        }
        switch self {
        case .byte(let value): try scalar(value,.byte)
        case .short(let value): try scalar(value,.short)
        case .int(let value): try scalar(value,.int)
        case .long(let value): try scalar(value,.long)
        case .float(let value):
            if value.isFinite { try scalar(value,.float) } else { try scalar(value.bitPattern,.float,.bits) }
        case .double(let value):
            if value.isFinite { try scalar(value,.double) } else { try scalar(value.bitPattern,.double,.bits) }
        case .bytes(let value): try scalar(value,.bytes)
        case .string(let value): try scalar(value,.string)
        case .list(let type,let values):
            var tag = root.nestedContainer(keyedBy: Field.self,forKey: .list)
            try tag.encode(type,forKey: .type)
            try tag.encode(values,forKey: ._1)
        case .compound(let value): try scalar(value,.compound)
        case .ints(let value): try scalar(value,.ints)
        case .longs(let value): try scalar(value,.longs)
        }
    }
}
