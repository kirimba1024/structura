import Foundation

struct NativeBatch {
    static func run(_ request: BatchRequest) async throws -> String {
        let pool = WorkPool(name: "Batch I/O and computation",count: 1)
        guard request.input.resolvingSymlinksInPath().standardizedFileURL != request.output.resolvingSymlinksInPath().standardizedFileURL else { throw WorldError.invalid("Batch output must be separate from the input") }
        guard !FileManager.default.fileExists(atPath: request.output.path) else { throw WorldError.invalid("Batch output already exists; choose a new destination") }
        if request.command == .recoverDraft {
            try await pool.run { try LegacyDraftImport.recover(request.input,to: request.output) }
            let recovered = try await pool.run { try StructureSource(file: request.output) }
            let warnings = recovered.root["StructuraImportedHistory"] == nil ? [recovered.root["StructuraRecoveryNotice"]?.text ?? "Recovered view; original source remains unchanged"] : []
            return try encode(ConversionResult(warnings: warnings,output: request.output.path))
        }
        if request.command == .generateTree {
            try await pool.run { try BatchPublication.generateTree(request.input,to: request.output,assets: request.assets ?? LaunchOptions([]).assetURL(),packs: request.packs,strict: request.strict,set: request.exportSet) }
            return try encode(ConversionResult(warnings: [],output: request.output.path))
        }
        if request.command == .convert {
            let result = try await pool.run {
                try StructureConversion.convert(request.input,to: request.output,strict: request.strict,sourceDataVersion: request.sourceDataVersion,targetDataVersion: request.targetDataVersion,region: request.region,paletteIndex: request.paletteIndex)
            }
            return try encode(result)
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("structura-batch-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let isStructure = StructureFormat.extensions.contains(request.input.pathExtension.lowercased())
        let source = try await pool.run { isStructure ? try StructureSource(file: request.input,region: request.region,paletteIndex: request.paletteIndex) : nil }
        if request.sourceDataVersion != nil {
            throw WorldError.invalid("Source-version options apply to convert; convert the source before editing or exporting")
        }
        guard let selection = request.selection ?? source?.bounds else { throw WorldError.invalid("World batch operations require --selection x,y,z:x,y,z") }
        let store = WorldStore(world: request.input,structure: source)
        let document = WorldDocument(world: request.input,draft: DocumentDraft(world: request.input,directory: temporary),bounds: source?.bounds) { try await store.documentSource($0) }
        try await document.restore()
        let value = if let source,request.selection == nil { source.clipboard } else { try await document.copy(selection,id: UUID()) }
        switch request.command {
        case .convert,.recoverDraft,.generateTree: break
        case .cleanup,.trim:
            let result = try await pool.run { try request.command == .cleanup ? PlacementCleanup.cleanup(value) : PlacementCleanup.trim(value) }
            try await pool.run { try StructureFormat.write(result.value,to: request.output) }
        case .analyze:
            let report = try await pool.run {
                let materials = try request.assets.map { try MaterialLibrary.load(from: $0,packs: request.packs) }
                return try SpatialAnalysis.report(value,colors: materials?.paletteColors(value.palette) ?? [:])
            }
            try await pool.run { try DurableFile.write(Data(encode(report).utf8),to: request.output) }
        case .distance:
            let distance = try await pool.run { try SpatialAnalysis.signedDistance(value) }
            let result = DistanceReport(size: [value.size.x,value.size.y,value.size.z],values: distance)
            try await pool.run { try DurableFile.write(Data(encode(result).utf8),to: request.output) }
        case .export,.publish,.generate:
            let originalOnly = request.command == .publish || request.command == .generate
            guard !originalOnly || source != nil && request.selection == nil else { throw WorldError.invalid("Publication requires a complete structure file; its original bytes are copied unchanged") }
            let assets = try request.assets ?? LaunchOptions([]).assetURL()
            try await pool.run {
                let materials = try MaterialLibrary.load(from: assets,packs: request.packs)
                try NativeExport.package(value,materials: materials,to: request.output,original: originalOnly ? request.input : nil,strict: request.strict,set: request.exportSet)
            }
        case .fill,.replace,.dilate,.erode,.setNBT,.prepare,.largest,.components:
            let edit: RegionEdit
            if request.command == .components {
                var replacement = try await pool.run { try ComponentFilter.keeping(value,minimum: request.minimumPart,maximumParts: request.maximumParts,connectivity: request.connectivity) }
                replacement.entities = nil
                edit = RegionEdit(selection: selection,state: BlockFill.air,clipboard: replacement)
            } else if request.command == .prepare || request.command == .largest {
                var replacement = try await pool.run { try request.command == .prepare ? PlacementAnalysis.prepare(value) : PlacementAnalysis.largestComponent(value,connectivity: request.connectivity) }
                replacement.entities = nil
                edit = RegionEdit(selection: selection,state: BlockFill.air,clipboard: replacement)
            } else if request.command == .setNBT {
                let replacement = try await pool.run { try NBTEditing.replacing(value,path: request.nbtPath!,literal: request.nbtValue!) }
                edit = RegionEdit(selection: selection,state: BlockFill.air,clipboard: replacement,removeEntities: true,preserveEntityIDs: true)
            } else if request.command == .fill || request.command == .replace {
                edit = RegionEdit(selection: selection,state: request.state,matching: request.matching)
            } else {
                var replacement = try await pool.run { try SpatialAnalysis.morphology(value,radius: request.radius,dilate: request.command == .dilate,material: request.state) }
                replacement.entities = nil
                edit = RegionEdit(selection: selection,state: request.state,clipboard: replacement)
            }
            _ = try await document.edit([edit],label: request.command.rawValue.capitalized,id: UUID())
            if let source {
                let result = try await document.copy(source.bounds,id: UUID())
                try await pool.run { try source.saveCopy(result,to: request.output) }
            } else {
                let snapshot = try await document.exportState()
                try await pool.run { try WorldExport.saveCopy(world: request.input,to: request.output,view: snapshot.view,sources: snapshot.sources) }
            }
        }
        return try encode(ConversionResult(warnings: [],output: request.output.path))
    }

    private static func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        return String(decoding: try encoder.encode(value),as: UTF8.self)
    }
    private struct DistanceReport: Encodable {
        let size: [Int]
        let values: [Int32]
        let layout = "X fastest, then Z, then Y"
        let metric = "Six-neighbor Manhattan distance; occupied negative, omitted zero; boundary layer magnitude one"
    }
}
