import Foundation

extension DocumentSource {
    static func vacant(_ address: ColumnAddress,version: Int) -> Self {
        Self(column: ChunkColumn(address: address,dataVersion: version,sections: [:],sourceBytes: 0,fingerprint: 0),digest: Data("Structura absent column v1:\(version)".utf8))
    }
    static func vacantVersion(_ digest: Data) -> Int? {
        let prefix = "Structura absent column v1:"
        guard let text = String(data: digest,encoding: .utf8),text.hasPrefix(prefix),let version = Int(text.dropFirst(prefix.count)),(1...Int(Int32.max)).contains(version) else { return nil }
        return version
    }
    var isVacant: Bool { digest == Self.vacant(column.address,version: column.dataVersion).digest }
}

extension WorldDocument {
    func source(_ address: ColumnAddress) async throws -> DocumentSource? {
        if let source = try await read(address) { return source }
        if let column = view.created[address] { return .vacant(address,version: column.dataVersion) }
        return nil
    }

    func growStructure(to extent: BlockSelection,id: UUID) async throws -> DocumentChange {
        try begin(id)
        defer { finishOperation(id); committing = false }
        try extent.validateEdit()
        guard let before = bounds,case .structure(let source) = persistence,
              extent.contains(before.lower),extent.contains(before.upper) else { throw WorldError.invalid("Grow the complete structure without removing existing cells") }
        var created: [ColumnAddress: ChunkColumn] = [:],next = archive
        for address in extent.columns {
            try check(id)
            if try await self.source(address) == nil {
                let vacant = DocumentSource.vacant(address,version: source.clipboard.dataVersion)
                created[address] = vacant.column; next.sources[address] = vacant.digest
            }
        }
        guard extent != before else { return DocumentChange(view: view,affected: [],changedBlocks: 0,label: "No change") }
        let command = DocumentCommand(label: "Grow structure",selection: extent,changedBlocks: 1,pages: [],created: created,extent: StructureExtentChange(before: before,after: extent))
        next.commands = Array(next.commands.prefix(next.cursor))+[command]; next.cursor = next.commands.count
        return try await commit(next,command: command,forward: true,id: id)
    }

    func createColumns(_ selection: BlockSelection,id: UUID) async throws -> DocumentChange {
        try begin(id)
        defer { finishOperation(id); committing = false }
        try selection.validateEdit()
        guard bounds == nil,case .world(let world) = persistence else { throw WorldError.invalid("Create columns is available in Java worlds") }
        let info = try await files.run { try AnvilReader(world: world).growthVersion() }
        guard selection.lower.y >= info.height.minimum,selection.upper.y < info.height.maximum else { throw WorldError.invalid("Selection is outside this dimension’s height range") }
        var created: [ColumnAddress: ChunkColumn] = [:],next = archive
        for address in selection.columns {
            try check(id)
            if try await source(address) == nil {
                let source = DocumentSource.vacant(address,version: info.version)
                created[address] = source.column; next.sources[address] = source.digest
            }
        }
        guard !created.isEmpty else { return DocumentChange(view: view,affected: [],changedBlocks: 0,label: "All selected columns already exist") }
        let command = DocumentCommand(label: "Create empty columns",selection: selection,changedBlocks: created.count,pages: [],created: created)
        next.commands = Array(next.commands.prefix(next.cursor))+[command]; next.cursor = next.commands.count
        return try await commit(next,command: command,forward: true,id: id)
    }
}

extension AnvilReader {
    func growthVersion() throws -> (version: Int,dimension: String,height: WorldHeight) {
        let directory = try WorldDirectory(world)
        var reader = NBTReader(try Inflater.decode(Data(contentsOf: directory.root.appendingPathComponent("level.dat"))))
        let root = try reader.read()
        guard let version = root["Data"]?["DataVersion"]?.integer,(2860...3955).contains(version) else { throw WorldError.invalid("New empty columns support Java 1.18–1.21.1 dimensions") }
        return (version,directory.dimension.id,try WorldHeight.read(directory,level: root))
    }
}

extension AnvilWriter {
    static func emptyRoot(_ column: ChunkColumn,dimension: String,height: WorldHeight? = nil) -> NBT {
        let bottom = height.map { $0.minimum/16 } ?? (dimension == "minecraft:overworld" ? -4 : 0)
        let top = height.map { $0.maximum/16 } ?? (dimension == "minecraft:overworld" ? 20 : 16)
        let biome = dimension == "minecraft:the_nether" ? "minecraft:nether_wastes" : dimension == "minecraft:the_end" ? "minecraft:the_end" : "minecraft:plains"
        let sections: [NBT] = (bottom..<top).map { y in
            .compound(["Y":.byte(Int8(y)),"block_states":.compound(["palette":.list(type: 10,[BlockFill.air.nbt])]),
                "biomes":.compound(["palette":.list(type: 8,[.string(biome)])])])
        }
        return .compound(["DataVersion":.int(Int32(column.dataVersion)),"xPos":.int(Int32(column.address.x)),"zPos":.int(Int32(column.address.z)),
            "yPos":.int(Int32(bottom)),"Status":.string("minecraft:full"),"LastUpdate":.long(0),"InhabitedTime":.long(0),"isLightOn":.byte(0),
            "sections":.list(type: 10,sections),"block_entities":.list(type: 10,[]),"block_ticks":.list(type: 10,[]),"fluid_ticks":.list(type: 10,[]),
            "structures":.compound(["starts":.compound([:]),"References":.compound([:])]),"Heightmaps":.compound([:])])
    }
}
