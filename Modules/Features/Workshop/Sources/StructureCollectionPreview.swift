import Assets
import FileIO
import Formats
import Foundation
import Meshing
import WorldFiles
import WorldModel

package struct CollectionThumbnail: Sendable {
    package let id = UUID()
    package let image: RasterImage?
    package let size: SIMD3<Int>?
    package let sourceDataVersion: Int?
    package let note: String
    package let issue: String?
    package var message: String {
        guard let issue else { return note }
        return note.isEmpty ? issue : note + "\n" + issue
    }

    package init(image: RasterImage?, size: SIMD3<Int>?, sourceDataVersion: Int? = nil, note: String = "", issue: String? = nil) {
        self.image = image
        self.size = size
        self.sourceDataVersion = sourceDataVersion
        self.note = note
        self.issue = issue
    }
}

package enum StructureCollectionPreview {
    package static let fileLimit = 8 << 20
    package static let decodedLimit = 32 << 20
    package static let cellLimit = 1 << 20
    package static let sectionLimit = 1024
    package static let occupiedLimit = 65_536
    package static let entityLimit = 64
    package static let blockEntityLimit = 256
    package static let faceLimit = 32_768
    package static let side = 128

    package static func render(_ entry: CollectionEntry, _ materials: MaterialLibrary, _ check: @Sendable () throws -> Void) throws -> CollectionThumbnail {
        try check()
        if entry.savedCopy?.legacy == true {
            return CollectionThumbnail(image: nil, size: nil, note: "Open or Paste this saved copy to inspect its legacy data.")
        }
        let data = try BoundedFile.read(
            entry.file, limit: fileLimit, reason: "Preview is limited to 8 MiB files. Open the structure to inspect it.", check: check)
        try check()
        if entry.savedCopy != nil {
            let record = try FragmentLibrary.decode(data)
            return try thumbnail(
                record.clipboard, materials: materials, sourceVersion: record.clipboard.dataVersion > 0 ? record.clipboard.dataVersion : nil, check: check)
        }
        let payload = entry.format != "snbt" && data.starts(with: [0x1f, 0x8b]) ? try Inflater.decode(data, limit: decodedLimit) : data
        guard payload.count <= decodedLimit else { throw WorldError.invalid("Preview exceeds 32 MiB decoded data. Open the structure to inspect it.") }
        let root: NBT
        let blocks: StructureBlocks?
        if entry.format == "snbt" {
            guard let text = String(data: payload, encoding: .utf8) else { throw WorldError.invalid("SNBT must use UTF-8") }
            root = try SNBT.decode(text)
            blocks = nil
        } else {
            var reader = NBTReader(payload, littleEndian: entry.format == "mcstructure")
            if entry.format == "mcstructure" {
                root = try reader.read()
                blocks = nil
            } else {
                (root, blocks) = try reader.readStructure()
            }
        }
        try check()
        let dimensions = try dimensions(root)
        guard try StructureFormat.volume(dimensions) <= cellLimit else {
            throw WorldError.invalid("Preview exceeds 1,048,576 cells. Open the structure to inspect it.")
        }
        let sx = (dimensions.x + 15) / 16
        let sy = (dimensions.y + 15) / 16
        let sz = (dimensions.z + 15) / 16
        guard sx <= sectionLimit / sy / sz else { throw WorldError.invalid("Preview spans too many sections. Open the structure to inspect it.") }
        let value = try StructureFormat.read(root, blocks: blocks)
        let declared =
            root["format_version"] != nil
            ? nil : (root["Regions"] != nil ? root["MinecraftDataVersion"]?.integer : (root["Schematic"] ?? root)["DataVersion"]?.integer)
        let sourceVersion = declared.flatMap { $0 > 0 ? $0 : nil }
        let paletteCount = root["palettes"]?.items.count ?? 0
        let note = paletteCount > 1 ? "First of \(paletteCount) palettes" : ""
        return try thumbnail(value, materials: materials, sourceVersion: sourceVersion, note: note, check: check)
    }

    private static func thumbnail(
        _ value: BlockClipboard, materials: MaterialLibrary, sourceVersion: Int?, note: String = "", check: @Sendable () throws -> Void
    ) throws -> CollectionThumbnail {
        try value.validate()
        guard try StructureFormat.volume(value.size) <= cellLimit else {
            throw WorldError.invalid("Preview exceeds 1,048,576 cells. Open or Paste to inspect it.")
        }
        let sx = (value.size.x + 15) / 16
        let sy = (value.size.y + 15) / 16
        let sz = (value.size.z + 15) / 16
        guard sx <= sectionLimit / sy / sz else { throw WorldError.invalid("Preview spans too many sections. Open or Paste to inspect it.") }
        guard value.objects.count <= blockEntityLimit else { throw WorldError.invalid("Preview exceeds 256 block entities. Open the structure to inspect it.") }
        var entities = value.entities ?? []
        var entityCount = 0
        while let entity = entities.popLast() {
            try check()
            entityCount += 1
            guard entityCount <= entityLimit else { throw WorldError.invalid("Preview exceeds 64 entities. Open the structure to inspect it.") }
            let passengers = entity["Passengers"]?.items ?? []
            guard passengers.count <= entityLimit - entityCount else {
                throw WorldError.invalid("Preview exceeds 64 entities. Open the structure to inspect it.")
            }
            entities += passengers
            if let riding = entity["Riding"] { entities.append(riding) }
        }
        var occupied = 0
        for (i, index) in value.indices.enumerated() {
            if i & 4095 == 0 { try check() }
            if index != BlockClipboard.omitted, !value.palette[Int(index)].isAir { occupied += 1 }
            guard occupied <= occupiedLimit else { throw WorldError.invalid("Preview exceeds 65,536 occupied blocks. Open the structure to inspect it.") }
        }
        let mesh = try SurfaceMesh.build(value, materials: materials, maximumFaces: faceLimit, check: check)
        try check()
        let image = try OrthographicRaster.thumbnail(mesh, materials: materials, side: side)
        try check()
        let notes = [note, mesh.faces.isEmpty ? "No visible geometry" : ""].filter { !$0.isEmpty }
        return CollectionThumbnail(
            image: image, size: value.size, sourceDataVersion: sourceVersion, note: notes.joined(separator: " · "),
            issue: mesh.limitations.isEmpty ? nil : mesh.limitations.joined(separator: "\n"))
    }

    private static func dimensions(_ root: NBT) throws -> SIMD3<Int> {
        if root["Regions"] != nil {
            let regions = try LitematicFormat.regions(root)
            let low = regions.reduce(regions[0].minimum) { a, r in SIMD3(min(a.x, r.minimum.x), min(a.y, r.minimum.y), min(a.z, r.minimum.z)) }
            var high = low
            for region in regions {
                var end = SIMD3<Int>.zero
                for axis in 0..<3 {
                    let sum = region.minimum[axis].addingReportingOverflow(region.size[axis])
                    guard !sum.overflow else { throw WorldError.invalid("Litematic coordinates exceed the preview limit") }
                    end[axis] = sum.partialValue
                }
                high = SIMD3(max(high.x, end.x), max(high.y, end.y), max(high.z, end.z))
            }
            var size = SIMD3<Int>.zero
            for axis in 0..<3 {
                let difference = high[axis].subtractingReportingOverflow(low[axis])
                guard !difference.overflow else { throw WorldError.invalid("Litematic extent exceeds the preview limit") }
                size[axis] = difference.partialValue
            }
            return size
        }
        if let size = root["size"]?.items.compactMap(\.integer), size.count == 3 { return SIMD3(size[0], size[1], size[2]) }
        let schematic = root["Schematic"] ?? root
        if let x = schematic["Width"]?.integer, let y = schematic["Height"]?.integer, let z = schematic["Length"]?.integer {
            return SIMD3(x & 65535, y & 65535, z & 65535)
        }
        throw WorldError.invalid("Unsupported structure header")
    }
}
