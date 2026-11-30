import Formats
import Foundation
import WorldModel

package struct SectionEdit: Sendable {
    package let page: SectionPage
    package let changedCells: Set<Int>
    package let removedObjects: [BlockPosition]
    package let addedObjects: [BlockEntity]
    package init(page: SectionPage, changedCells: Set<Int>, removedObjects: [BlockPosition], addedObjects: [BlockEntity]) {
        self.page = page
        self.changedCells = changedCells
        self.removedObjects = removedObjects
        self.addedObjects = addedObjects
    }
}

package enum BlockFill {
    package static func cellMask(_ cells: Set<BlockPosition>, in selection: BlockSelection, check: @Sendable () throws -> Void = {}) throws -> [ColumnAddress:
        [Int: Data]]
    {
        var result: [ColumnAddress: [Int: Data]] = [:]
        var visited = 0
        for point in cells {
            if visited & 4095 == 0 { try check() }
            visited += 1
            guard selection.contains(point) else { continue }
            result[point.column, default: [:]][point.section, default: Data(count: 512)][point.index >> 3] |= 1 << (point.index & 7)
        }
        return result
    }

    package static func pastedObjects(_ edit: RegionEdit, check: @Sendable () throws -> Void = {}) throws -> [ColumnAddress: [Int: [BlockPosition:
        BlockEntity]]]
    {
        guard edit.changesBlocks else { return [:] }
        var columns: [ColumnAddress: [Int: [BlockPosition: BlockEntity]]] = [:]
        for object in edit.clipboard?.objects ?? [] {
            try check()
            let moved = try object.translated(by: edit.selection.lower, dataVersion: edit.clipboard?.dataVersion)
            let point = moved.position
            columns[point.column, default: [:]][point.section, default: [:]][point] = moved
        }
        return columns
    }

    package static func changes(
        in column: ChunkColumn, edit: RegionEdit, objects: [Int: [BlockPosition: BlockEntity]]? = nil, mask: [Int: Data]? = nil,
        blockRegistry: JavaBlockRegistry.Schema? = nil, requiresVerifiedBlockData: Bool = true, check: @Sendable () throws -> Void = {}
    ) throws -> [SectionEdit] {
        try check()
        if edit.changesBlocks, let clipboard = edit.clipboard, clipboard.dataVersion != column.dataVersion, !clipboard.isEntityOnly {
            throw WorldError.invalid(
                "Clipboard DataVersion \(clipboard.dataVersion) does not match destination \(column.dataVersion); version conversion is not supported")
        }
        try edit.validateInput()
        let validatesPlantSoil =
            edit.updatesConnections && edit.clipboard == nil && edit.materialReplacement == nil
            && (SurfacePlacement.plantSoil(edit.state) != nil
                || edit.pattern.map({ SurfacePlacement.plantSoil($0.base.state) != nil }) == true
                || edit.pattern?.overrides?.values.contains(where: { SurfacePlacement.plantSoil($0.state) != nil }) == true)
        let registry: JavaBlockRegistry.Schema?
        if edit.materialReplacement != nil {
            let verified = try blockRegistry ?? JavaBlockRegistry.schema(dataVersion: column.dataVersion)
            guard verified.dataVersion == column.dataVersion, verified.definitions != nil else {
                throw WorldError.invalid("Material replacement needs verified block properties for DataVersion \(column.dataVersion)")
            }
            registry = verified
        } else if !edit.pairedPlacement.isEmpty || validatesPlantSoil {
            let verified = try blockRegistry ?? JavaBlockRegistry.schema(dataVersion: column.dataVersion)
            guard verified.dataVersion == column.dataVersion, verified.definitions != nil else {
                let operation = edit.pairedPlacement.isEmpty ? "Plant placement" : "Paired placement"
                throw WorldError.invalid("\(operation) needs verified block properties for DataVersion \(column.dataVersion)")
            }
            if !edit.pairedPlacement.isEmpty { try SurfacePlacement.validatePairs(in: column, edit: edit, registry: verified, check: check) }
            registry = verified
        } else {
            registry = blockRegistry
        }
        guard edit.changesBlocks else { return [] }
        let selection = edit.selection
        let address = column.address
        let x0 = max(0, selection.lower.x - address.x * 16)
        let x1 = min(15, selection.upper.x - address.x * 16)
        let z0 = max(0, selection.lower.z - address.z * 16)
        let z1 = min(15, selection.upper.z - address.z * 16)
        guard x0 <= x1, z0 <= z1 else { return [] }
        let pastedSections = try objects ?? pastedObjects(edit, check: check)[address] ?? [:]
        let existingSections = Dictionary(grouping: column.blockEntities, by: { $0.position.section }).mapValues {
            Dictionary(uniqueKeysWithValues: $0.map { ($0.position, $0) })
        }
        let retainsWater =
            edit.pattern?.base.retainsWater == true || edit.pattern?.overrides?.values.contains(where: \.retainsWater) == true
        let records = (column.quarantined ?? []).filter {
            $0.folder == "region" && $0.path.last != "Entities"
        }
        if edit.materialReplacement != nil, records.contains(where: { $0.blockPosition == nil }) {
            throw WorldError.invalid("A quarantined block record has an unknown position. Review it in Issues before replacing materials in this chunk")
        }
        let unknownBlockRecord = records.contains { $0.blockPosition == nil }
        let unknownWaterRecord = retainsWater && unknownBlockRecord
        let protected = Set(records.compactMap(\.blockPosition))
        var changes: [SectionEdit] = []
        let acceptsEveryState: Bool
        if case .any = edit.predicate { acceptsEveryState = edit.matching == nil } else { acceptsEveryState = false }
        let stateOnly = !acceptsEveryState && edit.predicate.isStateOnly
        let wholeSections =
            x0 == 0 && x1 == 15 && z0 == 0 && z1 == 15 && edit.shape == .box && edit.cells == nil && edit.clipboard == nil && edit.pattern == nil
            && edit.predicate.isStateOnly && mask == nil && !validatesPlantSoil
        let selected = try mask ?? edit.cells.map { try cellMask($0, in: selection, check: check)[address] ?? [:] }
        guard selected?.values.allSatisfy({ $0.count == 512 }) != false else { throw WorldError.invalid("Invalid section edit mask") }
        for sy in selection.lower.section...selection.upper.section where selected == nil || selected?[sy] != nil {
            try check()
            let base = column.sections[sy] ?? SectionPage(y: sy, palette: [BlockState.air], indices: [UInt16](repeating: 0, count: 4096))
            let pasted = pastedSections[sy] ?? [:]
            let existing = existingSections[sy] ?? [:]
            let y0 = max(0, selection.lower.y - sy * 16)
            let y1 = min(15, selection.upper.y - sy * 16)
            if wholeSections && y0 == 0 && y1 == 15 {
                if let change = try replacingPalette(
                    in: base, address: address, edit: edit, objects: existing, registry: registry, editVersion: column.dataVersion,
                    requiresVerifiedBlockData: requiresVerifiedBlockData, protected: protected, unknownBlockRecord: unknownBlockRecord, check: check)
                {
                    changes.append(change)
                }
                continue
            }
            var palette = base.palette
            var indices = Array(base.indices)
            var changed = Set<Int>()
            var matches: [Bool?] = stateOnly ? Array(repeating: nil, count: base.palette.count) : []
            var lookup = Dictionary(palette.enumerated().map { ($0.element, UInt16($0.offset)) }, uniquingKeysWith: { first, _ in first })
            var validated = registry == nil ? [] : Array(repeating: false, count: palette.count)
            var preserved = Set<SIMD2<UInt16>>()
            var materialStates: [UInt16: BlockState] = [:]
            for y in y0...y1 {
                for z in z0...z1 {
                    for x in x0...x1 {
                        let i = x + z * 16 + y * 256
                        let id = Int(indices[i])
                        let old = palette[id]
                        let p = BlockPosition(x: address.x * 16 + x, y: sy * 16 + y, z: address.z * 16 + z)
                        guard edit.affectedShape.contains(p, in: selection, thickness: edit.thickness) else { continue }
                        if let bits = selected?[sy], bits[i >> 3] & (1 << (i & 7)) == 0 { continue }
                        if !acceptsEveryState {
                            let accepted: Bool
                            if stateOnly, let cached = matches[id] {
                                accepted = cached
                            } else {
                                accepted = (edit.matching == nil || edit.matching == old) && edit.predicate.matches(old, at: p, object: existing[p])
                                if stateOnly { matches[id] = accepted }
                            }
                            guard accepted else { continue }
                        }
                        let local = BlockPosition(x: p.x - selection.lower.x, y: p.y - selection.lower.y, z: p.z - selection.lower.z)
                        let clearsInside = edit.clearInside && !SelectionShape.shell.contains(p, in: selection, thickness: edit.thickness)
                        let state: BlockState
                        if let clipboard = edit.clipboard {
                            guard let copied = clipboard.state(local), copied.name != "minecraft:structure_void", edit.includeAir || !copied.isAir else {
                                continue
                            }
                            state = copied
                        } else if edit.materialReplacement != nil {
                            if let cached = materialStates[UInt16(id)] {
                                state = cached
                            } else {
                                state = try replacement(of: old, edit: edit, registry: registry)
                                materialStates[UInt16(id)] = state
                            }
                        } else {
                            let choice =
                                clearsInside
                                ? BlockPattern.Entry(state: .air) : edit.pattern?.entry(at: p) ?? .init(state: edit.state)
                            state = try SurfacePlacement.waterState(choice, replacing: old, dataVersion: column.dataVersion)
                            if state != choice.state, unknownWaterRecord || protected.contains(p) {
                                throw WorldError.invalid("A quarantined block record may contain this water. Review it in Issues before changing the cell")
                            }
                        }
                        guard old != state || ((edit.clipboard != nil || !edit.pairedPlacement.isEmpty) && existing[p] != pasted[p]) else { continue }
                        if clearsInside, unknownBlockRecord || protected.contains(p) {
                            throw WorldError.invalid("A quarantined block record may occupy the inside. Review it in Issues before clearing it")
                        }
                        if validatesPlantSoil, let requiredSoil = SurfacePlacement.plantSoil(state) {
                            let below = p + BlockDirection.down.vector
                            guard !unknownBlockRecord, !protected.contains(below) else {
                                throw WorldError.invalid("The plant's soil is quarantined. Review it in Issues before painting")
                            }
                            let soil: BlockState
                            if below.section == sy {
                                soil = palette[Int(indices[below.index])]
                            } else {
                                let page = changes.last(where: { $0.page.y == below.section })?.page ?? column.sections[below.section]
                                soil = page?.state(below.x & 15, below.y & 15, below.z & 15) ?? .air
                            }
                            guard requiredSoil.accepts(soil.name), registry?.restriction(soil) == nil else {
                                throw WorldError.invalid("This plant needs known \(requiredSoil.name); no blocks were changed")
                            }
                        }
                        let target: UInt16
                        if let existing = lookup[state] {
                            target = existing
                        } else {
                            target = UInt16(palette.count)
                            lookup[state] = target
                            palette.append(state)
                            if registry != nil { validated.append(false) }
                        }
                        if let registry, !validated[Int(target)] {
                            let transition = SIMD2(UInt16(id), target)
                            if !preserved.contains(transition) {
                                if registry.restriction(state) == nil {
                                    validated[Int(target)] = true
                                } else {
                                    if let reason = registry.restriction(state, preserving: old) { throw WorldError.invalid(reason) }
                                    preserved.insert(transition)
                                }
                            }
                        }
                        indices[i] = target
                        changed.insert(i)
                    }
                }
            }
            guard !changed.isEmpty else { continue }
            var remap: [UInt16: UInt16] = [:]
            var compact: [BlockState] = []
            for i in indices.indices {
                let old = indices[i]
                if remap[old] == nil {
                    remap[old] = UInt16(compact.count)
                    compact.append(palette[Int(old)])
                }
                indices[i] = remap[old]!
            }
            changes.append(
                try sectionEdit(
                    page: SectionPage(y: sy, palette: compact, indices: indices), from: base, changed: changed,
                    address: address, objects: existing, pasted: pasted, materialVersion: edit.materialReplacement.map { _ in column.dataVersion },
                    defaultsVersion: edit.clipboard == nil ? column.dataVersion : nil, requiresVerifiedBlockData: requiresVerifiedBlockData,
                    protected: protected, unknownBlockRecord: unknownBlockRecord, check: check))
        }
        return changes
    }

    private static func replacingPalette(
        in base: SectionPage, address: ColumnAddress, edit: RegionEdit, objects: [BlockPosition: BlockEntity],
        registry: JavaBlockRegistry.Schema?, editVersion: Int, requiresVerifiedBlockData: Bool, protected: Set<BlockPosition>, unknownBlockRecord: Bool,
        check: @Sendable () throws -> Void
    ) throws -> SectionEdit? {
        var targets = [UInt16?](repeating: nil, count: base.palette.count)
        var replaces = [Bool](repeating: false, count: base.palette.count)
        var palette: [BlockState] = []
        var lookup: [BlockState: UInt16] = [:]
        var indices: [UInt16]?
        var changed = Set<Int>()
        for (i, id) in base.indices.enumerated() {
            if i & 511 == 0 { try check() }
            let source = Int(id)
            let target: UInt16
            if let cached = targets[source] {
                target = cached
            } else {
                let old = base.palette[source]
                let matches =
                    (edit.materialReplacement != nil || old != edit.state) && (edit.matching == nil || edit.matching == old)
                    && edit.predicate.matches(old, at: .zero, object: nil)
                let state = matches ? try replacement(of: old, edit: edit, registry: registry) : old
                let replace = state != old
                if replace, let reason = registry?.restriction(state, preserving: old) { throw WorldError.invalid(reason) }
                if let existing = lookup[state] {
                    target = existing
                } else {
                    target = UInt16(palette.count)
                    lookup[state] = target
                    palette.append(state)
                }
                targets[source] = target
                replaces[source] = replace
            }
            if target != id && indices == nil { indices = Array(base.indices) }
            if indices != nil { indices![i] = target }
            if replaces[source] { changed.insert(i) }
        }
        guard !changed.isEmpty else { return nil }
        let page = SectionPage(y: base.y, palette: palette, indices: indices.map(SectionIndices.init) ?? base.indices)
        return try sectionEdit(
            page: page, from: base, changed: changed, address: address, objects: objects, pasted: [:],
            materialVersion: edit.materialReplacement == nil ? nil : registry?.dataVersion, defaultsVersion: editVersion,
            requiresVerifiedBlockData: requiresVerifiedBlockData,
            protected: protected, unknownBlockRecord: unknownBlockRecord, check: check)
    }

    private static func replacement(of source: BlockState, edit: RegionEdit, registry: JavaBlockRegistry.Schema?) throws -> BlockState {
        guard let target = edit.materialReplacement else { return edit.state }
        guard let registry else { throw WorldError.invalid("Material replacement needs verified block properties") }
        return try registry.replacingMaterial(of: source, with: target)
    }

    private static func sectionEdit(
        page: SectionPage, from base: SectionPage, changed: Set<Int>, address: ColumnAddress, objects: [BlockPosition: BlockEntity],
        pasted: [BlockPosition: BlockEntity], materialVersion: Int?, defaultsVersion: Int?, requiresVerifiedBlockData: Bool, protected: Set<BlockPosition>,
        unknownBlockRecord: Bool, check: @Sendable () throws -> Void
    ) throws -> SectionEdit {
        let removed = objects.values.filter { changed.contains($0.position.index) }
        var additions: [BlockEntity]
        if let materialVersion {
            guard !protected.contains(where: { $0.section == page.y && changed.contains($0.index) }) else {
                throw WorldError.invalid("A quarantined block record is inside the replacement. Review it in Issues before replacing its material")
            }
            for object in removed {
                let index = object.position.index
                try MaterialBlockEntity.validate(
                    object, from: base.palette[Int(base.indices[index])],
                    to: page.palette[Int(page.indices[index])], dataVersion: materialVersion)
            }
            additions = removed
        } else {
            additions = pasted.values.filter { changed.contains($0.position.index) }
        }
        if let defaultsVersion, try !objects.isEmpty || changed.count <= page.palette.count || JavaBlockEntityDefaults.containsData(in: page.palette) {
            let supplied = Set(additions.map(\.position))
            var templates: [UInt16: NBT] = [:]
            var resolved = Set<UInt16>()
            for (offset, index) in changed.sorted().enumerated() {
                if offset & 511 == 0 { try check() }
                let point = BlockPosition(x: address.x * 16 + index % 16, y: page.y * 16 + index / 256, z: address.z * 16 + (index / 16) % 16)
                guard !supplied.contains(point) else { continue }
                let id = page.indices[index]
                let state = page.palette[Int(id)]
                if materialVersion == nil, let original = objects[point], base.palette[Int(base.indices[index])].name == state.name {
                    additions.append(original)
                    continue
                }
                if resolved.insert(id).inserted {
                    templates[id] = try JavaBlockEntityDefaults.data(
                        for: state, dataVersion: defaultsVersion, requiresVerifiedVersion: requiresVerifiedBlockData)
                }
                guard let data = templates[id] else { continue }
                guard !unknownBlockRecord, !protected.contains(point) else {
                    throw WorldError.invalid("A quarantined block record may occupy this position. Review it in Issues before creating block data")
                }
                guard Int32(exactly: point.x) != nil, Int32(exactly: point.y) != nil, Int32(exactly: point.z) != nil else {
                    throw WorldError.invalid("Block data coordinates are outside the supported range")
                }
                additions.append(BlockEntity(position: point, data: data).moved(to: point))
            }
        }
        return SectionEdit(page: page, changedCells: changed, removedObjects: removed.map(\.position), addedObjects: additions)
    }
}
