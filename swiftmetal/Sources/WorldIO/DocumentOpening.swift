import Foundation

struct DocumentOpening: Sendable {
    let world: URL
    let location: WorldLocation
    let structure: StructureSource?
    let dimensions: [WorldDimension]
    let dimensionID: String
    let height: WorldHeight
    let recoveryNotice: String?

    init(_ file: URL,draft: DocumentDraft,region: String?,paletteIndex: Int) throws {
        world = file
        let isStructure = StructureFormat.extensions.contains(file.pathExtension.lowercased())
        recoveryNotice = try FileTransaction.recoverOrSetAside(document: file,isWorld: !isStructure,draft: draft)
        WorldBackups.schedulePrune(document: file,isWorld: !isStructure,draft: draft)
        structure = isStructure ? try StructureSource(file: file,region: region,paletteIndex: paletteIndex) : nil
        if let structure {
            location = structure.location
            dimensions = []
            dimensionID = ""
            height = WorldHeight(minimum: structure.bounds.lower.y,height: structure.bounds.dimensions.y)
        } else {
            let directory = try WorldDirectory(file),reader = AnvilReader(world: file)
            location = try reader.location()
            dimensions = try directory.dimensions()
            dimensionID = directory.dimension.id
            height = (try? reader.growthVersion().height) ?? .overworld
        }
    }
}
