import Formats
import Foundation
import WorldModel

enum PlantSupports {
    struct Update {
        let states: [BlockPosition: BlockState]
        let candidates: Int
        let dependencies: Set<ColumnAddress>
        let pages: [ColumnAddress: Set<Int>]
    }

    static func updates(
        in columns: [ColumnAddress: ChunkColumn], before: [ColumnAddress: ChunkColumn], changed: [ColumnAddress: [Int: Data]],
        bounds: BlockSelection?, limit: Int, placement: BlockPattern? = nil, check: @Sendable () throws -> Void
    ) throws -> Update {
        var pending: [BlockPosition] = []
        var queued = Set<BlockPosition>()
        var seen = Set<BlockPosition>()
        var chorusStems = Set<BlockPosition>()
        var dripstones = Set<BlockPosition>()
        var updates: [BlockPosition: BlockState] = [:]
        var dependencies = Set<ColumnAddress>()
        var schemas: [Int: JavaBlockRegistry.Schema] = [:]
        let pages = changed.mapValues { Set($0.keys) }
        func state(_ point: BlockPosition) -> BlockState? {
            if bounds?.contains(point) == false { return .air }
            if let replacement = updates[point] { return replacement }
            guard let column = columns[point.column], column.isFullyGenerated else { return nil }
            let value = column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air
            return value.isOmitted ? nil : value
        }
        func directlyChanged(_ point: BlockPosition) -> Bool {
            changed[point.column]?[point.section].map { $0[point.index >> 3] & (1 << (point.index & 7)) != 0 } == true
        }
        func changedUpperHalf(of plant: BlockState, at point: BlockPosition) -> BlockPosition? {
            let above = point + BlockDirection.up.vector
            guard plant.properties["half"] != "upper", directlyChanged(above),
                let column = before[above.column], column.isFullyGenerated,
                let upper = column.sections[above.section]?.state(above.x & 15, above.y & 15, above.z & 15),
                upper.name == plant.name, case .upperHalf? = PlantSupportRule(upper),
                plant.name != "minecraft:pitcher_crop" || SurfacePlacement.pitcherHasUpperHalf(plant)
            else { return nil }
            return above
        }
        func registry(_ version: Int) throws -> JavaBlockRegistry.Schema {
            if let known = schemas[version] { return known }
            let schema = try JavaBlockRegistry.schema(dataVersion: version)
            schemas[version] = schema
            return schema
        }
        func read(_ point: BlockPosition, version: Int) throws -> BlockState {
            guard let value = state(point) else { throw WorldError.invalid("The plant's support is unknown. Review it before changing it") }
            let schema = try registry(columns[point.column]?.dataVersion ?? version)
            guard let definition = schema.definitions?[value.name], schema.restriction(value) == nil else {
                throw WorldError.invalid("Plant support updates need known block properties. Review the plant and support in Issues")
            }
            if bounds?.contains(point) != false {
                dependencies.insert(point.column)
                let records = columns[point.column]?.quarantined ?? []
                guard
                    !records.contains(where: {
                        $0.folder == "region" && $0.path.last != "Entities" && ($0.blockPosition == nil || $0.blockPosition == point)
                    })
                else { throw WorldError.invalid("The plant's support is quarantined. Review it in Issues before changing it") }
            }
            return BlockState(name: value.name, properties: definition.defaults.merging(value.properties, uniquingKeysWith: { _, explicit in explicit }))
        }
        func countCandidate(_ point: BlockPosition) throws {
            seen.insert(point)
            guard seen.count <= limit else {
                throw WorldError.invalid("Plant support updates cover up to \(limit.formatted()) plants. Use a smaller stroke")
            }
        }
        func enqueue(_ point: BlockPosition, supportedBy support: BlockPosition? = nil) throws {
            guard bounds?.contains(point) != false, let value = state(point), let rule = PlantSupportRule(value) else { return }
            if let support, !rule.dependencies(of: value, at: point, stateAt: state).contains(support),
                changedUpperHalf(of: value, at: point) != support
            {
                return
            }
            guard queued.insert(point).inserted else { return }
            try countCandidate(point)
            pending.append(point)
        }
        func dependents(of point: BlockPosition) throws {
            for direction in BlockDirection.faces { try enqueue(point + direction.vector, supportedBy: point) }
            for direction in BlockDirection.horizontal {
                try enqueue(point + BlockDirection.up.vector + direction.vector, supportedBy: point)
            }
        }
        func store(_ value: BlockState, at point: BlockPosition, in column: ChunkColumn) throws {
            guard !column.blockEntities.contains(where: { $0.position == point }) else {
                throw WorldError.invalid("The plant contains protected block data. Review it in Issues before changing its support or connections")
            }
            updates[point] = value
        }
        try HorizontalConnections.cells(changed, check: check) { point in
            try enqueue(point)
            try dependents(of: point)
        }
        var index = 0
        while index < pending.count {
            try check()
            let point = pending[index]
            index += 1
            queued.remove(point)
            guard let column = columns[point.column], let value = state(point), PlantSupportRule(value) != nil else { continue }
            let plant = try read(point, version: column.dataVersion)
            guard let rule = PlantSupportRule(plant) else { continue }
            if case .chorusStem = rule { chorusStems.insert(point) }
            if case .pointedDripstone = rule { dripstones.insert(point) }
            let placed = directlyChanged(point)
            if placed, ["minecraft:seagrass", "minecraft:tall_seagrass", "minecraft:kelp", "minecraft:kelp_plant"].contains(plant.name) {
                guard let original = before[point.column], original.isFullyGenerated else {
                    throw WorldError.invalid("Aquatic plants need known source water; no blocks were changed")
                }
                let water = original.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air
                let level = Int(water.properties["level", default: "0"])
                let schema = try registry(original.dataVersion)
                guard schema.definitions?[water.name] != nil, schema.restriction(water) == nil,
                    FluidKind.of(water) == 1, water.name != "minecraft:water" || level == 0 || level.map({ $0 >= 8 }) == true
                else {
                    throw WorldError.invalid("Aquatic plants need a full water cell; no blocks were changed")
                }
            }
            guard
                let replacement = try rule.correction(
                    for: plant, at: point, dataVersion: column.dataVersion,
                    changedUpperHalf: placed ? nil : changedUpperHalf(of: plant, at: point),
                    growthChanged: { !placed && (directlyChanged($0) || updates[$0] != nil) }, read: { try read($0, version: column.dataVersion) })
            else { continue }
            guard !placed else { throw WorldError.invalid("This plant needs its known support; no blocks were changed") }
            try store(replacement, at: point, in: column)
            try dependents(of: point)
        }
        if !chorusStems.isEmpty {
            let supportChanges = Set(updates.keys)
            for point in chorusStems {
                try check()
                guard let column = columns[point.column], state(point)?.name == ChorusSupport.stem else { continue }
                let placed = directlyChanged(point)
                let fixed = placed ? placement?.entry(at: point).fixedConnections ?? [] : []
                let sides = BlockDirection.faces.filter { side in
                    let neighbor = point + side.vector
                    return !fixed.contains(side.rawValue) && (placed || directlyChanged(neighbor) || supportChanges.contains(neighbor))
                }
                guard !sides.isEmpty else { continue }
                let plant = try read(point, version: column.dataVersion)
                let connected = try ChorusSupport.connections(
                    for: plant, at: point, sides: sides, read: { try read($0, version: column.dataVersion) })
                if connected != plant { try store(connected, at: point, in: column) }
            }
        }
        var shapePending = Array(dripstones)
        var shapeIndex = 0
        while shapeIndex < shapePending.count {
            try check()
            let point = shapePending[shapeIndex]
            shapeIndex += 1
            dripstones.remove(point)
            guard let column = columns[point.column], state(point)?.name == PointedDripstone.name else { continue }
            let placed = directlyChanged(point)
            if placed, placement?.entry(at: point).fixedConnections.contains("thickness") == true { continue }
            let plant = try read(point, version: column.dataVersion)
            let thickness = try PointedDripstone.thickness(of: plant, at: point, allowsMerge: placed) { try read($0, version: column.dataVersion) }
            guard thickness != plant.properties["thickness"] else { continue }
            var properties = plant.properties
            properties["thickness"] = thickness
            try store(BlockState(name: plant.name, properties: properties), at: point, in: column)
            for side in [BlockDirection.up, .down] {
                let neighbor = point + side.vector
                guard state(neighbor)?.name == PointedDripstone.name, dripstones.insert(neighbor).inserted else { continue }
                try countCandidate(neighbor)
                shapePending.append(neighbor)
            }
        }
        return Update(states: updates, candidates: seen.count, dependencies: dependencies, pages: dependencies.isEmpty ? [:] : pages)
    }
}
