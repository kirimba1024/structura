import Foundation
import WorldModel

package struct StructureBlocks: Sendable {
    package var positions: [Int32] = []
    package var states: [Int32] = []
    package var extras: [Int: NBTCompound] = [:]
    package let emptyListType: UInt8
    package var count: Int { states.count }

    package func position(_ index: Int) -> BlockPosition {
        BlockPosition(x: Int(positions[index * 3]), y: Int(positions[index * 3 + 1]), z: Int(positions[index * 3 + 2]))
    }

    package func record(_ index: Int) -> NBT {
        var fields = extras[index] ?? NBTCompound()
        fields["pos"] = .list(type: 3, positions[index * 3..<index * 3 + 3].map { .int($0) })
        fields["state"] = .int(states[index])
        return .compound(fields)
    }
    package init(positions: [Int32] = [], states: [Int32] = [], extras: [Int: NBTCompound] = [:], emptyListType: UInt8 = 10) {
        self.positions = positions
        self.states = states
        self.extras = extras
        self.emptyListType = emptyListType
    }
}
