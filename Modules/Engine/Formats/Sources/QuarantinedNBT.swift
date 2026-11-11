import Foundation
import WorldModel

package enum QuarantinedNBT {
    package static func read(_ record: QuarantinedRecord) throws -> NBT {
        var reader = NBTReader(record.index == nil ? record.payload : Data([10, 0, 0]) + record.payload)
        return try reader.read()
    }
}
