import WorldModel
import Foundation

struct StructureBlocks: Sendable {
    var positions: [Int32] = []
    var states: [Int32] = []
    var extras: [Int: [String: NBT]] = [:]
    var count: Int { states.count }

    func position(_ index: Int) -> BlockPosition {
        BlockPosition(x: Int(positions[index*3]),y: Int(positions[index*3+1]),z: Int(positions[index*3+2]))
    }

    func record(_ index: Int) -> NBT {
        var fields = extras[index] ?? [:]
        fields["pos"] = .list(type: 3,positions[index*3..<index*3+3].map { .int($0) })
        fields["state"] = .int(states[index])
        return .compound(fields)
    }
}
