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
        paletteIndex: Int = 0, publication: DurableFile.Publication = .replace
    ) throws -> ConversionResult {
        guard targetDataVersion == nil || targetDataVersion == MinecraftTarget.dataVersion else {
            throw WorldError.invalid("Version upgrade currently targets Java \(MinecraftTarget.name) (DataVersion \(MinecraftTarget.dataVersion))")
        }
        guard input.resolvingSymlinksInPath().standardizedFileURL != output.resolvingSymlinksInPath().standardizedFileURL else {
            throw WorldError.invalid("Conversion needs a separate destination")
        }
        guard StructureFormat.extensions.contains(output.pathExtension.lowercased()) else { throw WorldError.invalid("Unsupported structure destination") }
        let bytes = try BoundedFile.read(input, limit: IOLimits.structureBytes, reason: "Structure exceeds 64 MiB")
        let (root, blocks) = try StructureFormat.load(
            bytes, text: input.pathExtension.lowercased() == "snbt", bedrock: input.pathExtension.lowercased() == "mcstructure")
        let textOutput = output.pathExtension.lowercased() == "snbt"
        if root["format_version"] != nil {
            let source = try BedrockDocument(root)
            if output.pathExtension.lowercased() == "mcstructure" {
                try StructureFormat.writeRoot(root, to: output, publication: publication)
                return ConversionResult(warnings: [], output: output.path)
            }
            let value = try source.clipboard(allowLoss: !strict)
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
        let sponge = root["Schematic"] ?? root
        let isSponge = sponge["Version"] != nil && root["Regions"] == nil
        let native =
            root["Materials"] != nil
            ? false
            : root["Regions"] != nil
                ? output.pathExtension.lowercased() == "litematic"
                : isSponge ? output.pathExtension.lowercased() == "schem" : ["nbt", "snbt"].contains(output.pathExtension.lowercased())
        if native, region == nil, paletteIndex == 0, targetDataVersion == nil {
            if root["Regions"] != nil {
                _ = try LitematicFormat.regions(root)
            } else {
                let value = try StructureFormat.read(
                    root, blocks: blocks,
                    sourceDataVersion: sourceDataVersion ?? (isSponge && sponge["Version"]?.integer == 1 && sponge["DataVersion"] == nil ? 1 : nil))
                try LegacyBlockContext.validateGameOutput(value)
            }
            let fullRoot = StructureFormat.fullRoot(root, blocks: blocks)
            let warnings = textOutput ? StructureConversionLoss.textWarnings(fullRoot) : []
            guard !strict || warnings.isEmpty else { throw WorldError.invalid("Strict conversion refused: " + warnings.joined(separator: "; ")) }
            try StructureFormat.writeRoot(fullRoot, to: output, publication: publication)
            return ConversionResult(warnings: warnings, output: output.path)
        }
        var value = try StructureFormat.read(root, blocks: blocks, sourceDataVersion: sourceDataVersion, region: region, paletteIndex: paletteIndex)
        try LegacyBlockContext.validateGameOutput(value)
        var warnings = StructureConversionLoss.warnings(root, blocks: blocks, paletteIndex: paletteIndex) + LegacyBlockContext.warnings(root, value: value)
        if targetDataVersion != nil || output.pathExtension.lowercased() == "mcstructure", value.dataVersion != MinecraftTarget.dataVersion {
            let upgraded = try JavaTranslation.upgrade(value, strict: strict)
            value = upgraded.value
            warnings += upgraded.warnings
        }
        let bedrock = output.pathExtension.lowercased() == "mcstructure"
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
