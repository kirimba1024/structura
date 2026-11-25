import Concurrency
import Document
import FileIO
import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

package struct WorldSavePlan: Sendable {
    package let sources: [ColumnAddress: Data]
    package let changes: [ColumnAddress: Data]
    package let poiChanges: [ColumnAddress: Data]
    package let entityChanges: [ColumnAddress: Data]
    package let removed: Set<ColumnAddress>
    package let created: Set<ColumnAddress>
    package let entityRemoved: Set<ColumnAddress>
    package let entityRegionOrder: [ColumnAddress]
    package let atomicEntities: Bool
    package let expected: [ColumnAddress: ChunkColumn]
    package let pages: [ColumnAddress: [Int: PagePatch]]
    private let verifiedRecords: Set<ColumnAddress>
    private let poiSources: [ColumnAddress: Data?]

    package var paths: [String] {
        var result = Set<String>()
        for (folder, entries) in [("region", changes), ("poi", poiChanges), ("entities", entityChanges)] {
            for address in Set(entries.keys).union(removed).union(folder == "entities" ? entityRemoved : []) {
                result.insert("\(folder)/r.\(floorDiv(address.x,32)).\(floorDiv(address.z,32)).mca")
            }
        }
        return result.sorted()
    }

    package init(world: URL, view: DocumentView, sources: [ColumnAddress: Data], progress: @Sendable (LoadingStep) -> Void = { _ in }) throws {
        created = Set(view.created.keys.filter { DocumentSource.vacantVersion(sources[$0] ?? Data()) != nil })
        removed = Set(view.originallyAbsent.keys).subtracting(view.created.keys)
        let reader = AnvilReader(world: world)
        var changes: [ColumnAddress: Data] = [:]
        var poiChanges: [ColumnAddress: Data] = [:]
        var entityChanges: [ColumnAddress: Data] = [:]
        var expected: [ColumnAddress: ChunkColumn] = [:]
        var pages: [ColumnAddress: [Int: PagePatch]] = [:]
        var entityRemoved = Set<ColumnAddress>()
        var verifiedRecords = Set<ColumnAddress>()
        var poiSources: [ColumnAddress: Data?] = [:]
        let addresses = Set(view.pages.keys).union(view.baselines.keys).union(view.entities.keys).union(view.quarantine.keys).union(view.created.keys).union(
            removed
        ).sorted()
        for (index, address) in addresses.enumerated() {
            progress(LoadingStep(title: "Preparing changed columns", completed: index, total: addresses.count))
            try Task.checkCancellation()
            let existing = try reader.documentSource(address)
            let vacant = (view.created[address]?.dataVersion ?? view.originallyAbsent[address]).map { DocumentSource.vacant(address, version: $0) }
            guard let source = existing ?? vacant, source.digest == sources[address] else {
                throw WorldError.invalid("The world changed at \(address.x), \(address.z); no files were saved")
            }
            if removed.contains(address) {
                poiSources.updateValue(try reader.source(address, folder: "poi")?.digest, forKey: address)
                continue
            }
            let input = try reader.source(address)
            let originalRoot: NBT
            let originalData = try input.map(AnvilReader.payload)
            if let originalData {
                var nbt = NBTReader(originalData)
                originalRoot = try nbt.read()
            } else {
                let info = try reader.growthVersion()
                originalRoot = try AnvilWriter.emptyRoot(source.column, dimension: info.dimension, height: info.height, biomes: reader.creationBiomes())
            }
            let desired = view.column(source.column)
            try LegacyBlockContext.validateGameNBT(desired.blockEntities.map(\.data) + desired.entities.map(\.data))
            let base = view.baselines[address] ?? source.column
            let protected = view.quarantine[address]?.retained ?? desired.quarantined ?? []
            let originals = base.quarantined ?? []
            if !originals.isEmpty || !protected.isEmpty || view.quarantine[address] != nil { verifiedRecords.insert(address) }
            let entityRecords = protected.filter { $0.folder == "entities" }
            let oldEntityRecords = (source.column.quarantined ?? []).filter { $0.folder == "entities" }
            if let container = entityRecords.first(where: { $0.index == nil }) {
                guard desired.entities == base.entities else {
                    throw WorldError.invalid("Review the quarantined entity container in Issues before changing entities in this chunk")
                }
                if container.payload != oldEntityRecords.first(where: { $0.index == nil })?.payload {
                    entityChanges[address] = container.payload
                    expected[address] = desired
                }
            } else if oldEntityRecords.contains(where: { $0.index == nil }), desired.entities.isEmpty {
                entityRemoved.insert(address)
                expected[address] = desired
            } else if desired.entities != source.column.entities || entityRecords.map(\.payload) != oldEntityRecords.map(\.payload) {
                guard JavaWriteSupport.worldVersions.contains(desired.dataVersion) else {
                    throw WorldError.invalid("Entity saving supports Java 1.18–\(MinecraftTarget.name)")
                }
                var fields = NBTCompound()
                if let data = try reader.source(address, folder: "entities") {
                    var nbt = NBTReader(try AnvilReader.payload(data))
                    guard case .compound(let root) = try nbt.read() else { throw WorldError.invalid("Invalid entity region") }
                    guard case .int(let version)? = root["DataVersion"], version > 0, version <= MinecraftTarget.dataVersion else {
                        throw WorldError.invalid("Entity chunk has an unknown or newer DataVersion; its data is read-only and no files were saved")
                    }
                    fields = root
                } else {
                    fields["DataVersion"] = .int(Int32(desired.dataVersion))
                }
                fields["Position"] = .ints([Int32(address.x), Int32(address.z)])
                fields["Entities"] = AnvilWriter.compoundList(try EntityTree.roots(desired.entities), preserving: fields["Entities"])
                entityChanges[address] = try Self.preserving(
                    NBTWriter.encode(.compound(fields)), records: entityRecords, originals: oldEntityRecords, column: desired)
                expected[address] = desired
            }
            var patches: [Int: PagePatch] = [:]
            let recordChanges =
                protected.filter { $0.folder == "region" }.map(\.payload) != (source.column.quarantined ?? []).filter { $0.folder == "region" }.map(\.payload)
            for y in Set(desired.sections.keys).union(source.column.sections.keys) {
                let old = source.column.sections[y]
                let page = desired.sections[y] ?? SectionPage(y: y, palette: [BlockState.air], indices: [UInt16](repeating: 0, count: 4096))
                if page != old, page.differences(from: old) != nil {
                    guard !page.palette.contains(.omitted) else { throw WorldError.invalid("Omitted structure cells cannot be written into a world") }
                    patches[y] = PagePatch(page: page, removedObjects: [])
                }
            }
            let invalidated = Set(patches.keys).union((view.pages[address] ?? [:]).compactMap { $0.value.changedCells == nil ? nil : $0.key })
            let poi = try invalidated.isEmpty ? nil : reader.source(address, folder: "poi")
            if !invalidated.isEmpty { poiSources.updateValue(poi?.digest, forKey: address) }
            if let poi {
                var nbt = NBTReader(try AnvilReader.payload(poi))
                guard case .compound(var root) = try nbt.read() else { throw WorldError.invalid("Invalid point-of-interest data") }
                if case .compound(var sections)? = root["Sections"] {
                    let original = root
                    for y in invalidated {
                        if case .compound(var section)? = sections[String(y)] {
                            section["Valid"] = .byte(0)
                            sections[String(y)] = .compound(section)
                        }
                    }
                    root["Sections"] = .compound(sections)
                    if root != original { poiChanges[address] = try NBTWriter.encode(.compound(root)) }
                }
            }
            guard !patches.isEmpty || existing == nil || recordChanges || source.column.blockEntities != desired.blockEntities else { continue }
            let sections = originalRoot["sections"]?.items ?? []
            let hasBiomes = sections.contains { $0["biomes"] != nil }
            let missing = Set(patches.keys).subtracting(sections.compactMap { $0["Y"]?.integer })
            let dimension = try !missing.isEmpty && !hasBiomes ? reader.dimensionInfo().dimension : nil
            let changedRoot: NBT
            if patches.isEmpty, case .compound(var fields) = originalRoot {
                let objectKey = fields["block_entities"] == nil && fields["TileEntities"] != nil ? "TileEntities" : "block_entities"
                fields[objectKey] = AnvilWriter.compoundList(desired.blockEntities.map(\.data), preserving: fields[objectKey])
                changedRoot = .compound(fields)
            } else {
                changedRoot = try AnvilWriter.patch(originalRoot, column: desired, patches: patches, dimension: dimension)
            }
            let changed = try Self.preserving(
                NBTWriter.encode(changedRoot), records: protected.filter { $0.folder == "region" },
                originals: originals.filter { $0.folder == "region" }, column: desired, originalData: originalData)
            for record in desired.quarantined ?? [] where record.folder == "region" {
                guard !desired.blockEntities.contains(where: { $0.position == record.blockPosition }) else {
                    throw WorldError.invalid("A quarantined block entity conflicts with added block data; review it in Issues before saving")
                }
            }
            if changed == originalData { continue }
            changes[address] = changed
            expected[address] = desired
            pages[address] = patches
        }
        var guardedSources = sources
        try WorldSaveUpdates.prepare(reader: reader, pages: pages, removed: removed, changes: &changes, sources: &guardedSources)
        self.sources = guardedSources
        progress(LoadingStep(title: "Preparing changed columns", completed: addresses.count, total: addresses.count))
        self.changes = changes
        self.poiChanges = poiChanges
        self.entityChanges = entityChanges
        self.entityRemoved = entityRemoved
        self.expected = expected
        self.pages = pages
        self.verifiedRecords = verifiedRecords
        self.poiSources = poiSources
        let entityAddresses = Set(entityChanges.keys).union(removed).union(entityRemoved)
        let entityRegions = Set(entityAddresses.map { ColumnAddress(x: floorDiv($0.x, 32), z: floorDiv($0.z, 32)) })
        if entityRegions.count > 1 {
            var before: [ColumnAddress: [WorldEntity]] = [:]
            var after: [ColumnAddress: [WorldEntity]] = [:]
            for address in entityAddresses {
                try Task.checkCancellation()
                if let source = try reader.source(address, folder: "entities") {
                    before[address] = try AnvilReader.entityRecords(source, address: address).values
                } else {
                    before[address] = []
                }
                after[address] = expected[address]?.entities ?? []
            }
            let order = EntityRegionOrder.regions(before: before, after: after)
            entityRegionOrder = order ?? []
            atomicEntities = order == nil
        } else {
            entityRegionOrder = []
            atomicEntities = false
        }
    }

    private static func preserving(_ input: Data, records: [QuarantinedRecord], originals: [QuarantinedRecord], column: ChunkColumn, originalData: Data? = nil)
        throws -> Data
    {
        var data = input
        for path in Set((records + originals).filter { $0.index != nil }.map(\.path)) {
            let retained = records.filter { $0.path == path }.sorted { ($0.index ?? -1) < ($1.index ?? -1) }
            guard let list = try NBTListRecords.read(data, at: path, check: Task.checkCancellation) else {
                throw WorldError.invalid("The saved chunk lost its quarantined record list")
            }
            var values = try (0..<list.count).map { try list.record($0) }
            if path.last == "Entities", records.first?.folder == "region" || originals.first?.folder == "region" {
                if let originalData, let source = try NBTListRecords.read(originalData, at: path, check: Task.checkCancellation) {
                    values = try (0..<source.count).map { try source.record($0) }
                }
                for original in originals where original.path == path {
                    if let index = values.firstIndex(of: original.payload) { values.remove(at: index) }
                }
            }
            var raw: [Data] = []
            for record in retained {
                try Task.checkCancellation()
                if path.last != "Entities", let node = try? QuarantinedNBT.read(record),
                    let entity = try? BlockEntity.read(.list(type: 10, [node]), address: column.address).first,
                    !(column.quarantined ?? []).contains(record)
                {
                    guard column.blockEntities.contains(entity) else { continue }
                    let encoded = try NBTWriter.encode(entity.data).dropFirst(3)
                    if let index = values.firstIndex(of: Data(encoded)) { values.remove(at: index) }
                }
                raw.append(record.payload)
            }
            data = try list.replacing(with: values + raw, check: Task.checkCancellation)
        }
        return data
    }

    package func checkSources(_ world: URL) throws {
        let reader = AnvilReader(world: world)
        for (address, digest) in sources {
            let source = try reader.documentDigest(address)
            guard source == digest || source == nil && DocumentSource.vacantVersion(digest) != nil else {
                throw WorldError.invalid("The source changed during save preparation")
            }
        }
        try checkPOISources(world)
    }

    package func checkPOISources(_ world: URL) throws {
        let reader = AnvilReader(world: world)
        for (address, digest) in poiSources {
            try Task.checkCancellation()
            guard try reader.source(address, folder: "poi")?.digest == digest else {
                throw WorldError.invalid(
                    "Point-of-interest data changed at \(address.x), \(address.z) during save preparation; no files were saved. Try Save again")
            }
        }
    }

    package func write(to directory: URL) throws {
        try AnvilWriter.write(changes, to: directory.appendingPathComponent("region"), removing: removed)
        try AnvilWriter.write(poiChanges, to: directory.appendingPathComponent("poi"), removing: removed)
        let folder = directory.appendingPathComponent("entities")
        let writes = try AnvilWriter.prepare(entityChanges, to: folder, removing: removed.union(entityRemoved), regionOrder: entityRegionOrder)
        for write in writes { try write.check() }
        if atomicEntities {
            let stage = try DirectoryStage(folder)
            defer { try? stage.discard() }
            for write in writes {
                try FileWrite(file: stage.directory.appendingPathComponent(write.file.lastPathComponent), data: write.data, expected: write.expected).install()
            }
            for write in writes { try write.check() }
            try stage.exchange()
            try stage.discard()
        } else {
            for write in writes { try write.install() }
        }
    }

    package func verify(at directory: URL) throws {
        let reader = AnvilReader(world: directory)
        for address in removed {
            for folder in ["region", "poi", "entities"] {
                guard try reader.source(address, folder: folder) == nil else { throw WorldError.invalid("An undone column remains in the saved world") }
            }
        }
        for address in entityRemoved {
            guard try reader.source(address, folder: "entities") == nil else {
                throw WorldError.invalid("A removed quarantined entity container remains in the saved world")
            }
        }
        for (address, patches) in pages {
            guard let column = try reader.read(address) else { throw WorldError.invalid("A staged column is missing") }
            for (y, patch) in patches where column.sections[y] != patch.page { throw WorldError.invalid("Saved blocks differ from the accepted edit") }
            guard column.blockEntities == expected[address]?.blockEntities else {
                throw WorldError.invalid("Saved block entities differ from the accepted edit")
            }
        }
        for address in entityChanges.keys {
            guard let source = try reader.source(address, folder: "entities"), try AnvilReader.entities(source, address: address) == expected[address]?.entities
            else { throw WorldError.invalid("Saved entities differ from the accepted edit") }
        }
        for (folder, changes) in [("region", changes), ("entities", entityChanges)] {
            for (address, expected) in changes where verifiedRecords.contains(address) {
                guard let source = try reader.source(address, folder: folder), try AnvilReader.payload(source) == expected else {
                    throw WorldError.invalid("Saved NBT bytes differ from the prepared records")
                }
            }
        }
    }
}
