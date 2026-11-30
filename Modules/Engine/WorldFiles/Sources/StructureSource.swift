import CryptoKit
import Document
import FileIO
import Formats
import Foundation
import Voxel
import WorldModel

package struct StructureSource: Sendable {
    package let file: URL
    package let storageFile: URL
    package let digest: Data
    package let isStored: Bool
    package let root: NBT
    package let blocks: StructureBlocks?
    package let clipboard: BlockClipboard
    package let bounds: BlockSelection
    package let columns: [ColumnAddress: ChunkColumn]
    package let openingIssues: [FileReadIssue]

    package let region: String?
    package let paletteIndex: Int
    package let paletteCount: Int
    package let regionNames: [String]
    private let litematicLayout: LitematicLayout?
    private let layoutOrigin: BlockPosition

    private static func structureSpace(_ value: BlockClipboard) -> BlockClipboard {
        guard value.isEntityOnly, value.objects.isEmpty else { return value }
        return BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: [.air],
            indices: Array(repeating: 0, count: value.indices.count), objects: [], entities: value.entities, entityScope: value.anchorScope)
    }

    package init(file: URL, region: String? = nil, paletteIndex: Int = 0) throws {
        let storageFile = file.resolvingSymlinksInPath().standardizedFileURL
        let bytes = try BoundedFile.read(storageFile, limit: IOLimits.structureBytes, reason: "Structure file exceeds 64 MiB")
        try self.init(file: file, data: bytes, region: region, paletteIndex: paletteIndex, storageFile: storageFile)
    }

    package init(
        file: URL, data: Data, region: String? = nil, paletteIndex: Int = 0, preservingLayout source: Self? = nil, storageFile: URL? = nil
    ) throws {
        guard data.count <= IOLimits.structureBytes else { throw WorldError.invalid("Structure file exceeds 64 MiB") }
        self.region = region
        self.paletteIndex = paletteIndex
        isStored = true
        self.file = file
        self.storageFile = storageFile ?? (source?.file == file ? source?.storageFile : nil) ?? file.resolvingSymlinksInPath().standardizedFileURL
        digest = Data(SHA256.hash(data: data))
        (root, blocks) = try StructureFormat.load(data, format: StructureFileFormat(fileExtension: file.pathExtension) ?? .nbt)
        let container = try StructureContainer.detect(root)
        paletteCount = container == .java ? max(1, root["palettes"]?.items.count ?? 1) : 1
        if container == .litematic, case .compound(let regions)? = root["Regions"] {
            regionNames = regions.keys.sorted()
        } else {
            regionNames = []
        }
        clipboard = Self.structureSpace(try StructureFormat.read(root, blocks: blocks, region: region, paletteIndex: paletteIndex))
        let origin: BlockPosition
        if case .ints(let stored)? = root["StructuraOrigin"], stored.count == 3 {
            origin = BlockPosition(x: Int(stored[0]), y: Int(stored[1]), z: Int(stored[2]))
        } else {
            let originY: Int
            if clipboard.size.y > 2048 {
                originY = -2048
            } else if clipboard.size.y > 320 {
                originY = -64
            } else {
                originY = 0
            }
            origin = BlockPosition(x: 0, y: originY, z: 0)
        }
        let bounds = clipboard.selection(at: origin)
        self.bounds = bounds
        if container == .litematic {
            if let source, let layout = source.litematicLayout {
                guard source.region == region else { throw WorldError.invalid("The selected Litematic region changed") }
                litematicLayout = layout
                layoutOrigin = source.layoutOrigin
            } else {
                litematicLayout = try LitematicLayout(root, region: region)
                layoutOrigin = bounds.lower
            }
        } else {
            litematicLayout = nil
            layoutOrigin = bounds.lower
        }
        try bounds.validateDocument()
        columns = try ClipboardColumns.build(clipboard, at: origin)
        openingIssues = LegacyBlockContext.warnings(root, value: clipboard).map { FileReadIssue(file: file, message: $0) }
    }

    package init(value: BlockClipboard, file: URL) throws {
        let value = Self.structureSpace(value)
        try value.validate()
        self.file = file
        storageFile = file
        isStored = false
        root = try StructureFormat.root(value, spongeVersion: nil)
        digest = Data(SHA256.hash(data: try StructureFormat.encodedRoot(root, format: .nbt)))
        blocks = nil
        clipboard = value
        bounds = value.selection(at: .zero)
        try bounds.validateDocument()
        columns = try ClipboardColumns.build(value, at: .zero)
        region = nil
        paletteIndex = 0
        paletteCount = 1
        regionNames = []
        litematicLayout = nil
        layoutOrigin = .zero
        openingIssues = LegacyBlockContext.warnings(root, value: value).map { FileReadIssue(file: file, message: $0) }
    }

    package func reloaded() throws -> Self {
        let bytes = try BoundedFile.read(storageFile, limit: IOLimits.structureBytes, reason: "Structure file exceeds 64 MiB")
        return try Self(file: file, data: bytes, region: region, paletteIndex: paletteIndex, storageFile: storageFile)
    }

    package var location: WorldLocation {
        let center = (bounds.lower.vector + bounds.upper.vector) / 2
        let framingPadding = 12.0
        let distance = Double(max(clipboard.size.x, clipboard.size.y, clipboard.size.z)) + framingPadding
        let diagonalOffset = SIMD3(repeating: distance * 0.65)
        return WorldLocation(position: center + diagonalOffset, yaw: 135, pitch: 35, name: file.lastPathComponent)
    }

    package func source(_ address: ColumnAddress) -> ChunkSource? {
        guard columns[address] != nil else { return nil }
        return ChunkSource(compression: 0, payload: digest + Data("\(address.x),\(address.z):\(region ?? "*"):\(paletteIndex)".utf8))
    }

    package func capture(_ view: DocumentView) throws -> BlockClipboard {
        let extent = view.extent ?? view.initialExtent ?? bounds
        try extent.validateDocument()
        var bases = columns.merging(view.baselines) { existing, _ in existing }.merging(view.created) { existing, _ in existing }
        for address in extent.columns where bases[address] == nil { bases[address] = DocumentSource.vacant(address, version: clipboard.dataVersion).column }
        return try ClipboardCapture.read(
            extent, columns: bases.mapValues { view.column($0) }, includingExternalEntities: true, requireUniformEntityVersion: true,
            scope: clipboard.anchorScope)
    }

    package func validateExportDestination(_ destination: URL) throws {
        guard destination.standardizedFileURL != file.standardizedFileURL,
            destination.resolvingSymlinksInPath().standardizedFileURL != storageFile
        else {
            throw WorldError.invalid("Choose a new file for Export")
        }
    }

    package func export(_ value: BlockClipboard, to destination: URL, extent: BlockSelection? = nil, publication: DurableFile.Publication = .replace) throws {
        try validateExportDestination(destination)
        try DurableFile.write(encoded(value, to: destination, extent: extent, output: .game), to: destination, publication: publication)
    }

    package func encoded(_ value: BlockClipboard, to destination: URL, extent: BlockSelection? = nil, output: StructureOutput = .document) throws -> Data {
        if output == .game { try LegacyBlockContext.validateGameOutput(value) }
        try extent?.validateDocument()
        guard let format = StructureFileFormat(fileExtension: destination.pathExtension) else {
            throw WorldError.invalid("Unsupported structure destination; use convert with a supported format")
        }
        let updated = try updatedRoot(value, format: format, extent: extent)
        let root = StructureMetadata.applying(to: updated, origin: extent?.lower, output: output)
        if output == .game { try LegacyBlockContext.validateGameNBT([root]) }
        return try StructureFormat.encodedRoot(root, format: format)
    }

    private func updatedRoot(_ value: BlockClipboard, format: StructureFileFormat, extent: BlockSelection?) throws -> NBT {
        guard extent?.dimensions == value.size || value.size == clipboard.size else { throw WorldError.invalid("Structure dimensions changed unexpectedly") }
        let container = try StructureContainer.detect(root)
        if isStored {
            guard try DurableFile.digest(storageFile) == digest else {
                throw WorldError.invalid("The source structure changed outside Structura; reopen it before saving")
            }
        }
        if container == .bedrock {
            guard format == .mcstructure else {
                throw WorldError.invalid("Save preserves the Bedrock format; choose .mcstructure")
            }
            let lower = extent?.lower ?? bounds.lower
            let generated = try BedrockPaletteWrite.preserving(
                BedrockDocument.root(value), original: root, source: clipboard, updated: value,
                offset: SIMD3(bounds.lower.x - lower.x, bounds.lower.y - lower.y, bounds.lower.z - lower.z))
            func merge(_ old: NBT, _ fresh: NBT) -> NBT {
                guard case .compound(var fields) = old, case .compound(let new) = fresh else { return fresh }
                for (key, item) in new {
                    fields[key] = fields[key].map { merge($0, item) } ?? item
                }
                return .compound(fields)
            }
            guard case .compound(var fields) = merge(root, generated) else { throw WorldError.invalid("Invalid Bedrock root") }
            fields["structure_world_origin"] = root["structure_world_origin"]
            _ = try BedrockDocument(.compound(fields))
            return .compound(fields)
        }
        if container == .alpha {
            guard format == .schematic else {
                throw WorldError.invalid(
                    "This edit preserves the legacy format. Choose .schematic; use batch convert to review a separate format conversion and its losses")
            }
            guard case .compound(var fields) = root, case .compound(let fresh) = try LegacySchematic.root(value) else {
                throw WorldError.invalid("Invalid legacy structure root")
            }
            fields["AddBlocks"] = fresh["AddBlocks"]
            fields.merge(fresh) { _, new in new }
            if root["BlockIDs"] != nil || root["SchematicaMapping"] != nil {
                let restored = try LegacySchematic.read(.compound(fields))
                guard restored.hasSameBlocks(as: value)
                else { throw WorldError.invalid("Legacy registry remapping prevents an exact Save; preserve the source and resolve its registry first") }
            }
            return .compound(fields)
        }
        if container == .litematic {
            guard format == .litematic else {
                throw WorldError.invalid("Export preserves Litematic regions and metadata; choose .litematic")
            }
            return try LitematicFormat.updating(
                root, with: value, region: region,
                offset: SIMD3(
                    (extent?.lower.x ?? bounds.lower.x) - layoutOrigin.x, (extent?.lower.y ?? bounds.lower.y) - layoutOrigin.y,
                    (extent?.lower.z ?? bounds.lower.z) - layoutOrigin.z), layout: litematicLayout)
        }
        let originalSponge = container.isSponge
        let destinations: [StructureFileFormat] = originalSponge ? [.schem, .snbt] : [.nbt, .snbt]
        guard destinations.contains(format) else {
            throw WorldError.invalid(
                "This edit preserves its container; choose \(destinations.map { "." + $0.rawValue }.joined(separator: " or ")). Use convert to change formats")
        }
        let generated = try StructureFormat.root(value, spongeVersion: originalSponge ? container.content(root)["Version"]?.integer : nil)
        func merge(_ old: NBT, _ new: NBT) -> NBT {
            guard case .compound(var fields) = old, case .compound(let replacements) = new else { return new }
            fields.merge(replacements) { _, new in new }
            return .compound(fields)
        }
        var output: NBT
        if originalSponge {
            let original = container.content(root)
            let offset = bounds.lower - (extent?.lower ?? bounds.lower)
            let fresh = try SpongeRecordWrite.preserving(
                generated["Schematic"] ?? generated, from: original, offset: offset.vector)
            var merged = merge(
                try SpongeBiomeWrite.reframed(original, from: clipboard.size, to: value.size, offset: SIMD3(offset.x, offset.y, offset.z)), fresh)
            if case .compound(var fields) = merged, let blocks = original["Blocks"], let updated = fresh["Blocks"] {
                fields["Blocks"] = merge(blocks, updated)
                merged = .compound(fields)
            }
            if case .compound(var fields) = merged {
                fields["Offset"] = original["Offset"] ?? fields["Offset"]
                merged = .compound(fields)
            }
            if case .compound(var fields) = root, container == .wrappedSponge {
                fields["Schematic"] = merged
                output = .compound(fields)
            } else {
                output = merged
            }
        } else {
            output = merge(root, generated)
            var originalBlocks: [String: NBT] = [:]
            let records =
                blocks.map { stored in
                    (0..<stored.count).filter { root["palettes"] != nil || stored.extras[$0] != nil }.map(stored.record)
                } ?? (root["blocks"]?.items ?? [])
            let low = extent?.lower ?? bounds.lower
            let offset = bounds.lower - low
            for block in records {
                let p = block["pos"]?.items.compactMap(\.integer) ?? []
                guard p.count == 3 else { throw WorldError.invalid("Invalid original block record") }
                originalBlocks[zip(p, [offset.x, offset.y, offset.z]).map { String($0 + $1) }.joined(separator: ",")] = block
            }
            if case .compound(var fields) = output {
                let generatedBlocks = generated["blocks"]?.items ?? []
                let emptyType: UInt8
                if let blocks {
                    emptyType = blocks.emptyListType
                } else if case .list(let type, _)? = root["blocks"] {
                    emptyType = type
                } else {
                    emptyType = 10
                }
                fields["blocks"] = .list(
                    type: generatedBlocks.isEmpty ? emptyType : 10,
                    generatedBlocks.map { block in
                        let key = block["pos"]?.items.compactMap(\.integer).map(String.init).joined(separator: ",") ?? ""
                        guard case .compound(var old)? = originalBlocks[key] else { return block }
                        old["nbt"] = nil
                        return merge(.compound(old), block)
                    })
                output = .compound(fields)
            }
            output = try JavaPaletteWrite.preservingVariants(output, original: root, originalBlocks: originalBlocks, paletteIndex: paletteIndex, offset: offset)
            output = try JavaEntityRecords.preserving(output, from: root, offset: offset.vector)
        }
        return output
    }
}
