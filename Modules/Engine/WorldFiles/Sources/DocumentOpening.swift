import Formats
import Foundation
import Voxel
import WorldModel

package struct DocumentOpening: Sendable {
    package let world: URL
    package let profileWorld: URL?
    package let location: WorldLocation
    package let structure: StructureSource?
    package let persistence: DocumentPersistence
    package let dimensions: [WorldDimension]
    package let dimensionID: String
    package let height: WorldHeight
    package let worldDataVersion: Int?
    package let dayTime: Int?
    package let environment: WorldEnvironment?
    package let openingIssues: [FileReadIssue]
    package let writeNotice: WorldWriteNotice?

    package static func storage(_ input: URL) throws -> URL {
        StructureFileFormat(fileExtension: input.pathExtension) != nil ? input : try WorldDirectory(input).dimension.storage
    }

    package init(_ file: URL, region: String?, paletteIndex: Int, structure prepared: StructureSource? = nil) throws {
        let isStructure = prepared != nil || StructureFileFormat(fileExtension: file.pathExtension) != nil
        structure = try prepared ?? (isStructure ? StructureSource(file: file, region: region, paletteIndex: paletteIndex) : nil)
        if let structure {
            world = file
            persistence = .structure(structure)
            profileWorld = nil
            openingIssues = structure.openingIssues
            writeNotice = nil
            location = structure.location
            dimensions = []
            dimensionID = ""
            height = WorldHeight(minimum: structure.bounds.lower.y, height: structure.bounds.dimensions.y)
            worldDataVersion = nil
            dayTime = nil
            environment = nil
        } else {
            let directory = try WorldDirectory(file)
            let file = directory.dimension.storage
            world = file
            let reader = AnvilReader(world: file)
            profileWorld = directory.resolvedProfileRoot
            dimensions = try directory.dimensions()
            let start = try WorldStart(world: file)
            dayTime = start.dayTime
            environment = start.environment
            location = start.location
            openingIssues = start.issues
            dimensionID = directory.dimension.id
            let info = try reader.dimensionInfo(in: directory)
            persistence = .world(file, opened: .init(directory: directory, version: info.version, height: info.height))
            height = info.height
            worldDataVersion = info.version
            writeNotice = WorldWriteNotice.read(directory, position: location.position)
        }
    }
}
