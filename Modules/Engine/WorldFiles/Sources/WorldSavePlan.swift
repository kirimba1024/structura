import Voxel
import Meshing
import MapsCore
import Minecraft
import Formats
import Document
import Concurrency
import WorldModel
import Foundation

package struct WorldSavePlan: Sendable {
    package let sources: [ColumnAddress: Data]
    package let changes: [ColumnAddress: Data]
    package let poiChanges: [ColumnAddress: Data]
    package let entityChanges: [ColumnAddress: Data]
    package let removed: Set<ColumnAddress>
    package let expected: [ColumnAddress: ChunkColumn]
    package let pages: [ColumnAddress: [Int: PagePatch]]

    package var paths: [String] {
        var result = Set<String>()
        for (folder,entries) in [("region",changes),("poi",poiChanges),("entities",entityChanges)] {
            for address in Set(entries.keys).union(removed) { result.insert("\(folder)/r.\(floorDiv(address.x,32)).\(floorDiv(address.z,32)).mca") }
        }
        return result.sorted()
    }

    package init(world: URL,view: DocumentView,sources: [ColumnAddress: Data],progress: @Sendable (LoadingStep) -> Void = { _ in }) throws {
        self.sources = sources
        removed = Set(view.originallyAbsent.keys).subtracting(view.created.keys)
        let reader = AnvilReader(world: world)
        var changes: [ColumnAddress: Data] = [:],poiChanges: [ColumnAddress: Data] = [:],entityChanges: [ColumnAddress: Data] = [:]
        var expected: [ColumnAddress: ChunkColumn] = [:],pages: [ColumnAddress: [Int: PagePatch]] = [:]
        let addresses = Set(view.pages.keys).union(view.baselines.keys).union(view.entities.keys).union(view.created.keys).union(removed).sorted()
        for (index,address) in addresses.enumerated() {
            progress(LoadingStep(title: "Preparing changed columns",completed: index,total: addresses.count))
            try Task.checkCancellation()
            let existing = try reader.documentSource(address)
            let vacant = (view.created[address]?.dataVersion ?? view.originallyAbsent[address]).map { DocumentSource.vacant(address,version: $0) }
            guard let source = existing ?? vacant,source.digest == sources[address] else { throw WorldError.invalid("The world changed at \(address.x), \(address.z); no files were saved") }
            if removed.contains(address) { continue }
            let input = try reader.source(address)
            let originalRoot: NBT
            if let input { var nbt = NBTReader(try AnvilReader.payload(input)); originalRoot = try nbt.read() }
            else { let info = try reader.growthVersion(); originalRoot = try AnvilWriter.emptyRoot(source.column,dimension: info.dimension,height: info.height) }
            let desired = view.column(source.column)
            if desired.entities != source.column.entities {
                guard JavaWriteSupport.worldVersions.contains(desired.dataVersion) else { throw WorldError.invalid("Entity saving supports Java 1.18–\(MinecraftTarget.name)") }
                var fields: [String: NBT] = [:]
                if let data = try reader.source(address,folder: "entities") {
                    var nbt = NBTReader(try AnvilReader.payload(data))
                    guard case .compound(let root) = try nbt.read() else { throw WorldError.invalid("Invalid entity region") }
                    guard case .int(let version)? = root["DataVersion"],version > 0,version <= MinecraftTarget.dataVersion else {
                        throw WorldError.invalid("Entity chunk has an unknown or newer DataVersion; its data is read-only and no files were saved")
                    }
                    fields = root
                } else { fields["DataVersion"] = .int(Int32(desired.dataVersion)) }
                fields["Position"] = .ints([Int32(address.x),Int32(address.z)])
                fields["Entities"] = .list(type: 10,try EntityTree.roots(desired.entities))
                entityChanges[address] = try NBTWriter.encode(.compound(fields))
                expected[address] = desired
            }
            var patches: [Int: PagePatch] = [:]
            for y in Set(desired.sections.keys).union(source.column.sections.keys) {
                let old = source.column.sections[y],page = desired.sections[y] ?? SectionPage(y: y,palette: [BlockState.air],indices: [UInt16](repeating: 0,count: 4096))
                let metadata = source.column.blockEntities.filter { $0.position.section == y } != desired.blockEntities.filter { $0.position.section == y }
                if page != old || metadata {
                    guard !page.palette.contains(.omitted) else { throw WorldError.invalid("Omitted structure cells cannot be written into a world") }
                    patches[y] = PagePatch(page: page,removedObjects: [])
                }
            }
            let invalidated = Set(patches.keys).union(view.pages[address]?.keys.map { $0 } ?? [])
            if !invalidated.isEmpty,let poi = try reader.source(address,folder: "poi") {
                var nbt = NBTReader(try AnvilReader.payload(poi))
                guard case .compound(var root) = try nbt.read() else { throw WorldError.invalid("Invalid point-of-interest data") }
                if case .compound(var sections)? = root["Sections"] {
                    let original = root
                    for y in invalidated {
                        if case .compound(var section)? = sections[String(y)] { section["Valid"] = .byte(0); sections[String(y)] = .compound(section) }
                    }
                    root["Sections"] = .compound(sections)
                    if root != original { poiChanges[address] = try NBTWriter.encode(.compound(root)) }
                }
            }
            guard !patches.isEmpty || existing == nil else { continue }
            let sections = originalRoot["sections"]?.items ?? []
            let hasBiomes = sections.contains { $0["biomes"] != nil }
            let missing = Set(patches.keys).subtracting(sections.compactMap { $0["Y"]?.integer })
            let dimension = try !missing.isEmpty && !hasBiomes ? reader.dimensionInfo().dimension : nil
            changes[address] = try NBTWriter.encode(AnvilWriter.patch(originalRoot,column: desired,patches: patches,dimension: dimension))
            expected[address] = desired; pages[address] = patches
        }
        progress(LoadingStep(title: "Preparing changed columns",completed: addresses.count,total: addresses.count))
        self.changes = changes; self.poiChanges = poiChanges; self.entityChanges = entityChanges; self.expected = expected; self.pages = pages
    }

    package func checkSources(_ world: URL) throws {
        let reader = AnvilReader(world: world)
        for (address,digest) in sources {
            let source = try reader.documentSource(address)
            guard source?.digest == digest || source == nil && DocumentSource.vacantVersion(digest) != nil else { throw WorldError.invalid("The source changed during save preparation") }
        }
    }

    package func write(to directory: URL) throws {
        try AnvilWriter.write(changes,to: directory.appendingPathComponent("region"),removing: removed)
        try AnvilWriter.write(poiChanges,to: directory.appendingPathComponent("poi"),removing: removed)
        try AnvilWriter.write(entityChanges,to: directory.appendingPathComponent("entities"),removing: removed)
    }

    package func verify(at directory: URL) throws {
        let reader = AnvilReader(world: directory)
        for address in removed {
            for folder in ["region","poi","entities"] { guard try reader.source(address,folder: folder) == nil else { throw WorldError.invalid("An undone column remains in the saved world") } }
        }
        for (address,patches) in pages {
            guard let column = try reader.read(address) else { throw WorldError.invalid("A staged column is missing") }
            for (y,patch) in patches where column.sections[y] != patch.page { throw WorldError.invalid("Saved blocks differ from the accepted edit") }
            guard column.blockEntities == expected[address]?.blockEntities else { throw WorldError.invalid("Saved block entities differ from the accepted edit") }
        }
        for address in entityChanges.keys {
            guard let source = try reader.source(address,folder: "entities"),try AnvilReader.entities(source,address: address) == expected[address]?.entities else { throw WorldError.invalid("Saved entities differ from the accepted edit") }
        }
    }
}
