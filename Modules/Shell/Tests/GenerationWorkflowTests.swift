import Batch
import Document
import Editing
import Formats
import Foundation
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class GenerationWorkflowTests: XCTestCase {
    func testDomePreparedBeforeAnUnusedSettingChangeRemainsApplicableWithoutChangingTheSource() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.folder) }
        let editing = try await editor(fixture.source)
        editing.select(fixture.source.bounds)
        await editing.waitForSelection()
        let held = expectation(description: "Generation file worker held")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let blocker = Task {
            try await editing.files.run {
                held.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [held], timeout: 3)
        editing.generateStructure(.dome)
        editing.generationModel.profile.bulge = .min
        editing.generationModel.profile.soil = .max
        editing.generationModel.profile.glassGap = .min
        gate.signal()
        _ = try await blocker.value
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.hasGenerationPreview, editing.statusModel.message)
        XCTAssertTrue(editing.generationModel.isCurrent)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        XCTAssertEqual(editing.generationModel.profile.bulge, .min)
        XCTAssertEqual(editing.generationModel.profile.soil, .max)
        XCTAssertEqual(editing.generationModel.profile.glassGap, .min)
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: fixture.source.file), fixture.bytes)
        editing.cancel()
        await editing.finish()
    }

    func testPreviewVariationCancelApplyUndoRedoAndSaveKeepTheSourceAndForeignNBT() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.folder) }
        let source = fixture.source
        let editing = try await editor(source)
        let document = editing.document
        editing.select(source.bounds)
        await editing.waitForSelection()
        editing.brushModel.applyImmediately = true
        let initial = await document.revision
        let previewStart = ContinuousClock.now
        editing.generateStructure(.ground)
        await editing.waitForAction()
        let resultTime = previewStart.duration(to: .now)
        await editing.previewWork.wait()
        let previewTime = previewStart.duration(to: .now)
        let first = try XCTUnwrap(editing.preview, editing.statusModel.message)
        XCTAssertTrue(editing.hasGenerationPreview)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        XCTAssertTrue(editing.brushModel.applyImmediately)
        XCTAssertEqual(try Data(contentsOf: source.file), fixture.bytes)
        let untouched = await document.revision
        XCTAssertEqual(untouched, initial)
        let originalPreview = editing.previewHistoryState
        editing.generationModel.profile.depth += 1
        XCTAssertFalse(editing.canApplyPreview)
        let requestedPreview = editing.previewHistoryState
        editing.restorePreviewHistory(requestedPreview)
        XCTAssertEqual(editing.generationModel.profile.depth, 19)
        XCTAssertFalse(editing.canApplyPreview)
        editing.refreshGeneration()
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.restorePreviewHistory(originalPreview)
        await editing.previewWork.wait()
        XCTAssertEqual(editing.generationModel.profile.depth, 18)
        XCTAssertEqual(editing.generationModel.seed, 0)
        XCTAssertTrue(editing.hasGenerationPreview)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.generationModel.selectedGenerator = .dome
        XCTAssertFalse(editing.canApplyPreview)
        editing.apply()
        let beforeDome = await document.revision
        XCTAssertEqual(beforeDome, initial)
        editing.refreshGeneration()
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.generationModel.generator, .dome)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.restorePreviewHistory(originalPreview)
        await editing.previewWork.wait()
        XCTAssertEqual(editing.generationModel.selectedGenerator, .ground)
        editing.newGenerationVariation()
        await editing.waitForAction()
        await editing.previewWork.wait()
        let varied = try XCTUnwrap(editing.preview, editing.statusModel.message)
        XCTAssertEqual(editing.generationModel.seed, 1)
        XCTAssertNotEqual(try first.validatedEdits().first?.clipboard?.indices, try varied.validatedEdits().first?.clipboard?.indices)
        editing.cancel()
        XCTAssertTrue(editing.preview == nil, editing.statusModel.message)
        XCTAssertFalse(editing.hasUnsavedChanges)
        await generate(.ground, in: editing)
        let extent = source.bounds.union(try XCTUnwrap(editing.preview?.selection))
        editing.apply()
        await editing.waitForAction()
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertEqual(editing.statusModel.history.entries.last?.label, StructureGenerator.ground.rawValue)
        let generatedBounds = await document.bounds
        XCTAssertEqual(generatedBounds, extent)
        XCTAssertEqual(try Data(contentsOf: source.file), fixture.bytes)
        editing.undo()
        await editing.waitForAction()
        let undoneBounds = await document.bounds
        XCTAssertEqual(undoneBounds, source.bounds)
        XCTAssertFalse(editing.hasUnsavedChanges)
        editing.redo()
        await editing.waitForAction()
        let redoneBounds = await document.bounds
        XCTAssertEqual(redoneBounds, extent)
        editing.select(source.bounds)
        await editing.waitForSelection()
        await generate(.dome, in: editing)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail + " · " + editing.statusModel.message)
        XCTAssertTrue(editing.preview?.showsRemovals == true)
        editing.apply()
        await editing.waitForAction()
        let savedBounds = try XCTUnwrap(editing.documentBounds)
        let output = source.file
        let saveStart = ContinuousClock.now
        try await editing.saveAccepted()
        let saveTime = saveStart.duration(to: .now)
        let reopened = try StructureSource(file: output)
        XCTAssertEqual(reopened.bounds, savedBounds)
        XCTAssertEqual(reopened.root["ForeignRoot"], source.root["ForeignRoot"])
        XCTAssertEqual(reopened.clipboard.objects.first?.data["Foreign"], source.clipboard.objects.first?.data["Foreign"])
        XCTAssertEqual(reopened.clipboard.entities?.first?["Foreign"], source.clipboard.entities?.first?["Foreign"])
        let shift = source.bounds.lower - savedBounds.lower
        for i in source.clipboard.indices.indices {
            let state = source.clipboard.indices[i]
            guard state != BlockClipboard.omitted, !source.clipboard.palette[Int(state)].isAir else { continue }
            XCTAssertEqual(reopened.clipboard.state(StructureGeneration.position(i, size: source.clipboard.size) + shift), source.clipboard.palette[Int(state)])
        }
        XCTAssertNotEqual(try Data(contentsOf: source.file), fixture.bytes)
        let outputBytes = try Data(contentsOf: output).count
        #if DEBUG
            let configuration = "debug"
        #else
            let configuration = "release"
        #endif
        let metrics: [String: Any] = [
            "configuration": configuration, "recorded_at_epoch": Date().timeIntervalSince1970,
            "ready_result_seconds": Double(resultTime.components.seconds) + Double(resultTime.components.attoseconds) / 1e18,
            "exact_cpu_preview_seconds": Double(previewTime.components.seconds) + Double(previewTime.components.attoseconds) / 1e18,
            "save_seconds": Double(saveTime.components.seconds) + Double(saveTime.components.attoseconds) / 1e18,
            "written_bytes": outputBytes, "extent": savedBounds.description, "source_size": [8, 6, 8],
        ]
        let metricsFile = try TestResources.repositoryURL("build/dev/metrics/geo07-workflow-\(configuration).json")
        try FileManager.default.createDirectory(at: metricsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: metrics, options: [.prettyPrinted, .sortedKeys]).write(to: metricsFile, options: .atomic)
        await editing.finish()
    }

    func testCancellationAndRetargetingCannotPublishALateGeneratedPreview() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.folder) }
        let source = fixture.source
        let editing = try await editor(source)
        editing.select(source.bounds)
        editing.generateStructure(.dome)
        editing.cancel()
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.preview == nil, editing.statusModel.message)
        await generate(.dome, in: editing)
        editing.newGenerationVariation()
        XCTAssertTrue(editing.preparingGeneration)
        editing.cancel()
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.preview == nil, editing.statusModel.message)
        editing.generateStructure(.ground)
        let previousCorner = editing.selectionModel.selected.b
        editing.selectionModel.selected.b = source.bounds.lower
        editing.selectionModel.selected.b = previousCorner
        XCTAssertEqual(editing.selection, source.bounds)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.preview == nil, editing.statusModel.message)
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: source.file), fixture.bytes)
        await editing.finish()
    }

    func testApplyWaitsForTheExactGeneratedPreview() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.folder) }
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        defer { continuation.finish() }
        let entered = expectation(description: "Generated geometry reached preview publication")
        let editing = try await editor(fixture.source) { geometry in
            guard geometry != nil else { return nil }
            entered.fulfill()
            for await _ in stream { break }
            return nil
        }
        editing.select(fixture.source.bounds)
        editing.generateStructure(.ground)
        await editing.waitForAction()
        await fulfillment(of: [entered], timeout: 5)
        XCTAssertTrue(editing.hasGenerationPreview)
        XCTAssertFalse(editing.canApplyPreview)
        editing.apply()
        XCTAssertFalse(editing.busy)
        let before = await editing.document.status()
        XCTAssertFalse(before.isDirty)
        continuation.finish()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.cancel()
        await editing.finish()
    }

    func testBatchUsesTheSameGeometryAndPreservesRootAndObjectData() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.folder) }
        let source = fixture.source
        for (command, generator) in [("generate-ground", StructureGenerator.ground), ("generate-dome", .dome)] {
            let output = fixture.folder.appendingPathComponent(command + ".nbt")
            var arguments = [
                command, "--input", source.file.path, "--output", output.path, "--seed", "17",
                "--depth", "12", "--rim", "1", "--clearance", "2", "--glass-thickness", "1", "--glass-layers", "2", "--glass-gap", "2",
            ]
            if generator == .ground { arguments += ["--bulge", "2", "--soil", "2"] }
            let request = try BatchRequest(arguments)
            let layout = try StructureGeneration.prepare(source.clipboard, profile: request.generationProfile.applicable(to: generator))
            _ = try await NativeBatch.run(request)
            let saved = try StructureSource(file: output)
            let expected = try layout.build(generator, seed: 17).overlay(on: source.clipboard)
            XCTAssertEqual(saved.clipboard.size, expected.value.size)
            for i in expected.value.indices.indices {
                let state = expected.value.indices[i]
                guard state != BlockClipboard.omitted else { continue }
                XCTAssertEqual(saved.clipboard.state(StructureGeneration.position(i, size: expected.value.size)), expected.value.palette[Int(state)])
            }
            XCTAssertEqual(saved.root["ForeignRoot"], source.root["ForeignRoot"])
            XCTAssertEqual(saved.clipboard.objects.first?.data["Foreign"], source.clipboard.objects.first?.data["Foreign"])
            XCTAssertEqual(saved.clipboard.entities?.first?["Foreign"], source.clipboard.entities?.first?["Foreign"])
            XCTAssertEqual(try Data(contentsOf: source.file), fixture.bytes)
        }
        XCTAssertThrowsError(try BatchRequest(["generate-ground", "--input", source.file.path, "--output", "x.nbt", "--depth", "0"]))
        XCTAssertThrowsError(try BatchRequest(["generate-dome", "--input", source.file.path, "--output", "x.nbt", "--seed", "nan"]))
        XCTAssertThrowsError(try BatchRequest(["generate-dome", "--input", source.file.path, "--output", "x.nbt", "--bulge", "2"]))
    }

    private func editor(
        _ source: StructureSource,
        showPreview: @escaping @Sendable (PreviewGeometry?) async throws -> PreparedPreview? = { _ in nil }
    ) async throws -> EditingSession {
        let document = DocumentContent(world: source.file, structure: source, persistence: DocumentPersistence.structure(source)).document
        let editing = EditingSession(document: document, structure: source, showPreview: showPreview) { _ in }
        editing.exportMaterials = try TestResources.materials()
        await editing.refreshStatus()
        return editing
    }

    private func generate(_ generator: StructureGenerator, in editing: EditingSession) async {
        editing.generateStructure(generator)
        await editing.waitForAction()
        await editing.previewWork.wait()
    }

    private func fixture() throws -> (folder: URL, source: StructureSource, bytes: Data) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("source.nbt")
        let size = SIMD3(8, 6, 8)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for y in 0..<size.y {
            for z in 0..<size.z {
                for x in 0..<size.x where y == 0 || y == size.y - 1 || x == 0 || z == 0 || x == size.x - 1 || z == size.z - 1 {
                    indices[x + z * size.x + y * size.x * size.z] = 1
                }
            }
        }
        indices[2 + 2 * size.x + size.x * size.z] = 2
        let foreign = NBT.compound(["exact": .long(9_007_199_254_740_993), "empty": .list(type: 4, [])])
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, try BlockCatalog.resolve("stone"), try BlockCatalog.resolve("chest")], indices: indices,
            objects: [.init(position: .init(x: 2, y: 1, z: 2), data: .compound(["id": .string("minecraft:chest"), "Foreign": foreign]))],
            entities: [.compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(3.5), .double(1), .double(3.5)]), "Foreign": foreign])])
        guard case .compound(var root) = try StructureFormat.root(value, spongeVersion: nil) else { throw WorldError.invalid("Invalid generation fixture") }
        root["ForeignRoot"] = foreign
        root["StructuraOrigin"] = .ints([-40, 35, 12])
        try StructureFormat.writeRoot(.compound(root), to: file)
        return (folder, try StructureSource(file: file), try Data(contentsOf: file))
    }
}
