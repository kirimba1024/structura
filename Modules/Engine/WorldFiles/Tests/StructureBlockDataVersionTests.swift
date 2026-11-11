import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document

final class StructureBlockDataVersionTests: XCTestCase {
    func testUnverifiedAndVerifiedStructuresKeepExplicitDataThroughPreviewUndoSaveAndReopen() async throws {
        let stone = try BlockCatalog.resolve("stone")
        let chest = try BlockCatalog.resolve("chest")
        let turned = try BlockCatalog.resolve("chest[facing=east]")
        let sign = try BlockCatalog.resolve("oak_sign")
        let foreign: NBT = .compound(["long": .long(9_007_199_254_740_993), "short": .short(-7), "empty": .list(type: 4, [])])
        let data: NBT = .compound([
            "id": .string("minecraft:chest"), "x": .int(0), "y": .int(0), "z": .int(0),
            "Items": .list(type: 10, [.compound(["Slot": .byte(3), "id": .string("minecraft:diamond"), "Count": .byte(7)])]), "test:typed": foreign,
        ])
        for version in [3465, 3839, 3953, 3955] {
            for format in ["nbt", "schem", "litematic"] {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: folder) }
                let file = folder.appendingPathComponent("structure." + format)
                let clipboard = BlockClipboard(
                    dataVersion: version, size: SIMD3(17, 1, 1), palette: [stone, chest],
                    indices: [1] + Array(repeating: 0, count: 16), objects: [BlockEntity(position: .zero, data: data)])
                try StructureFormat.write(clipboard, to: file)
                let root = try StructureFormat.decode(Data(contentsOf: file), format: .nbt)
                guard case .compound(var fields) = root else { return XCTFail("Missing structure root") }
                fields["test:typed"] = foreign
                try StructureFormat.writeRoot(.compound(fields), to: file)
                let source = try StructureSource(file: file)
                let backing = DocumentPersistence.structure(source)
                let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
                let points = [BlockPosition.zero, .init(x: 15, y: 0, z: 0), .init(x: 16, y: 0, z: 0)]
                let states = [turned, chest, sign]
                let edits = zip(points, states).map { point, state in
                    RegionEdit(selection: BlockSelection(point, point), state: state, cells: [point])
                }
                let before = try Data(contentsOf: file)
                let prepared = try await document.prepareEdit(edits, label: "Structure block data", context: Set(points.map(\.column)))
                XCTAssertEqual(prepared.edit.command.changedBlocks, 3)
                XCTAssertEqual(try Data(contentsOf: file), before)
                let previewObjects = prepared.after.values.flatMap(\.blockEntities)
                XCTAssertEqual(previewObjects.first { $0.position == .zero }?.data, data)
                XCTAssertEqual(previewObjects.count, version == 3955 ? 3 : 1)
                _ = try await document.apply(prepared.edit, id: UUID())
                let history = await document.history()
                XCTAssertEqual(history.entries.count, 1)
                XCTAssertEqual(try Data(contentsOf: file), before)
                for phase in 0..<3 {
                    if phase == 1 { _ = try await document.undo(id: UUID()) }
                    if phase == 2 { _ = try await document.redo(id: UUID()) }
                    _ = try await document.save()
                    let reopened = try StructureSource(file: file)
                    let value = reopened.clipboard
                    XCTAssertEqual(value.dataVersion, version)
                    XCTAssertEqual(reopened.root["test:typed"], foreign)
                    XCTAssertEqual(value.state(.zero), phase == 1 ? chest : turned)
                    for i in 1...2 { XCTAssertEqual(value.state(points[i]), phase == 1 ? stone : states[i]) }
                    XCTAssertEqual(value.objects.first { $0.position == .zero }?.data, data)
                    XCTAssertEqual(value.objects.count, phase == 1 || version != 3955 ? 1 : 3)
                    if version == 3955, phase != 1 {
                        XCTAssertEqual(value.objects.first { $0.position == points[1] }?.data["id"], .string("minecraft:chest"))
                        XCTAssertEqual(value.objects.first { $0.position == points[2] }?.data["id"], .string("minecraft:sign"))
                    }
                }
            }
        }
    }

    func testUnverifiedWorldDefaultsLeaveFilesHistoryAndAllColumnsUntouched() async throws {
        for version in [3465, 3839, 3953] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let document = fixture.document()
            let region = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let before = try Data(contentsOf: region)
            let first = BlockPosition(x: 15, y: 32, z: 3)
            let second = BlockPosition(x: 16, y: 32, z: 3)
            let edits = [
                RegionEdit(selection: BlockSelection(first, first), state: try BlockCatalog.resolve("stone")),
                RegionEdit(selection: BlockSelection(second, second), state: try BlockCatalog.resolve("chest")),
            ]
            do {
                _ = try await document.prepareEdit(edits, label: "Refused world block data")
                XCTFail("Prepared unverified world block data")
            } catch { XCTAssertTrue(error.localizedDescription.contains("not verified"), error.localizedDescription) }
            let status = await document.status()
            XCTAssertEqual(status.revision, 0)
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            XCTAssertEqual(try Data(contentsOf: region), before)
            for point in [first, second] {
                let column = try await document.column(point.column)
                XCTAssertNil(column?.sections[point.section])
                XCTAssertNil(column?.blockEntities.first { $0.position == point })
            }
        }
    }
}
