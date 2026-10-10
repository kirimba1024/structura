import Foundation

struct DocumentOpening: Sendable {
    let world: URL
    let profileWorld: URL?
    let location: WorldLocation
    let structure: StructureSource?
    let dimensions: [WorldDimension]
    let dimensionID: String
    let height: WorldHeight
    let worldDataVersion: Int?
    let recoveryNotice: String?
    let openingIssues: [FileReadIssue]

    static func storage(_ input: URL) throws -> URL {
        StructureFormat.extensions.contains(input.pathExtension.lowercased()) ? input : try WorldDirectory(input).dimension.storage
    }

    init(_ file: URL,draft: any HistoryStore,region: String?,paletteIndex: Int) throws {
        let file = try Self.storage(file)
        world = file
        let isStructure = StructureFormat.extensions.contains(file.pathExtension.lowercased())
        let legacy = try (draft as? JournalHistory)?.recoverLegacySave(document: file,isWorld: !isStructure)
        recoveryNotice = try FileTransaction.recoverOrSetAside(document: file,isWorld: !isStructure,draft: draft) ?? legacy
        WorldBackups.schedulePrune(document: file,isWorld: !isStructure,draft: draft)
        structure = isStructure ? try StructureSource(file: file,region: region,paletteIndex: paletteIndex) : nil
        if let structure {
            profileWorld = nil
            openingIssues = []
            location = structure.location
            dimensions = []
            dimensionID = ""
            height = WorldHeight(minimum: structure.bounds.lower.y,height: structure.bounds.dimensions.y)
            worldDataVersion = nil
        } else {
            let directory = try WorldDirectory(file),reader = AnvilReader(world: file)
            profileWorld = directory.root
            let start = try WorldStart(world: file)
            location = start.location
            openingIssues = start.issues
            dimensions = try directory.dimensions()
            dimensionID = directory.dimension.id
            let info = try reader.dimensionInfo()
            height = info.height
            worldDataVersion = info.version
        }
    }
}
