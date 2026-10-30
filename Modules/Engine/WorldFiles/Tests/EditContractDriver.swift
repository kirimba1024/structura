import Document
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel

final class EditContractDriver {
    private let world: URL
    private let domain: ContractBox
    private(set) var document: WorldDocument

    init(domain: ContractBox) throws {
        self.domain = domain
        world = try makeTestWorld()
        var columns: [ColumnAddress: Data] = [:]
        let lower = BlockPosition(x: domain.origin.x, y: domain.origin.y, z: domain.origin.z)
        let upper = lower + SIMD3(domain.size.x - 1, domain.size.y - 1, domain.size.z - 1)
        for address in BlockSelection(lower, upper).columns {
            let sections: [NBT] = (lower.section...upper.section).map { y in
                .compound([
                    "Y": .byte(Int8(y)),
                    "block_states": .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:air")])])]),
                    "biomes": .compound(["palette": .list(type: 8, [.string("minecraft:plains")])]),
                ])
            }
            columns[address] = try NBTWriter.encode(
                .compound([
                    "DataVersion": .int(3955), "xPos": .int(Int32(address.x)), "zPos": .int(Int32(address.z)),
                    "Status": .string("minecraft:full"), "sections": .list(type: 10, sections), "block_entities": .list(type: 10, []),
                ]))
        }
        try AnvilWriter.write(columns, to: world.appendingPathComponent("region"))
        let backing = DocumentPersistence.world(world)
        document = WorldDocument(world: world, persistence: backing) { try backing.source($0) }
    }

    func perform(_ action: ContractAction) async throws {
        switch action {
        case .fill(let box, let state):
            _ = try await document.fill(selection(box), with: BlockState(identifier: state), id: UUID())
        case .replace(let box, let from, let to):
            _ = try await document.edit(
                [
                    RegionEdit(
                        selection: selection(box), state: BlockState(identifier: to),
                        matching: BlockState(identifier: from))
                ], label: "Replace", id: UUID())
        case .paste(let box, let to), .move(let box, let to), .rotate(let box, let to):
            var value = try await document.readSelection(selection(box))
            if case .rotate = action { value = try value.transformed(BlockTransform(axis: .y, mirror: false)) }
            var edits: [RegionEdit] = []
            if case .move = action { edits.append(RegionEdit(selection: selection(box), state: .air)) }
            edits.append(RegionEdit(selection: value.selection(at: position(to)), state: .air, clipboard: value))
            _ = try await document.edit(edits, label: "Transfer", id: UUID())
        case .undo: _ = try await document.undo(id: UUID())
        case .redo: _ = try await document.redo(id: UUID())
        case .save: _ = try await document.save()
        case .reopen:
            let backing = DocumentPersistence.world(world)
            document = WorldDocument(world: world, persistence: backing) { try backing.source($0) }
        }
    }

    func observe() async throws -> ContractObservation {
        let captured = try await document.readSelection(selection(domain))
        let reader = AnvilReader(world: world)
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in selection(domain).columns { columns[address] = try reader.read(address) }
        var cells: [ContractCell: String] = [:]
        var disk: [ContractCell: String] = [:]
        for point in domain.cells {
            let local = BlockPosition(x: point.x - domain.origin.x, y: point.y - domain.origin.y, z: point.z - domain.origin.z)
            guard let state = captured.state(local) else { throw WorldError.invalid("Contract memory cell \(point) is unavailable") }
            cells[point] = state.identifier
            let p = position(point)
            guard let column = columns[p.column] else { throw WorldError.invalid("Contract disk cell \(point) is unavailable") }
            disk[point] = (column.sections[p.section]?.state(p.x & 15, p.y & 15, p.z & 15) ?? .air).identifier
        }
        let status = await document.status()
        return ContractObservation(cells: cells, disk: disk, canUndo: status.canUndo, canRedo: status.canRedo, dirty: status.isDirty)
    }

    func sourceFiles() throws -> [String: Data] {
        let entries = try FileManager.default.subpathsOfDirectory(atPath: world.path)
        var files: [String: Data] = [:]
        for name in entries {
            let file = world.appendingPathComponent(name)
            if try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                files[name] = try Data(contentsOf: file)
            }
        }
        return files
    }


    func remove() { try? FileManager.default.removeItem(at: world) }

    private func position(_ point: ContractCell) -> BlockPosition { .init(x: point.x, y: point.y, z: point.z) }
    private func selection(_ box: ContractBox) -> BlockSelection {
        BlockSelection(position(box.origin), .init(x: box.origin.x + box.size.x - 1, y: box.origin.y + box.size.y - 1, z: box.origin.z + box.size.z - 1))
    }
}
