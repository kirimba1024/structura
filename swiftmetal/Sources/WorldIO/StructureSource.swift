import Foundation
import CryptoKit

struct StructureSource: Sendable {
    let file: URL
    let digest: Data
    let root: NBT
    let clipboard: BlockClipboard
    let bounds: BlockSelection
    let columns: [ColumnAddress: ChunkColumn]

    init(file: URL) throws {
        guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= 64 << 20 else { throw WorldError.invalid("Structure file exceeds 64 MiB") }
        let bytes = try Data(contentsOf: file)
        guard bytes.count <= 64 << 20 else { throw WorldError.invalid("Structure file exceeds 64 MiB") }
        self.file = file; digest = Data(SHA256.hash(data: bytes))
        root = try StructureFormat.decode(bytes,text: file.pathExtension.lowercased() == "snbt")
        clipboard = try StructureFormat.read(root)
        let origin = BlockPosition(x: 0,y: clipboard.size.y > 320 ? -64 : 0,z: 0)
        bounds = clipboard.selection(at: origin)
        try bounds.validateEdit()
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in bounds.columns {
            var sections: [Int: SectionPage] = [:]
            for sy in bounds.lower.section...bounds.upper.section {
                var palette: [BlockState] = [], lookup: [BlockState: UInt16] = [:], indices: [UInt16] = []
                for y in 0..<16 { for z in 0..<16 { for x in 0..<16 {
                    let p = BlockPosition(x: address.x*16+x,y: sy*16+y,z: address.z*16+z)
                    let local = BlockPosition(x: p.x-origin.x,y: p.y-origin.y,z: p.z-origin.z)
                    let state = bounds.contains(p) ? clipboard.state(local) ?? .omitted : BlockFill.air
                    if lookup[state] == nil { lookup[state] = UInt16(palette.count); palette.append(state) }
                    indices.append(lookup[state]!)
                } } }
                sections[sy] = SectionPage(y: sy,palette: palette,indices: indices)
            }
            let objects = clipboard.objects.map { o in o.moved(to: BlockPosition(x: o.position.x+origin.x,y: o.position.y+origin.y,z: o.position.z+origin.z)) }.filter { $0.position.column == address }
            columns[address] = ChunkColumn(address: address,dataVersion: clipboard.dataVersion,sections: sections,sourceBytes: 0,fingerprint: 0,blockEntities: objects)
        }
        self.columns = columns
    }

    var location: WorldLocation {
        let center = (bounds.lower.vector+bounds.upper.vector)/2
        let distance = Double(max(clipboard.size.x,clipboard.size.y,clipboard.size.z))+12
        return WorldLocation(position: center+SIMD3(distance*0.65,distance*0.65,distance*0.65),yaw: 135,pitch: 35,name: file.lastPathComponent)
    }

    func source(_ address: ColumnAddress) -> ChunkSource? {
        guard columns[address] != nil else { return nil }
        return ChunkSource(compression: 0,payload: digest+Data("\(address.x),\(address.z)".utf8))
    }

    func saveCopy(_ value: BlockClipboard,to destination: URL) throws {
        guard destination.standardizedFileURL.resolvingSymlinksInPath() != file.standardizedFileURL.resolvingSymlinksInPath() else { throw WorldError.invalid("Choose a new file for Save as; the original structure and its draft stay separate") }
        guard value.size == clipboard.size else { throw WorldError.invalid("Structure dimensions changed unexpectedly") }
        guard Data(SHA256.hash(data: try Data(contentsOf: file))) == digest else { throw WorldError.invalid("The source structure changed outside Structura; reopen it before saving") }
        let originalSponge = (root["Schematic"] ?? root)["Version"] != nil
        guard destination.pathExtension.lowercased() == "snbt" || originalSponge == (destination.pathExtension.lowercased() == "schem") else {
            throw WorldError.invalid("Save as preserves the original format. Use Copy and Export to convert selected blocks")
        }
        let generated = try StructureFormat.root(value,spongeVersion: originalSponge ? (root["Schematic"] ?? root)["Version"]?.integer : nil)
        func merge(_ old: NBT,_ new: NBT) -> NBT {
            guard case .compound(var fields) = old,case .compound(let replacements) = new else { return new }
            fields.merge(replacements) { _,new in new }; return .compound(fields)
        }
        var output: NBT
        if originalSponge {
            let original = root["Schematic"] ?? root, fresh = generated["Schematic"] ?? generated
            var merged = merge(original,fresh)
            if case .compound(var fields) = merged,let blocks = original["Blocks"],let updated = fresh["Blocks"] {
                fields["Blocks"] = merge(blocks,updated); merged = .compound(fields)
            }
            if case .compound(var fields) = merged {
                fields["Offset"] = original["Offset"] ?? fields["Offset"]; merged = .compound(fields)
            }
            if case .compound(var fields) = root,root["Schematic"] != nil { fields["Schematic"] = merged; output = .compound(fields) }
            else { output = merged }
        } else {
            guard root["palettes"] == nil else { throw WorldError.invalid("Alternate palettes need an explicit palette selection before Save as") }
            output = merge(root,generated)
            var originalBlocks: [String: NBT] = [:]
            for block in root["blocks"]?.items ?? [] {
                originalBlocks[block["pos"]?.items.compactMap(\.integer).map(String.init).joined(separator: ",") ?? ""] = block
            }
            if case .compound(var fields) = output {
                fields["blocks"] = .list(type: 10,(generated["blocks"]?.items ?? []).map { block in
                    let key = block["pos"]?.items.compactMap(\.integer).map(String.init).joined(separator: ",") ?? ""
                    guard case .compound(var old)? = originalBlocks[key] else { return block }
                    old["nbt"] = nil
                    return merge(.compound(old),block)
                }); output = .compound(fields)
            }
        }
        try StructureFormat.writeRoot(output,to: destination)
    }
}
