import Minecraft
import Formats
import WorldModel
import Foundation

package struct ConversionResult: Codable, Sendable {
    package let warnings: [String]
    package let output: String
    package init(warnings: [String], output: String) {
        self.warnings = warnings
        self.output = output
    }
}

package enum StructureConversion {
    package static func convert(_ input: URL,to output: URL,strict: Bool = true,sourceDataVersion: Int? = nil,targetDataVersion: Int? = nil,region: String? = nil,paletteIndex: Int = 0) throws -> ConversionResult {
        guard targetDataVersion == nil || targetDataVersion == MinecraftTarget.dataVersion else { throw WorldError.invalid("Version upgrade currently targets Java \(MinecraftTarget.name) (DataVersion \(MinecraftTarget.dataVersion))") }
        guard input.resolvingSymlinksInPath().standardizedFileURL != output.resolvingSymlinksInPath().standardizedFileURL else { throw WorldError.invalid("Conversion needs a separate destination") }
        guard StructureFormat.extensions.contains(output.pathExtension.lowercased()) else { throw WorldError.invalid("Unsupported structure destination") }
        guard try input.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= 64 << 20 else { throw WorldError.invalid("Structure exceeds 64 MiB") }
        let bytes = try Data(contentsOf: input)
        let (root,blocks) = try StructureFormat.load(bytes,text: input.pathExtension.lowercased() == "snbt",bedrock: input.pathExtension.lowercased() == "mcstructure")
        if root["format_version"] != nil {
            let source = try BedrockDocument(root)
            if output.pathExtension.lowercased() == "mcstructure" {
                try StructureFormat.writeRoot(root,to: output)
                return ConversionResult(warnings: [],output: output.path)
            }
            guard !strict || source.warnings.isEmpty else { throw WorldError.invalid("Strict conversion refused: "+source.warnings.joined(separator: "; ")) }
            try StructureFormat.write(source.clipboard(allowLoss: !strict),to: output)
            return ConversionResult(warnings: source.warnings,output: output.path)
        }
        let sponge = root["Schematic"] ?? root,isSponge = sponge["Version"] != nil && root["Regions"] == nil
        let native = root["Materials"] != nil ? false : root["Regions"] != nil ? output.pathExtension.lowercased() == "litematic" : isSponge ? output.pathExtension.lowercased() == "schem" : ["nbt","snbt"].contains(output.pathExtension.lowercased())
        if native,region == nil,paletteIndex == 0,targetDataVersion == nil {
            if root["Regions"] != nil { _ = try LitematicFormat.regions(root) }
            else { _ = try StructureFormat.read(root,blocks: blocks,sourceDataVersion: sourceDataVersion ?? (isSponge && sponge["Version"]?.integer == 1 && sponge["DataVersion"] == nil ? 1 : nil)) }
            try StructureFormat.writeRoot(StructureFormat.fullRoot(root,blocks: blocks),to: output)
            return ConversionResult(warnings: [],output: output.path)
        }
        var value = try StructureFormat.read(root,blocks: blocks,sourceDataVersion: sourceDataVersion,region: region,paletteIndex: paletteIndex)
        var warnings = StructureConversionLoss.recordWarnings(root,blocks: blocks)
        if targetDataVersion != nil || output.pathExtension.lowercased() == "mcstructure",value.dataVersion != MinecraftTarget.dataVersion {
            let upgraded = try JavaTranslation.upgrade(value,strict: strict)
            value = upgraded.value; warnings += upgraded.warnings
        }
        if root["Materials"] != nil { warnings.append("Legacy numeric blocks are normalized to Java 1.21; legacy metadata and origin are omitted") }
        if root["Regions"] != nil { warnings.append("Litematic region layout, signed origin, ticks and metadata are normalized") }
        if isSponge {
            if sponge["Offset"] != nil { warnings.append("Sponge offset is normalized to zero") }
            if sponge["Metadata"] != nil || sponge["Biomes"] != nil || sponge["BiomeData"] != nil { warnings.append("Sponge metadata and biomes are not carried by the destination") }
        }
        if root["palettes"] != nil { warnings.append("Only alternate palette \(paletteIndex) is exported") }
        let known: Set<String> = ["DataVersion","size","palette","palettes","blocks","entities"]
        if !isSponge,root["Regions"] == nil,case .compound(let fields) = root {
            let extra = Set(fields.keys).subtracting(known)
            if !extra.isEmpty { warnings.append("Document fields are omitted: "+extra.sorted().joined(separator: ", ")) }
        }
        let bedrock = output.pathExtension.lowercased() == "mcstructure"
        if bedrock,!value.objects.isEmpty { warnings.append("Java block entity schemas require conversion; original typed NBT is retained in StructuraJavaNBT") }
        if bedrock,value.entities?.isEmpty == false { warnings.append("Java creatures are omitted from Bedrock output") }
        guard !strict || warnings.isEmpty else { throw WorldError.invalid("Strict conversion refused: "+warnings.joined(separator: "; ")) }
        if bedrock {
            let generated = try BedrockDocument.root(value,allowLoss: !strict)
            for warning in try BedrockDocument(generated).warnings where !warnings.contains(warning) { warnings.append(warning) }
            try StructureFormat.writeRoot(generated,to: output)
        }
        else { try StructureFormat.write(value,to: output) }
        return ConversionResult(warnings: warnings,output: output.path)
    }
}
