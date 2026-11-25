import Foundation

extension NBT {
    package var javaNumberInt: Int32? {
        let number: Double
        switch self {
        case .float(let value): number = Double(value)
        case .double(let value): number = value
        default: return javaInt
        }
        if number.isNaN { return 0 }
        if number >= Double(Int32.max) { return .max }
        if number <= Double(Int32.min) { return .min }
        return Int32(number)
    }

    package var javaInt: Int32? {
        switch self {
        case .byte(let value): Int32(value)
        case .short(let value): Int32(value)
        case .int(let value): value
        case .long(let value): Int32(truncatingIfNeeded: value)
        case .float(let value): Self.javaFloor(Double(value))
        case .double(let value): Self.javaFloor(value)
        default: nil
        }
    }

    package var javaShort: Int16? { javaInt.map { Int16(truncatingIfNeeded: $0) } }
    package var javaByte: Int8? { javaInt.map { Int8(truncatingIfNeeded: $0) } }

    private static func javaFloor(_ value: Double) -> Int32 {
        if value.isNaN { return 0 }
        if value < Double(Int32.min) || value >= Double(Int32.max) { return .max }
        return Int32(value.rounded(.down))
    }
}
