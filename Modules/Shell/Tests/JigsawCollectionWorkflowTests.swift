import Document
import Editing
import Formats
import Jigsaw
import JigsawCore
import WorldModel
import XCTest

@testable import Shell

@MainActor final class JigsawCollectionWorkflowTests: XCTestCase {
    func testCollectionToConnectorsPoolsWorldgenSaveAndExportPreservesTheSourceAndNativeFields() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session, workshop = session.workshop, workspace = session.application.jigsaw
        let sourceBytes = try Data(contentsOf: fixture.file)
        let folder = fixture.root.appendingPathComponent("Collection")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard case .compound(var fields) = try StructureFormat.root(fixture.value, spongeVersion: nil) else { return XCTFail("Invalid fixture") }
        let foreign = NBT.compound(["Large": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])])
        fields["AuthorFields"] = foreign
        var blocks = try XCTUnwrap(fields["blocks"]).items
        guard case .compound(var record) = blocks[5] else { return XCTFail("Invalid block") }
        record["ForeignRecord"] = foreign
        blocks[5] = .compound(record)
        fields["blocks"] = .list(type: 10, blocks)
        let bytes = try StructureFormat.encodedRoot(.compound(fields), extension: "nbt")
        for index in 0..<100 { try bytes.write(to: folder.appendingPathComponent("room-\(index).nbt")) }
        session.application.preferences.structureCollection = folder
        workshop.browseCollection()
        await workshop.collection.waitUntilIdle()
        let entry = try XCTUnwrap(workshop.collection.matches.first)
        try await workshop.openCollectionEntry(entry, revision: workshop.collection.revision)
        let source = try XCTUnwrap(workshop.activeEditor), sourceEditing = try XCTUnwrap(source.editing)
        let revision = sourceEditing.documentRevision, history = sourceEditing.statusModel.history
        try workspace.create(id: "demo:main")
        source.showJigsaw()
        source.captureJigsawSelection(id: "demo:room")
        await sourceEditing.waitForAction()
        await session.application.jigsawCommandTask?.value
        let child = try XCTUnwrap(workshop.activeEditor), editing = try XCTUnwrap(child.editing)
        XCTAssertTrue(child.editsJigsawPart)
        XCTAssertFalse(child === source)
        XCTAssertEqual(child.jigsawPartID, "demo:room")
        let captured = try XCTUnwrap(workspace.project?.parts.first)
        XCTAssertEqual(try StructureFormat.decode(captured.template, text: false)["AuthorFields"], foreign)
        XCTAssertEqual(try StructureFormat.decode(captured.template, text: false)["blocks"]?.items.first { $0["ForeignRecord"] != nil }?["ForeignRecord"], foreign)

        let point = BlockPosition(x: 1, y: 1, z: 1)
        let connector = JigsawConnector(point: point, name: "demo:door", target: "demo:door", pool: "demo:rooms")
        editing.brushModel.applyImmediately = true
        child.applyJigsawConnector(connector, baseline: editing.documentRevision)
        await editing.waitForAction()
        await editing.settleAcceptedChanges()
        let connected = try await editing.document.readSelection(SelectionRequest(selection: .init(point, point)))
        XCTAssertEqual(connected.value.state(.zero)?.name, "minecraft:jigsaw")
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(SelectionRequest(selection: .init(point, point)))
        XCTAssertEqual(undone.value.state(.zero), .air)
        editing.redo()
        await editing.waitForAction()
        try await child.synchronizeJigsawPart()
        XCTAssertEqual(workspace.project?.parts.first?.connectors, [connector])

        let project = try configuredProject(workspace, foreign: foreign)
        workspace.update(project.value, label: "Configure pools and worldgen")
        workspace.undo()
        XCTAssertTrue(workspace.project?.pools.isEmpty == true)
        workspace.redo()
        workspace.checkProject()
        await workspace.waitUntilIdle()
        XCTAssertTrue(workspace.findings.filter { $0.severity == "error" }.isEmpty, "\(workspace.findings)")
        XCTAssertEqual(try project.value.connections(for: connector).map(\.part), ["demo:end"])
        let file = fixture.root.appendingPathComponent("Collection.structurajigsaw")
        workspace.save(to: file)
        await workspace.waitUntilIdle()
        try await child.saveJigsawProjectNow()
        XCTAssertFalse(workspace.isDirty)
        try verifyReopenedProject(file, expected: project, root: fixture.root, foreign: foreign, connector: connector)
        child.showWorld()
        XCTAssertTrue(workshop.activeEditor === source)
        XCTAssertEqual(sourceEditing.documentRevision, revision)
        XCTAssertEqual(sourceEditing.statusModel.history, history)
        XCTAssertFalse(sourceEditing.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: fixture.file), sourceBytes)
        for entry in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            XCTAssertEqual(try Data(contentsOf: entry), bytes)
        }
        await session.shutdown()
    }

    private func configuredProject(_ workspace: JigsawWorkspace, foreign: NBT) throws -> AsyncTestCheckpoint<JigsawProject> {
        var project = try XCTUnwrap(workspace.project)
        let end = try JigsawConnector(point: .zero, orientation: "south_up", name: "demo:door").block(preserving: foreign)
        try project.put(JigsawPart(id: "demo:end", clipboard: end))
        project.pools = [JigsawPool(id: "demo:start", elements: [JigsawPoolElement(template: "demo:room")]),
                         JigsawPool(id: "demo:rooms", elements: [JigsawPoolElement(template: "demo:end", weight: 7), JigsawPoolElement(template: nil)])]
        project.generation.startPool = "demo:start"
        project.generation.depth = 3
        project.generation.spacing = 24
        project.generation.separation = 8
        project.generation.salt = 12983
        project.processors["demo:preserve"] = .object(["processors": .array([]), "foreign": .string("preserved")])
        return AsyncTestCheckpoint(project)
    }

    private func verifyReopenedProject(_ file: URL, expected: AsyncTestCheckpoint<JigsawProject>, root: URL, foreign: NBT, connector: JigsawConnector) throws {
        let reopened = try JigsawProjectFiles.read(file).0
        XCTAssertEqual(reopened.generation, expected.value.generation)
        XCTAssertEqual(reopened.processors, expected.value.processors)
        for modResources in [false, true] {
            let output = root.appendingPathComponent(modResources ? "Mod" : "Datapack")
            _ = try JigsawProjectFiles.export(reopened, to: output, modResources: modResources)
            let resources = modResources ? output.appendingPathComponent("src/main/resources") : output
            let template = try StructureFormat.decode(Data(contentsOf: resources.appendingPathComponent("data/demo/structure/room.nbt")), text: false)
            XCTAssertEqual(template["AuthorFields"], foreign)
            XCTAssertEqual(template["blocks"]?.items.first { $0["ForeignRecord"] != nil }?["ForeignRecord"], foreign)
            for (path, data) in try reopened.resources() where path != "pack.mcmeta" {
                XCTAssertEqual(try Data(contentsOf: resources.appendingPathComponent(path)), data)
            }
            if !modResources {
                let imported = try JigsawPackImport.pack(resources, structure: "demo:main")
                XCTAssertEqual(imported.generation.startPool, reopened.generation.startPool)
                XCTAssertEqual(imported.generation.spacing, reopened.generation.spacing)
                XCTAssertEqual(imported.generation.separation, reopened.generation.separation)
                XCTAssertEqual(imported.generation.salt, reopened.generation.salt)
                XCTAssertEqual(imported.pools.map(\.id), reopened.pools.map(\.id).sorted())
                XCTAssertEqual(imported.parts.first { $0.id == "demo:room" }?.connectors, [connector])
            }
        }
    }

    func testSpongeCollectionCaptureReportsContainerLossesAndKeepsTypedBlockData() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session, workshop = session.workshop
        let file = fixture.root.appendingPathComponent("Library.schem")
        try StructureFormat.write(fixture.value, to: file)
        let bytes = try Data(contentsOf: file)
        try await workshop.openForEditing(file)
        let source = try XCTUnwrap(workshop.activeEditor), editing = try XCTUnwrap(source.editing)
        try session.application.jigsaw.create(id: "demo:main")
        source.showJigsaw()
        source.captureJigsawSelection(id: "demo:converted")
        await editing.waitForAction()
        await session.application.jigsawCommandTask?.value
        let part = try XCTUnwrap(session.application.jigsaw.project?.parts.first)
        let loaded = try StructureFormat.load(part.template, text: false)
        let value = try StructureFormat.read(loaded.root, blocks: loaded.blocks)
        XCTAssertEqual(value.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(value.entities?.first?["CustomCow"], .long(42))
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains("Jigsaw part demo:converted") && $0.text.contains("offset") })
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        await session.shutdown()
    }
}
