import Analysis
import Assets
import Concurrency
import Document
import FileIO
import Formats
import Foundation
import Meshing
import Streaming
import Voxel
import WorldFiles
import WorldModel

package struct NativeBatch {
    package static func run(_ request: BatchRequest) async throws -> String {
        let pool = WorkPool(name: "Batch I/O and computation", count: 1)
        guard request.input.resolvingSymlinksInPath().standardizedFileURL != request.output.resolvingSymlinksInPath().standardizedFileURL else {
            throw WorldError.invalid("Batch output must be separate from the input")
        }
        guard !FileManager.default.fileExists(atPath: request.output.path) else {
            throw WorldError.invalid("Batch output already exists; choose a new destination")
        }
        if request.command == .recoverDraft {
            try await pool.run { try LegacyDraftImport.recover(request.input, to: request.output) }
            let warnings: [String] = []
            return try encode(ConversionResult(warnings: warnings, output: request.output.path))
        }
        if request.command == .convert {
            let result = try await pool.run {
                try StructureConversion.convert(
                    request.input, to: request.output, strict: request.strict, sourceDataVersion: request.sourceDataVersion,
                    targetDataVersion: request.targetDataVersion, region: request.region, paletteIndex: request.paletteIndex, publication: .create)
            }
            return try encode(result)
        }
        let isStructure = StructureFileFormat(fileExtension: request.input.pathExtension) != nil
        guard isStructure || request.region == nil && request.paletteIndex == nil else {
            throw WorldError.invalid("Region and palette selection are not available for worlds")
        }
        let source = try await pool.run {
            guard isStructure else { return nil as StructureSource? }
            let source = try StructureSource(file: request.input, region: request.region, paletteIndex: request.paletteIndex ?? 0)
            try StructureFormat.validateSelection(source.root, region: request.region, paletteIndex: request.paletteIndex)
            return source
        }
        if request.sourceDataVersion != nil {
            throw WorldError.invalid("Source-version options apply to convert; convert the source before editing or exporting")
        }
        guard let selection = request.selection ?? source?.bounds else { throw WorldError.invalid("World batch operations require --selection x,y,z:x,y,z") }
        let input = try await pool.run { try DocumentOpening.storage(request.input) }
        let context = source.map(DocumentPersistence.structure) ?? .world(input)
        let document = DocumentContent(world: input, structure: source, context: context).document
        func selectionValue() async throws -> BlockClipboard {
            if let source, request.selection == nil { return source.clipboard }
            return try await document.readSelection(selection)
        }
        func exportDocument(worldSelection: BlockSelection) async throws {
            if let source {
                let view = await document.snapshot()
                try await pool.run {
                    try source.export(source.capture(view), to: request.output, extent: view.extent, publication: .create)
                }
            } else {
                let result = try await document.copy(worldSelection, id: UUID())
                try await pool.run { try StructureFormat.write(result, to: request.output, publication: .create) }
            }
        }
        var warnings: [String] = []
        switch request.command {
        case .convert, .recoverDraft: break
        case .ground, .dome:
            let edit = try await prepareGeneration(request, selection: selection, structureBounds: source?.bounds, using: pool) {
                try await document.readSelection($0)
            }
            _ = try await document.edit([edit], label: request.command.rawValue, id: UUID())
            let extent = (source?.bounds ?? selection).union(edit.selection)
            try await exportDocument(worldSelection: extent)
        case .cleanup, .trim:
            let value = try await selectionValue()
            let result = try await pool.runCancellable { check in
                try request.command == .cleanup ? PlacementCleanup.cleanup(value, check: check) : PlacementCleanup.trim(value, check: check)
            }
            try await pool.run {
                if let source {
                    let extent = result.value.selection(at: selection.lower + result.offset)
                    try source.export(result.value, to: request.output, extent: extent, publication: .create)
                } else {
                    try StructureFormat.write(result.value, to: request.output, publication: .create)
                }
            }
        case .analyze:
            let value = try await selectionValue()
            let report = try await pool.runCancellable { check in
                let materials = try request.assets.map { try MaterialLibrary.load(from: $0, packs: request.packs) }
                let report = try SelectionAnalysis.report(
                    value, colors: materials?.paletteColors(value.palette) ?? [:], path: request.input.lastPathComponent, guide: materials?.guide,
                    catalog: materials?.blockCatalog ?? BlockCatalog.shared, check: check)
                return (value: report, issues: materials?.resourceIssues ?? [])
            }
            warnings = report.issues
            try await pool.run { try DurableFile.write(Data(encode(report.value).utf8), to: request.output, publication: .create) }
        case .distance:
            let value = try await selectionValue()
            let distance = try await pool.runCancellable { check in try SpatialAnalysis.signedDistance(value, check: check) }
            let result = DistanceReport(size: [value.size.x, value.size.y, value.size.z], values: distance)
            try await pool.run { try DurableFile.write(Data(encode(result).utf8), to: request.output, publication: .create) }
        case .export:
            let value = try await selectionValue()
            guard let assets = request.assets ?? MinecraftClient.automatic() else { throw WorldError.invalid(MinecraftClient.missing) }
            let result = try await pool.run {
                let materials = try MaterialLibrary.load(from: assets, packs: request.packs)
                let exported = try ModelExport.write(value, materials: materials, to: request.output, strict: request.strict, replacing: false)
                return materials.resourceIssues + exported.warnings
            }
            return try encode(ConversionResult(warnings: result, output: request.output.path))
        case .fill, .replace, .dilate, .erode, .setNBT, .prepare, .largest, .components:
            let edit: RegionEdit
            if request.command == .fill || request.command == .replace {
                edit = RegionEdit(selection: selection, state: request.state, matching: request.matching)
            } else {
                let value = try await selectionValue()
                if request.command == .components {
                    var replacement = try await pool.runCancellable { check in
                        try ComponentFilter.keeping(
                            value, minimum: request.minimumPart, maximumParts: request.maximumParts, connectivity: request.connectivity, check: check)
                    }
                    replacement.entities = nil
                    edit = RegionEdit(selection: selection, pasting: replacement)
                } else if request.command == .prepare || request.command == .largest {
                    var replacement = try await pool.runCancellable { check in
                        try request.command == .prepare
                            ? PlacementCleanup.prepare(value, check: check)
                            : PlacementAnalysis.largestComponent(value, connectivity: request.connectivity, check: check)
                    }
                    replacement.entities = nil
                    edit = RegionEdit(selection: selection, pasting: replacement)
                } else if request.command == .setNBT {
                    let replacement = try await pool.runCancellable { check in
                        try NBTEditing.replacing(value, path: request.nbtPath!, literal: request.nbtValue!, check: check)
                    }
                    edit = RegionEdit(selection: selection, pasting: replacement, removeEntities: true, preserveEntityIDs: true)
                } else {
                    var replacement = try await pool.runCancellable { check in
                        try SpatialAnalysis.morphology(value, radius: request.radius, dilate: request.command == .dilate, material: request.state, check: check)
                    }
                    replacement.entities = nil
                    edit = RegionEdit(selection: selection, pasting: replacement)
                }
            }
            _ = try await document.edit([edit], label: request.command.rawValue.capitalized, id: UUID())
            try await exportDocument(worldSelection: selection)
        }
        return try encode(ConversionResult(warnings: warnings, output: request.output.path))
    }

    static func prepareGeneration(
        _ request: BatchRequest, selection: BlockSelection, structureBounds: BlockSelection?, using pool: WorkPool,
        capture: (BlockSelection) async throws -> BlockClipboard
    ) async throws -> RegionEdit {
        let generator: StructureGenerator = request.command == .ground ? .ground : .dome
        try selection.validateEdit()
        let profile = try request.generationProfile.applicable(to: generator)
        let bounds = try StructureGeneration.contextBounds(for: selection.dimensions, profile: profile)
        let region = BlockSelection(selection.lower + bounds.lower, selection.lower + bounds.upper)
        let value = try await capture(selection)
        let layout = try await pool.runCancellable { check in
            try StructureGeneration.prepare(value, profile: profile, check: check)
        }
        let contextRegion: BlockSelection
        if let bounds = structureBounds {
            contextRegion = BlockSelection(
                BlockPosition(x: max(region.lower.x, bounds.lower.x), y: max(region.lower.y, bounds.lower.y), z: max(region.lower.z, bounds.lower.z)),
                BlockPosition(x: min(region.upper.x, bounds.upper.x), y: min(region.upper.y, bounds.upper.y), z: min(region.upper.z, bounds.upper.z)))
        } else {
            contextRegion = region
        }
        let context = if contextRegion == selection { value } else { try await capture(contextRegion) }
        return try await pool.runCancellable { check in
            let environment = try layout.environment(
                containing: context, at: contextRegion.lower - region.lower, exteriorIsAir: structureBounds != nil, check: check)
            return try layout.build(generator, seed: request.seed, environment: environment, check: check).edit(at: selection.lower)
        }
    }

    private static func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
    private struct DistanceReport: Encodable {
        let size: [Int]
        let values: [Int32]
        let layout = "X fastest, then Z, then Y"
        let metric = "Six-neighbor Manhattan distance; occupied negative, omitted zero; boundary layer magnitude one"
    }
}
