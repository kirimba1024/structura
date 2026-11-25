import FileIO
import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

package struct ConversionResult: Codable, Sendable {
    package let warnings: [String]
    package let output: String
    package init(warnings: [String], output: String) {
        self.warnings = warnings
        self.output = output
    }
}

package enum StructureConversion {
    package static func convert(
        _ input: URL, to output: URL, strict: Bool = true, sourceDataVersion: Int? = nil, targetDataVersion: Int? = nil, region: String? = nil,
        paletteIndex: Int? = nil, publication: DurableFile.Publication = .replace
    ) throws -> ConversionResult {
        guard targetDataVersion == nil || targetDataVersion == MinecraftTarget.dataVersion else {
            throw WorldError.invalid("Version upgrade currently targets Java \(MinecraftTarget.name) (DataVersion \(MinecraftTarget.dataVersion))")
        }
        guard input.resolvingSymlinksInPath().standardizedFileURL != output.resolvingSymlinksInPath().standardizedFileURL else {
            throw WorldError.invalid("Conversion needs a separate destination")
        }
        guard let destination = StructureFileFormat(fileExtension: output.pathExtension) else { throw WorldError.invalid("Unsupported structure destination") }
        let bytes = try BoundedFile.read(input, limit: IOLimits.structureBytes, reason: "Structure exceeds 64 MiB")
        let (root, blocks) = try StructureFormat.load(bytes, format: StructureFileFormat(fileExtension: input.pathExtension) ?? .nbt)
        let container = try StructureContainer.detect(root)
        try StructureFormat.validateSelection(root, region: region, paletteIndex: paletteIndex)
        let textOutput = destination == .snbt
        if container == .bedrock {
            let source = try BedrockDocument(root)
            if destination == .mcstructure {
                try StructureFormat.writeRoot(root, to: output, publication: publication)
                return ConversionResult(warnings: [], output: output.path)
            }
            let value = try source.clipboard(allowLoss: !strict).withEntityScope(StructureReferenceScope.read(root))
            let textRoot = textOutput ? try StructureFormat.root(value, spongeVersion: nil) : nil
            let warnings = source.warnings + (textRoot.map(StructureConversionLoss.textWarnings) ?? [])
            guard !strict || warnings.isEmpty else { throw WorldError.invalid("Strict conversion refused: " + warnings.joined(separator: "; ")) }
            if let textRoot {
                try StructureFormat.writeRoot(textRoot, to: output, publication: publication)
            } else {
                try StructureFormat.write(value, to: output, publication: publication)
            }
            return ConversionResult(warnings: warnings, output: output.path)
        }
        let sponge = container.content(root)
        let isSponge = container.isSponge
        let native: Bool
        if container == .alpha {
            native = false
        } else if container == .litematic {
            native = destination == .litematic
        } else if isSponge {
            native = destination == .schem
        } else {
            native = destination == .nbt || destination == .snbt
        }
        if native, region == nil, paletteIndex == nil, targetDataVersion == nil {
            if container == .litematic {
                for region in try LitematicFormat.regions(root) {
                    try Task.checkCancellation()
                    _ = try LitematicFormat.read(root, region: region.name)
                }
            } else {
                let value = try StructureFormat.read(
                    root, blocks: blocks,
                    sourceDataVersion: sourceDataVersion ?? (isSponge && sponge["Version"]?.integer == 1 && sponge["DataVersion"] == nil ? 1 : nil))
                try LegacyBlockContext.validateGameOutput(value)
            }
            if textOutput {
                let fullRoot = StructureFormat.fullRoot(root, blocks: blocks)
                let warnings = StructureConversionLoss.textWarnings(fullRoot)
                guard !strict || warnings.isEmpty else { throw WorldError.invalid("Strict conversion refused: " + warnings.joined(separator: "; ")) }
                try StructureFormat.writeRoot(fullRoot, to: output, publication: publication)
                return ConversionResult(warnings: warnings, output: output.path)
            }
            try StructureFormat.writeRoot(root, blocks: blocks, to: output, publication: publication)
            return ConversionResult(warnings: [], output: output.path)
        }
        var value = try StructureFormat.read(root, blocks: blocks, sourceDataVersion: sourceDataVersion, region: region, paletteIndex: paletteIndex ?? 0)
        try LegacyBlockContext.validateGameOutput(value)
        var warnings =
            StructureConversionLoss.warnings(root, container: container, blocks: blocks, paletteIndex: paletteIndex ?? 0)
            + LegacyBlockContext.warnings(root, value: value)
        if targetDataVersion != nil || destination == .mcstructure, value.dataVersion != MinecraftTarget.dataVersion {
            let upgraded = try JavaTranslation.upgrade(value, strict: strict)
            value = upgraded.value
            warnings += upgraded.warnings
        }
        let bedrock = destination == .mcstructure
        if bedrock, !value.objects.isEmpty {
            warnings.append("Java block entity schemas require conversion; original typed NBT is retained in StructuraJavaNBT")
        }
        if bedrock, value.entities?.isEmpty == false { warnings.append("Java creatures are omitted from Bedrock output") }
        let textRoot = textOutput ? try StructureFormat.root(value, spongeVersion: nil) : nil
        warnings += textRoot.map(StructureConversionLoss.textWarnings) ?? []
        guard !strict || warnings.isEmpty else { throw WorldError.invalid("Strict conversion refused: " + warnings.joined(separator: "; ")) }
        if bedrock {
            let generated = try BedrockDocument.root(value, allowLoss: !strict)
            for warning in try BedrockDocument(generated).warnings where !warnings.contains(warning) { warnings.append(warning) }
            try StructureFormat.writeRoot(generated, to: output, publication: publication)
        } else if let textRoot {
            try StructureFormat.writeRoot(textRoot, to: output, publication: publication)
        } else {
            try StructureFormat.write(value, to: output, publication: publication)
        }
        return ConversionResult(warnings: warnings, output: output.path)
    }
}
