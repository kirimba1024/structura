import Formats
import Foundation
import Voxel
import WorldModel

package struct DocumentOpening: Sendable {
    package enum InputKind: Equatable, Sendable { case automatic, world }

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

    package static func storage(_ input: URL, kind: InputKind = .automatic) throws -> URL {
        kind == .automatic && isStructureFile(input) ? input : try WorldDirectory(input).dimension.storage
    }

    package static func isStructureFile(_ input: URL) -> Bool {
        StructureFileFormat(fileExtension: input.pathExtension) != nil && !WorldDirectory.isDirectory(input)
    }

    package init(
        _ file: URL, region: String?, paletteIndex: Int, structure prepared: StructureSource? = nil, kind: InputKind = .automatic,
        readLevel: (URL) throws -> NBT = WorldMetadata.read
    ) throws {
        let isStructure = kind == .automatic && Self.isStructureFile(file)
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
            profileWorld = directory.resolvedProfileRoot
            dimensions = try directory.dimensions()
            let level = try readLevel(directory.root.appendingPathComponent("level.dat"))
            let start = try WorldStart(directory: directory, level: level)
            dayTime = start.dayTime
            environment = start.environment
            location = start.location
            openingIssues = start.issues
            dimensionID = directory.dimension.id
            let info = try AnvilReader.dimensionInfo(in: directory, level: level)
            persistence = .world(file, opened: .init(directory: directory, version: info.version, height: info.height))
            height = info.height
            worldDataVersion = info.version
            writeNotice = WorldWriteNotice.read(directory, position: location.position)
        }
    }
}
