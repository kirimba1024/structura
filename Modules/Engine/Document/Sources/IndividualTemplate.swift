import Formats
import Foundation
import Voxel
import WorldModel

package enum IndividualKind: String, CaseIterable, Sendable {
    case block = "Blocks"
    case entity = "Entities"
    case item = "Items"
    case player = "Players"
    package var resourceKind: String {
        switch self {
        case .block: "block"
        case .entity: "entity"
        case .item: "item"
        case .player: "player"
        }
    }
}

package struct IndividualTemplate: Sendable {
    package let kind: IndividualKind
    package var state: BlockState
    package var text: String
    package let dataVersion: Int
    package var baseline: NBT? = nil

    package static func create(
        kind: IndividualKind, identifier: String, dataVersion: Int, catalog: Result<BlockCatalog, Error>? = nil
    ) throws -> Self {
        guard kind != .player else { throw WorldError.invalid("Choose a saved player profile") }
        if kind == .block {
            let catalog = try (catalog ?? BlockCatalog.shared).get()
            let parsed = try BlockState(identifier: identifier)
            let state = try catalog.blocks[parsed.name] == nil ? parsed : catalog.state(identifier)
            let id = BlockEntityType.id(for: state)
            let root =
                InventoryEditing.containsInventory(.compound(["id": .string(id)]))
                ? NBT.compound(["id": .string(id), "Items": .list(type: 10, [])]) : .compound(["id": .string(id)])
            let text = root["Items"] == nil ? "" : try SNBT.encode(root)
            return Self(kind: kind, state: state, text: text, dataVersion: dataVersion, baseline: root)
        }
        let entity = try EntityCreation(kind: kind == .item ? .item : .entity, identifier: identifier).build(at: .zero, dataVersion: dataVersion)
        return Self(kind: kind, state: .air, text: try SNBT.encode(entity), dataVersion: dataVersion, baseline: entity)
    }

    package static func copy(_ value: BlockClipboard, kind: IndividualKind) throws -> Self {
        if kind == .block {
            guard value.size == SIMD3(1, 1, 1), let state = value.state(.zero) else { throw WorldError.invalid("Choose one block") }
            return Self(
                kind: kind, state: state, text: try value.objects.first.map { try SNBT.encode($0.data) } ?? "", dataVersion: value.dataVersion,
                baseline: value.objects.first?.data)
        }
        guard kind != .player, value.entities?.count == 1, let root = value.entities?.first else {
            throw WorldError.invalid("Choose one entity or dropped item")
        }
        return Self(kind: kind, state: .air, text: try SNBT.encode(root), dataVersion: value.dataVersion, baseline: root)
    }

    package func clipboard(catalog: Result<BlockCatalog, Error>? = nil) throws -> BlockClipboard {
        if kind == .block { try validateBlockState(catalog: catalog) }
        let root: NBT?
        if kind == .block, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            root = nil
        } else {
            root = try SNBT.decode(text)
        }
        return try clipboard(root: root, catalog: catalog)
    }

    package func clipboard(root decoded: NBT?, catalog: Result<BlockCatalog, Error>? = nil) throws -> BlockClipboard {
        let value: BlockClipboard
        if kind == .block {
            try validateBlockState(catalog: catalog)
            var objects: [BlockEntity] = []
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let decoded else { throw WorldError.invalid("Block data is unavailable") }
                let root = try baseline.map { try decoded.preservingEmptyListTypes(from: $0) } ?? decoded
                guard case .compound = root else { throw WorldError.invalid("Block data must be a compound") }
                objects = [BlockEntity(position: .zero, data: BlockEntityType.completing(root, for: state)).moved(to: .zero)]
            }
            value = BlockClipboard(dataVersion: dataVersion, size: SIMD3(1, 1, 1), palette: [state], indices: [0], objects: objects)
        } else {
            guard let decoded else { throw WorldError.invalid("Individual data is unavailable") }
            let entityRoot = kind == .entity || kind == .player
            let root = try baseline.map { try decoded.preservingEmptyListTypes(from: $0, entityRoot: entityRoot) } ?? decoded
            if kind == .item {
                let stack = root["Item"] ?? root["item"]
                let maximum = ItemStackSchema(dataVersion: dataVersion).maximumCount
                guard root["id"]?.text == "minecraft:item", let id = stack?["id"]?.text,
                    let count = ItemStackSchema.countTag(in: stack)?.integer, (1...maximum).contains(count)
                else { throw WorldError.invalid("Dropped item data needs an item ID and count 1…\(maximum)") }
                guard try BlockState(identifier: id).properties.isEmpty else { throw WorldError.invalid("Use an item ID without block properties") }
            }
            let position = try EntityTree.position(root)
            let origin = EntityAttachment.kind(for: root["id"]?.text ?? "") == nil ? position : position.rounded(.down)
            let entities = try EntityTree.translated([root], by: -origin, dataVersion: dataVersion, scope: .entity)
            value = BlockClipboard(
                dataVersion: dataVersion, size: SIMD3(1, 1, 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [], entities: entities,
                entityScope: .entity)
        }
        try value.validate()
        return value
    }

    private func validateBlockState(catalog: Result<BlockCatalog, Error>?) throws {
        guard !state.isOmitted else { throw WorldError.invalid("Choose a block state") }
        if let definition = try (catalog ?? BlockCatalog.shared).get().blocks[state.name] {
            guard state.properties.allSatisfy({ definition.properties[$0.key]?.contains($0.value) == true }) else {
                throw WorldError.invalid("Invalid block state property")
            }
        }
    }

    package func settingCount(_ count: Int) throws -> Self {
        let decoded = try SNBT.decode(text)
        return try settingCount(count, root: decoded).value
    }

    package func settingCount(
        _ count: Int, root decoded: NBT, encode: (NBT) throws -> String = { try SNBT.encode($0) }
    ) throws -> (value: Self, root: NBT) {
        let maximum = ItemStackSchema(dataVersion: dataVersion).maximumCount
        guard kind == .item, (1...maximum).contains(count),
            case .compound(var root) = try baseline.map({ try decoded.preservingEmptyListTypes(from: $0) }) ?? decoded
        else { throw WorldError.invalid("Item count must be 1…\(maximum)") }
        let key = root["Item"] != nil ? "Item" : "item"
        guard case .compound(var stack)? = root[key] else { throw WorldError.invalid("Item stack is missing") }
        let previous = ItemStackSchema.countTag(in: .compound(stack))
        try ItemStackSchema(dataVersion: dataVersion).updateCount(count, in: &stack)
        root[key] = .compound(stack)
        let updated = NBT.compound(root)
        guard previous != ItemStackSchema.countTag(in: .compound(stack)) else { return (self, updated) }
        var copy = self
        copy.text = try encode(updated)
        return (copy, updated)
    }
    package init(kind: IndividualKind, state: BlockState, text: String, dataVersion: Int, baseline: NBT? = nil) {
        self.kind = kind
        self.state = state
        self.text = text
        self.dataVersion = dataVersion
        self.baseline = baseline
    }
}
