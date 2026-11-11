import Foundation

extension NBT {
    package func replacingInteger(_ value: Int) throws -> NBT {
        switch self {
        case .byte: if let convertedValue = Int8(exactly: value) { return .byte(convertedValue) }
        case .short: if let convertedValue = Int16(exactly: value) { return .short(convertedValue) }
        case .int: if let convertedValue = Int32(exactly: value) { return .int(convertedValue) }
        case .long: return .long(Int64(value))
        default: break
        }
        throw WorldError.invalid("NBT integer does not fit its original type")
    }
}
