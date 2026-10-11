import Foundation

extension NBT {
    package func replacingInteger(_ value: Int) throws -> NBT {
        switch self {
        case .byte: if let n = Int8(exactly: value) { return .byte(n) }
        case .short: if let n = Int16(exactly: value) { return .short(n) }
        case .int: if let n = Int32(exactly: value) { return .int(n) }
        case .long: return .long(Int64(value))
        default: break
        }
        throw WorldError.invalid("NBT integer does not fit its original type")
    }
}
