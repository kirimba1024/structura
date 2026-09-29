import Foundation
import CryptoKit

enum DocumentPersistence: Sendable {
    case world(URL)
    case structure(StructureSource)

    var url: URL {
        switch self { case .world(let url): url; case .structure(let source): source.file }
    }
    var isWorld: Bool { if case .world = self { return true }; return false }

    func reloaded() throws -> Self {
        switch self { case .world: return self; case .structure(let source): return try .structure(StructureSource(file: source.file,region: source.region,paletteIndex: source.paletteIndex)) }
    }

    func source(_ address: ColumnAddress) throws -> DocumentSource? {
        switch self {
        case .world(let world): return try AnvilReader(world: world).documentSource(address)
        case .structure(let source):
            guard let column = source.columns[address],let receipt = source.source(address) else { return .vacant(address,version: source.clipboard.dataVersion) }
            return DocumentSource(column: column,digest: Data(SHA256.hash(data: receipt.digest)))
        }
    }

    func prepare(view: DocumentView,sources: [ColumnAddress: Data],draft: DocumentDraft) throws -> FileTransaction {
        try FileTransaction.recover(document: url,isWorld: isWorld,draft: draft)
        let lease = try SaveLease(document: url,isWorld: isWorld)
        var transaction: FileTransaction
        switch self {
        case .world(let world):
            let plan = try WorldSavePlan(world: world,view: view,sources: sources)
            transaction = try FileTransaction(document: world,isWorld: true,draft: draft,paths: plan.paths,lease: lease)
            try plan.write(to: transaction.staging)
            try plan.verify(at: transaction.staging)
            try plan.checkSources(world)
        case .structure(let source):
            guard try DurableFile.digest(source.file) == source.digest else { throw WorldError.invalid("The structure changed outside Structura") }
            let extent = view.extent ?? view.initialExtent ?? source.bounds
            let bases = source.columns.merging(view.created) { existing,_ in existing }
            let columns = bases.filter { extent.columns.contains($0.key) }.mapValues { view.column($0) }
            let value = try BlockClipboard.capture(extent,columns: columns)
            transaction = try FileTransaction(document: source.file,isWorld: false,draft: draft,paths: [source.file.lastPathComponent],lease: lease)
            let file = transaction.staging.appendingPathComponent(source.file.lastPathComponent)
            try source.saveCopy(value,to: file,extent: view.extent)
            let saved = try StructureSource(file: file,region: source.region,paletteIndex: source.paletteIndex).clipboard
            guard saved.size == value.size,saved.dataVersion == value.dataVersion else { throw WorldError.invalid("Structure save verification failed") }
            for i in value.indices.indices {
                let p = BlockPosition(x: i%value.size.x,y: i/(value.size.x*value.size.z),z: i/value.size.x%value.size.z)
                guard saved.state(p) == value.state(p) else { throw WorldError.invalid("Saved structure blocks differ from the accepted edit") }
            }
            guard saved.objects == value.objects else { throw WorldError.invalid("Saved structure block entities differ from the accepted edit") }
            guard (saved.entities ?? []) == (value.entities ?? []) else { throw WorldError.invalid("Saved structure entities differ from the accepted edit") }
        }
        try transaction.seal()
        return transaction
    }

    func install(_ transaction: FileTransaction,sources: [ColumnAddress: Data],absentVersions: [ColumnAddress: Int] = [:]) throws -> SaveInstallation {
        do {
            try transaction.install()
            let backing = try reloaded()
            var updated: [ColumnAddress: Data] = [:]
            for address in sources.keys {
                if let source = try backing.source(address) { updated[address] = source.digest }
                else if let version = absentVersions[address] { updated[address] = DocumentSource.vacant(address,version: version).digest }
                else if let digest = sources[address],DocumentSource.vacantVersion(digest) != nil { updated[address] = digest }
                else { throw WorldError.invalid("A saved column disappeared") }
            }
            return SaveInstallation(transaction: transaction,backing: backing,sources: updated)
        } catch {
            do { try transaction.rollback() }
            catch { throw WorldError.invalid("Save requires recovery: \(error.localizedDescription)") }
            throw error
        }
    }
}

struct SaveInstallation: Sendable {
    var transaction: FileTransaction
    let backing: DocumentPersistence
    let sources: [ColumnAddress: Data]
}

extension AnvilReader {
    func documentSource(_ address: ColumnAddress) throws -> DocumentSource? {
        guard let terrain = try source(address) else { return nil }
        let entities = try source(address,folder: "entities")
        var column = try Self.decode(terrain,address: address)
        if let entities { column.entities = try Self.entities(entities,address: address) }
        return DocumentSource(column: column,digest: Data(SHA256.hash(data: terrain.digest+(entities?.digest ?? Data()))))
    }
}

struct WorldSavePlan: Sendable {
    let sources: [ColumnAddress: Data]
    let changes: [ColumnAddress: Data]
    let poiChanges: [ColumnAddress: Data]
    let entityChanges: [ColumnAddress: Data]
    let removed: Set<ColumnAddress>
    let expected: [ColumnAddress: ChunkColumn]
    let pages: [ColumnAddress: [Int: PagePatch]]

    var paths: [String] {
        var result = Set<String>()
        for (folder,entries) in [("region",changes),("poi",poiChanges),("entities",entityChanges)] {
            for address in Set(entries.keys).union(removed) { result.insert("\(folder)/r.\(floorDiv(address.x,32)).\(floorDiv(address.z,32)).mca") }
        }
        return result.sorted()
    }

    init(world: URL,view: DocumentView,sources: [ColumnAddress: Data]) throws {
        self.sources = sources
        removed = Set(view.originallyAbsent.keys).subtracting(view.created.keys)
        let reader = AnvilReader(world: world)
        var changes: [ColumnAddress: Data] = [:],poiChanges: [ColumnAddress: Data] = [:],entityChanges: [ColumnAddress: Data] = [:]
        var expected: [ColumnAddress: ChunkColumn] = [:],pages: [ColumnAddress: [Int: PagePatch]] = [:]
        for address in Set(view.pages.keys).union(view.baselines.keys).union(view.entities.keys).union(view.created.keys).union(removed).sorted() {
            try Task.checkCancellation()
            let existing = try reader.documentSource(address)
            let vacant = (view.created[address]?.dataVersion ?? view.originallyAbsent[address]).map { DocumentSource.vacant(address,version: $0) }
            guard let source = existing ?? vacant,source.digest == sources[address] else { throw WorldError.invalid("The world changed at \(address.x), \(address.z); no files were saved") }
            if removed.contains(address) { continue }
            let input = try reader.source(address)
            let originalRoot: NBT
            if let input { var nbt = NBTReader(try AnvilReader.payload(input)); originalRoot = try nbt.read() }
            else { let info = try reader.growthVersion(); originalRoot = AnvilWriter.emptyRoot(source.column,dimension: info.dimension,height: info.height) }
            let desired = view.column(source.column)
            if desired.entities != source.column.entities {
                guard (2860...3955).contains(desired.dataVersion) else { throw WorldError.invalid("Entity saving supports Java 1.18–1.21.1") }
                var fields: [String: NBT] = [:]
                if let data = try reader.source(address,folder: "entities") {
                    var nbt = NBTReader(try AnvilReader.payload(data))
                    guard case .compound(let root) = try nbt.read() else { throw WorldError.invalid("Invalid entity region") }
                    fields = root
                }
                fields["DataVersion"] = .int(Int32(desired.dataVersion))
                fields["Position"] = .ints([Int32(address.x),Int32(address.z)])
                fields["Entities"] = .list(type: 10,try EntityTree.roots(desired.entities))
                entityChanges[address] = try NBTWriter.encode(.compound(fields))
                expected[address] = desired
            }
            var patches: [Int: PagePatch] = [:]
            for y in Set(desired.sections.keys).union(source.column.sections.keys) {
                let old = source.column.sections[y],page = desired.sections[y] ?? SectionPage(y: y,palette: [BlockFill.air],indices: [UInt16](repeating: 0,count: 4096))
                let metadata = source.column.blockEntities.filter { $0.position.section == y } != desired.blockEntities.filter { $0.position.section == y }
                if page != old || metadata {
                    guard !page.palette.contains(.omitted) else { throw WorldError.invalid("Omitted structure cells cannot be written into a world") }
                    patches[y] = PagePatch(page: page,removedObjects: [])
                }
            }
            guard !patches.isEmpty || existing == nil else { continue }
            changes[address] = try NBTWriter.encode(AnvilWriter.patch(originalRoot,column: desired,patches: patches))
            expected[address] = desired; pages[address] = patches
            if let poi = try reader.source(address,folder: "poi") {
                var nbt = NBTReader(try AnvilReader.payload(poi))
                guard case .compound(var root) = try nbt.read() else { throw WorldError.invalid("Invalid point-of-interest data") }
                if case .compound(var sections)? = root["Sections"] {
                    for y in patches.keys {
                        if case .compound(var section)? = sections[String(y)] { section["Valid"] = .byte(0); sections[String(y)] = .compound(section) }
                    }
                    root["Sections"] = .compound(sections)
                }
                poiChanges[address] = try NBTWriter.encode(.compound(root))
            }
        }
        self.changes = changes; self.poiChanges = poiChanges; self.entityChanges = entityChanges; self.expected = expected; self.pages = pages
    }

    func checkSources(_ world: URL) throws {
        let reader = AnvilReader(world: world)
        for (address,digest) in sources {
            let source = try reader.documentSource(address)
            guard source?.digest == digest || source == nil && DocumentSource.vacantVersion(digest) != nil else { throw WorldError.invalid("The source changed during save preparation") }
        }
    }

    func write(to directory: URL) throws {
        try AnvilWriter.write(changes,to: directory.appendingPathComponent("region"),removing: removed)
        try AnvilWriter.write(poiChanges,to: directory.appendingPathComponent("poi"),removing: removed)
        try AnvilWriter.write(entityChanges,to: directory.appendingPathComponent("entities"),removing: removed)
    }

    func verify(at directory: URL) throws {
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
