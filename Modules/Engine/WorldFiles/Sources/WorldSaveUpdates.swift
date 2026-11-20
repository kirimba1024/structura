import Document
import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

enum WorldSaveUpdates {
    private struct Tick: Hashable {
        let point: BlockPosition
        let kind: String
    }
    static func prepare(
        reader: AnvilReader, pages: [ColumnAddress: [Int: PagePatch]], removed: Set<ColumnAddress>,
        changes: inout [ColumnAddress: Data], sources: inout [ColumnAddress: Data]
    ) throws {
        var relight = Set(removed.flatMap(\.neighbors))
        var fluids: [ColumnAddress: [Int: Data]] = [:]
        var lavaDelay: Int32?
        func delay(_ kind: String) throws -> Int32 {
            guard kind == "minecraft:lava" || kind == "minecraft:flowing_lava" else { return 5 }
            if let lavaDelay { return lavaDelay }
            let directory = try WorldDirectory(reader.world)
            let level = try WorldMetadata.read(directory.root.appendingPathComponent("level.dat"))
            let resolved = try WorldDimensionType.lavaTickDelay(directory, level: level)
            lavaDelay = resolved
            return resolved
        }
        func mark(_ point: BlockPosition) {
            fluids[point.column, default: [:]][point.section, default: Data(count: 512)][point.index >> 3] |= 1 << (point.index & 7)
        }
        for (address, sections) in pages where !sections.isEmpty {
            let original = try reader.read(address)
            var changed = false
            for (y, patch) in sections {
                try Task.checkCancellation()
                let before = original?.sections[y]
                for index in 0..<4096 {
                    let x = index & 15
                    let z = index >> 4 & 15
                    let ly = index >> 8
                    let after = patch.page.state(x, ly, z)
                    guard after != (before?.state(x, ly, z) ?? .air) else { continue }
                    changed = true
                    let point = BlockPosition(x: address.x * 16 + x, y: y * 16 + ly, z: address.z * 16 + z)
                    mark(point)
                    for direction in BlockDirection.allCases { mark(point + direction.vector) }
                }
            }
            if changed { relight.formUnion([address] + address.neighbors) }
        }
        for address in relight.union(fluids.keys).subtracting(removed).sorted() {
            try Task.checkCancellation()
            guard let payload = try changes[address] ?? reader.source(address).map(AnvilReader.payload) else { continue }
            var parser = NBTReader(payload)
            let root = try parser.read()
            guard case .compound(var fields) = root, let version = fields["DataVersion"]?.integer,
                JavaWriteSupport.worldVersions.contains(version), fields["Level"] == nil
            else { throw WorldError.invalid("Relighting and fluid updates need a supported neighbouring chunk at \(address.x), \(address.z)") }
            let originalFields = fields
            let column = try AnvilReader.column(root, address: address, sourceBytes: payload.count, fingerprint: 0)
            guard column.isFullyGenerated else { continue }
            if relight.contains(address) {
                fields["isLightOn"] = .byte(0)
                fields["sections"] = .list(
                    type: 10,
                    try (fields["sections"]?.items ?? []).map { value in
                        guard case .compound(var section) = value else { throw WorldError.invalid("Invalid section during relighting preparation") }
                        section["SkyLight"] = nil
                        section["BlockLight"] = nil
                        return .compound(section)
                    })
            }
            var additions: [NBT] = []
            let ticks = fields["fluid_ticks"]?.items ?? []
            let scheduled = Set(
                ticks.compactMap { tick -> Tick? in
                    guard let x = tick["x"]?.integer, let y = tick["y"]?.integer, let z = tick["z"]?.integer, let kind = tick["i"]?.text else { return nil }
                    return Tick(point: BlockPosition(x: x, y: y, z: z), kind: kind)
                })
            for y in (fluids[address] ?? [:]).keys.sorted() {
                let mask = fluids[address]![y]!
                guard let page = column.sections[y] else { continue }
                let kinds = page.palette.map(fluid)
                guard kinds.contains(where: { $0 != nil }) else { continue }
                for index in 0..<4096 where mask[index >> 3] & (1 << (index & 7)) != 0 {
                    guard let kind = kinds[Int(page.indices[index])] else { continue }
                    let point = BlockPosition(x: address.x * 16 + (index & 15), y: y * 16 + (index >> 8), z: address.z * 16 + (index >> 4 & 15))
                    guard !scheduled.contains(Tick(point: point, kind: kind)) else { continue }
                    additions.append(
                        .compound([
                            "i": .string(kind), "x": .int(Int32(point.x)), "y": .int(Int32(point.y)), "z": .int(Int32(point.z)),
                            "t": .int(try delay(kind)), "p": .int(0),
                        ]))
                }
            }
            if !additions.isEmpty {
                if let existing = fields["fluid_ticks"] {
                    guard case .list(let type, _) = existing, type == 10 || type == 0 && ticks.isEmpty else {
                        throw WorldError.invalid("Review malformed fluid ticks before saving neighbouring updates")
                    }
                }
                fields["fluid_ticks"] = .list(type: 10, ticks + additions)
            }
            guard fields != originalFields else { continue }
            if sources[address] == nil, let digest = try reader.documentDigest(address) { sources[address] = digest }
            changes[address] = try NBTWriter.encode(.compound(fields))
        }
    }

    private static func fluid(_ state: BlockState) -> String? {
        guard state.name.hasPrefix("minecraft:") else { return nil }
        switch FluidKind.of(state) {
        case 0: return nil
        case 2:
            let flowing = state.properties["level"].map { $0 != "0" } ?? false
            return flowing ? "minecraft:flowing_lava" : "minecraft:lava"
        default:
            return state.name == "minecraft:water" && state.properties["level"].map({ $0 != "0" }) == true ? "minecraft:flowing_water" : "minecraft:water"
        }
    }
}
