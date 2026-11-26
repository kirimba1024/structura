import CryptoKit
import Darwin
import Document
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class BlockVerificationTests: XCTestCase {
    func testSaveUndoRedoKeepsBlocksVersionAndTypedDataAcrossPaletteLayouts() async throws {
        let folder = try verificationFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for format in ["nbt", "schem", "litematic"] {
            let file = folder.appendingPathComponent("source." + format)
            try StructureFormat.write(verificationValue(side: 8), to: file)
            let source = try StructureSource(file: file)
            let backing = DocumentPersistence.structure(source)
            let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
            _ = try await document.fill(BlockSelection(.zero, .zero), with: .init(name: "minecraft:gold_block", properties: [:]), id: UUID())
            for phase in 0..<3 {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                let captured = try source.capture(await document.snapshot())
                _ = try await document.save()
                let saved = try StructureSource(file: file).clipboard
                XCTAssertTrue(captured.hasSameBlocks(as: saved))
                XCTAssertEqual(captured.size, saved.size)
                XCTAssertEqual(captured.dataVersion, saved.dataVersion)
                if format == "litematic" { XCTAssertNotEqual(captured.palette, saved.palette) }
                for index in captured.indices.indices {
                    let point = BlockPosition(x: index % 8, y: index / 64, z: index / 8 % 8)
                    XCTAssertEqual(captured.state(point), saved.state(point))
                }
                XCTAssertEqual(captured.objects, saved.objects)
                let difference = try EntityTree.difference(from: captured.entities ?? [], to: saved.entities ?? [])
                XCTAssertTrue(difference.added.isEmpty)
                XCTAssertTrue(difference.removed.isEmpty)
                XCTAssertEqual(saved.objects.first?.data["Foreign"], .long(9_007_199_254_740_993))
                XCTAssertEqual(saved.objects.first?.data["Empty"], .list(type: 4, []))
                let status = await document.status()
                XCTAssertFalse(status.isDirty)
            }
        }
    }

}

final class BlockVerificationMeasurementTests: XCTestCase {
    func testMeasureVerificationAfterRealCaptureEncodeAndRead() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STRUCTURA_BLOCK_VERIFY_MEASURE"] == "1", "Explicit block-verification measurement")
        let folder = try verificationFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var measurements: [[String: Any]] = []
        for format in ["nbt", "litematic"] {
            let file = folder.appendingPathComponent("source." + format)
            try StructureFormat.write(verificationValue(side: 32), to: file)
            let source = try StructureSource(file: file)
            let backing = DocumentPersistence.structure(source)
            let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
            _ = try await document.fill(BlockSelection(.zero, .zero), with: .init(name: "minecraft:gold_block", properties: [:]), id: UUID())
            let captured = try source.capture(await document.snapshot())
            let data = try source.encoded(captured, to: file)
            let saved = try StructureSource(file: file, data: data).clipboard
            if format == "litematic" { XCTAssertNotEqual(captured.palette, saved.palette) }
            XCTAssertTrue(try verifySavedBlocks(captured, saved, reference: true))
            XCTAssertTrue(try verifySavedBlocks(captured, saved, reference: false))
            func measure(_ reference: Bool) throws -> [Double] {
                let start = ContinuousClock.now
                let cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
                guard try verifySavedBlocks(captured, saved, reference: reference) else { throw WorldError.invalid("Verification changed its result") }
                let elapsed = start.duration(to: .now).components
                return [
                    Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15, Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpu) / 1e6,
                ]
            }
            var samples: [[String: Any]] = []
            for round in 0..<8 {
                let old: [Double]
                let new: [Double]
                if round.isMultiple(of: 2) {
                    old = try measure(true)
                    new = try measure(false)
                } else {
                    new = try measure(false)
                    old = try measure(true)
                }
                samples.append(["round": round, "cell_ms": old[0], "current_ms": new[0], "cell_cpu_ms": old[1], "current_cpu_ms": new[1]])
            }
            measurements.append([
                "format": format, "size": "32x32x32", "same_palette": captured.palette == saved.palette,
                "encoded_bytes": data.count, "encoded_sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), "samples": samples,
            ])
        }
        let data = try JSONSerialization.data(withJSONObject: ["configuration": "Debug", "measurements": measurements], options: [.sortedKeys])
        print("STRUCTURA_BLOCK_VERIFY_MEASURE " + String(decoding: data, as: UTF8.self))
    }

}

private func verifySavedBlocks(_ value: BlockClipboard, _ saved: BlockClipboard, reference: Bool) throws -> Bool {
    guard value.size == saved.size, value.dataVersion == saved.dataVersion else { return false }
    if reference {
        for index in value.indices.indices {
            let point = BlockPosition(x: index % value.size.x, y: index / (value.size.x * value.size.z), z: index / value.size.x % value.size.z)
            if value.state(point) != saved.state(point) { return false }
        }
    } else if !value.hasSameBlocks(as: saved) {
        return false
    }
    let objects = Dictionary(uniqueKeysWithValues: value.objects.map { ($0.position, $0.data) })
    let savedObjects = Dictionary(uniqueKeysWithValues: saved.objects.map { ($0.position, $0.data) })
    let entities = try EntityTree.difference(from: value.entities ?? [], to: saved.entities ?? [])
    return objects == savedObjects && entities.added.isEmpty && entities.removed.isEmpty
}

private func verificationValue(side: Int) -> BlockClipboard {
    let count = side * side * side
    let stone = BlockState(name: "minecraft:stone", properties: [:])
    let glass = BlockState(name: "minecraft:glass", properties: [:])
    let barrel = BlockState(name: "minecraft:barrel", properties: ["facing": "north", "open": "false"])
    var indices: [UInt32] = (0..<count).map { UInt32(($0 / 17 + $0 % 7) % 2) }
    indices[count - 1] = 2
    let position = BlockPosition(x: side - 1, y: side - 1, z: side - 1)
    let object = BlockEntity(
        position: position,
        data: .compound([
            "id": .string("minecraft:barrel"), "x": .int(Int32(position.x)), "y": .int(Int32(position.y)), "z": .int(Int32(position.z)),
            "Items": .list(type: 10, []), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ])
    )
    let entity: NBT = .compound([
        "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, 1]), "Pos": .list(type: 6, [.double(2.5), .double(2), .double(2.5)]),
        "Foreign": .short(-7), "Empty": .list(type: 11, []),
    ])
    return BlockClipboard(
        dataVersion: 3955, size: SIMD3(repeating: side), palette: [stone, glass, barrel], indices: indices, objects: [object], entities: [entity])
}

private func verificationFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    return folder
}
