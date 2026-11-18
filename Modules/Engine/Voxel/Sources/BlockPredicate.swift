import Foundation
import WorldModel

package indirect enum BlockPredicate: Sendable {
    case any, air, solid
    case state(BlockState)
    case name(String)
    case property(String, String)
    case height(ClosedRange<Int>)
    case hasBlockEntity
    case nbt(NBTPath, NBT?)
    case all([BlockPredicate])
    case oneOf([BlockPredicate])
    case not(BlockPredicate)

    package var hasHeightLimit: Bool {
        switch self {
        case .height: true
        case .all(let items), .oneOf(let items): items.contains { $0.hasHeightLimit }
        case .not(let item): item.hasHeightLimit
        default: false
        }
    }

    var isStateOnly: Bool {
        switch self {
        case .any, .air, .solid, .state, .name, .property: true
        case .height, .hasBlockEntity, .nbt: false
        case .all(let items), .oneOf(let items): items.allSatisfy { $0.isStateOnly }
        case .not(let item): item.isStateOnly
        }
    }

    package func matches(_ state: BlockState, at p: BlockPosition, object: BlockEntity?) -> Bool {
        switch self {
        case .any: true
        case .air: state.isAir
        case .solid: !state.isAir && !state.isOmitted
        case .state(let expected): state.name == expected.name && expected.properties.allSatisfy { state.properties[$0.key] == $0.value }
        case .name(let name): state.name == name
        case .property(let key, let value): state.properties[key] == value
        case .height(let range): range.contains(p.y)
        case .hasBlockEntity: object != nil
        case .nbt(let path, let expected): object.flatMap { path.value(in: $0.data) }.map { expected == nil || $0 == expected } ?? false
        case .all(let items): items.allSatisfy { $0.matches(state, at: p, object: object) }
        case .oneOf(let items): items.contains { $0.matches(state, at: p, object: object) }
        case .not(let item): !item.matches(state, at: p, object: object)
        }
    }
}
