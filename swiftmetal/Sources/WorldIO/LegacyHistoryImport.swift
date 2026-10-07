import Foundation

enum LegacyHistoryImport {
    struct Cell {
        let point: BlockPosition
        let before: BlockState
        let after: BlockState
        let oldObject: BlockEntity?
        let newObject: BlockEntity?
    }
    struct Step {
        let label: String
        let cells: [Cell]
        let entities: [(String,NBT?,NBT?)]
        let extent: StructureExtentChange?
    }

    static func archive(_ reader: LegacyProjectReader,current: NBT,base: NBT,entities: [String: Any]) throws -> DocumentArchive? {
        guard let history = reader.metadata["history"] as? [String: Any],let count = history["count"] as? Int,count > 0 else { return nil }
        guard count <= 4096,let cursor = history["cursor"] as? Int,(0...count).contains(cursor) else { throw WorldError.invalid("Legacy Undo history exceeds the native history limit") }
        var index: [[String: Any]] = []
        let pages = try reader.records("history/index").sorted { ($0.0.first as? Int ?? 0) < ($1.0.first as? Int ?? 0) }
        for (_,bytes) in pages {
            guard let entries = try JSONSerialization.jsonObject(with: bytes) as? [[String: Any]] else { throw WorldError.invalid("Invalid history index") }
            index += entries
        }
        guard index.count == count else { throw WorldError.invalid("Incomplete history index") }
        var metadata: [String: [String: Any]] = [:]
        for (address,bytes) in try reader.records("history") {
            guard address.count == 1,let key = address.first as? String,metadata[key] == nil else { throw WorldError.invalid("Invalid or duplicate history key") }
            metadata[key] = try LegacyProjectReader.json(bytes)
        }
        let value = try StructureFormat.read(current),original = try StructureFormat.read(base)
        let currentBounds = value.selection(at: BlockPosition.zero)
        var offsets = [SIMD3<Int>](repeating: .zero,count: count+1)
        func resize(_ i: Int) throws -> (SIMD3<Int>,SIMD3<Int>,SIMD3<Int>)? {
            guard let key = index[i]["key"] as? String,let record = metadata[key] else { throw WorldError.invalid("History entry is missing") }
            guard let change = record["resize"] as? [String: Any] else { return nil }
            func vector(_ key: String) throws -> SIMD3<Int> {
                guard let v = change[key] as? [Int],v.count == 3,v.allSatisfy({ (-30_000_000...30_000_000).contains($0) }) else { throw WorldError.invalid("Invalid history extent") }
                return SIMD3(v[0],v[1],v[2])
            }
            return try (vector("before"),vector("after"),vector("offset"))
        }
        if cursor > 0 { for i in (0..<cursor).reversed() { offsets[i] = try offsets[i+1] &+ (resize(i)?.2 ?? .zero) } }
        for i in cursor..<count { offsets[i+1] = try offsets[i] &- (resize(i)?.2 ?? .zero) }
        let baseObjects = Dictionary(uniqueKeysWithValues: original.objects.map { ($0.position,$0) })
        func point(_ v: SIMD3<Int>) -> BlockPosition { BlockPosition(x: v.x,y: v.y,z: v.z) }
        func entity(_ value: Any,offset: SIMD3<Int>) throws -> NBT? {
            if value is NSNull { return nil }
            guard let record = value as? [String: Any],let text = record["record"] as? String else { throw WorldError.invalid("Invalid history entity") }
            let wrapper = try SNBT.decode(text)
            guard case .compound(var fields)? = wrapper["nbt"],let pos = wrapper["pos"] else { throw WorldError.invalid("Invalid history entity placement") }
            fields["Pos"] = pos
            return try EntityTree.translated([.compound(fields)],by: SIMD3(Double(offset.x),Double(offset.y),Double(offset.z))).first
        }
        var steps: [Step] = [],totalCells = 0
        for i in 0..<count {
            try Task.checkCancellation()
            let key = index[i]["key"] as! String,record = metadata[key]!,offset = offsets[i]
            var cells: [Cell] = []
            for (address,bytes) in try reader.records("history/"+key) {
                guard let address = address as? [Int],address.count == 3 else { throw WorldError.invalid("This history includes world dimensions; recover each world view separately") }
                let page = try LegacyProjectReader.json(bytes)
                guard let palette = page["palette"] as? [[Any]],palette.allSatisfy({ $0.count == 2 }),let text = page["indices"] as? String,let data = Data(base64Encoded: text) else { throw WorldError.invalid("Invalid history page") }
                for (slot,id) in try LegacySection.decode(data).enumerated() where id >= 0 {
                    guard palette.indices.contains(id) else { throw WorldError.invalid("Invalid history palette") }
                    let p = try LegacySection.point(slot,address: address)
                    let destination = try LegacySection.translated(p,by: [offset.x,offset.y,offset.z])
                    let position = point(SIMD3(destination[0],destination[1],destination[2]))
                    func cell(_ raw: Any) throws -> (BlockState,BlockEntity?) {
                        if raw is NSNull { return (.omitted,nil) }
                        guard let cell = raw as? [String: Any],let state = cell["state"] as? String else { throw WorldError.invalid("Invalid history cell") }
                        var object: BlockEntity?
                        if cell["keep_nbt"] as? Bool == true {
                            if let data = cell["data"] as? [String: Any],let text = data["nbt"] as? String { object = BlockEntity(position: position,data: try SNBT.decode(text)).moved(to: position) }
                            else if let origin = cell["origin"] as? [Int],origin.count == 3 {
                                let translated = try LegacySection.translated(origin,by: destination)
                                let source = point(SIMD3(translated[0],translated[1],translated[2]))
                                guard let found = baseObjects[source] else { throw WorldError.invalid("History block entity source is missing") }
                                object = found.moved(to: position)
                            }
                        }
                        return (try BlockState(identifier: state),object)
                    }
                    let before = try cell(palette[id][0]),after = try cell(palette[id][1])
                    cells.append(Cell(point: position,before: before.0,after: after.0,oldObject: before.1,newObject: after.1))
                }
            }
            guard let entityRows = record["entities"] as? [[Any]],entityRows.allSatisfy({ $0.count == 3 && $0[0] is String }) else { throw WorldError.invalid("Invalid history entities") }
            let entityChanges = try entityRows.map { (row: [Any]) in (row[0] as! String,try entity(row[1],offset: offset),try entity(row[2],offset: offset)) }
            let extent = try resize(i).map { before,after,_ in
                guard before.min() > 0,after.min() > 0 else { throw WorldError.invalid("Invalid history extent") }
                let change = StructureExtentChange(before: BlockSelection(point(offset),point(offset &+ before &- SIMD3(repeating: 1))),after: BlockSelection(point(offsets[i+1]),point(offsets[i+1] &+ after &- SIMD3(repeating: 1))))
                try change.before.validateDocument()
                try change.after.validateDocument()
                return change
            }
            totalCells += cells.count
            guard totalCells <= 4_194_304,cells.count+entityChanges.count+(extent == nil ? 0 : 1) == index[i]["cells"] as? Int else { throw WorldError.invalid("History size or entry count is invalid") }
            steps.append(Step(label: record["label"] as? String ?? "Recovered edit",cells: cells,entities: entityChanges,extent: extent))
        }
        var columns = try ClipboardColumns.build(value),entityRecords: [String: NBT] = [:]
        for (key,raw) in entities { entityRecords[key] = try entity(raw,offset: .zero) }
        let version = value.dataVersion
        func apply(_ step: Step,forward: Bool) throws {
            let grouped = Dictionary(grouping: step.cells,by: { PageAddress(column: $0.point.column,y: $0.point.section) })
            for (address,cells) in grouped {
                var column = columns[address.column] ?? DocumentSource.vacant(address.column,version: version).column
                let old = column.sections[address.y] ?? SectionPage(y: address.y,palette: [.omitted],indices: [UInt16](repeating: 0,count: 4096))
                var states = old.indices.map { old.palette[Int($0)] },objects = Dictionary(uniqueKeysWithValues: column.blockEntities.map { ($0.position,$0) })
                for cell in cells {
                    let p = cell.point,i = (p.x & 15)+(p.z & 15)*16+(p.y & 15)*256
                    states[i] = forward ? cell.after : cell.before; objects[p] = forward ? cell.newObject : cell.oldObject
                }
                var palette: [BlockState] = [],lookup: [BlockState: UInt16] = [:]
                let indices = states.map { state -> UInt16 in
                    if let id = lookup[state] { return id }
                    let id = UInt16(palette.count); palette.append(state); lookup[state] = id; return id
                }
                var sections = column.sections
                sections[address.y] = SectionPage(y: address.y,palette: palette,indices: indices)
                column.blockEntities = objects.values.sorted { [$0.position.x,$0.position.y,$0.position.z].lexicographicallyPrecedes([$1.position.x,$1.position.y,$1.position.z]) }
                columns[address.column] = ChunkColumn(address: column.address,dataVersion: column.dataVersion,sections: sections,sourceBytes: column.sourceBytes,fingerprint: column.fingerprint,entities: column.entities,blockEntities: column.blockEntities,biomes: column.biomes)
            }
            for (key,before,after) in step.entities { entityRecords[key] = forward ? after : before }
            let roots = entityRecords.keys.sorted().compactMap { entityRecords[$0] }
            let worldEntities = try WorldEntity.read(.list(type: 10,roots))
            for address in Set(columns.keys).union(worldEntities.map { BlockPosition(x: Int(floor($0.position.x)),y: Int(floor($0.position.y)),z: Int(floor($0.position.z))).column }) {
                var column = columns[address] ?? DocumentSource.vacant(address,version: version).column
                column.entities = worldEntities.filter { Int(floor($0.position.x/16)) == address.x && Int(floor($0.position.z/16)) == address.z }
                columns[address] = column
            }
        }
        if cursor > 0 { for step in steps.prefix(cursor).reversed() { try apply(step,forward: false) } }
        let initial = columns,initialBounds = steps.compactMap(\.extent).first?.before ?? currentBounds
        var archive = DocumentArchive(world: "",cursor: cursor,baselines: initial,initialBounds: initialBounds,savedCursor: cursor),view = DocumentView()
        view.initialExtent = initialBounds
        try view.setBaselines(initial)
        if cursor == 0 { archive.savedDigest = view.stateDigest }
        for (number,step) in steps.enumerated() {
            let before = columns
            try apply(step,forward: true)
            var changes: [PageChange] = [],entityChanges: [EntityChange] = []
            for address in Set(step.cells.map { PageAddress(column: $0.point.column,y: $0.point.section) }) {
                let column = columns[address.column]!
                let patch = PagePatch(page: column.sections[address.y]!,removedObjects: initial[address.column]?.blockEntities.filter { $0.position.section == address.y }.map(\.position) ?? [],addedObjects: column.blockEntities.filter { $0.position.section == address.y })
                changes.append(PageChange(address: address,before: view.pages[address.column]?[address.y],after: patch))
            }
            for address in Set(columns.keys).union(before.keys) where columns[address]?.entities != before[address]?.entities {
                entityChanges.append(EntityChange(column: address,before: view.entities[address],after: columns[address]?.entities ?? []))
            }
            let command = DocumentCommand(label: step.label,selection: step.extent?.after ?? currentBounds,changedBlocks: max(1,step.cells.count+step.entities.count),pages: changes,entities: entityChanges,extent: step.extent)
            try view.apply(command,forward: true); archive.commands.append(command)
            if number+1 == cursor { archive.savedDigest = view.stateDigest }
        }
        archive.sources = Dictionary(uniqueKeysWithValues: columns.keys.map { ($0,Data()) })
        return archive
    }
}
