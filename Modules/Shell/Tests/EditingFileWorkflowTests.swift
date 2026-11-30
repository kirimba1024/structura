import AppKit
import Assets
import Document
import Editing
import Formats
import Foundation
import Synchronization
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EditingFileWorkflowTests: XCTestCase {
    func testSelectionExportsRejectPreviewAndStrokesThroughMenusAndDirectCallsButKeepClipboardExport() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let area = BlockSelection(.zero, .init(x: 1, y: 1, z: 1))
        editing.select(area)
        await editing.waitForSelection()
        let source = try await editing.document.readSelection(SelectionRequest(selection: area)).value
        let bytes = try Data(contentsOf: fixture.file)
        editing.retainClipboard(source)
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let output = root.appendingPathComponent("selection.nbt")
        let model = root.appendingPathComponent("selection.obj")
        let marker = Data("Existing destination".utf8)
        try marker.write(to: output)
        try marker.write(to: model)
        let menus = ApplicationMenu(session: session)
        let file = NSMenu(title: "File")
        menus.refresh(file)
        let items = try ["Export structure…", "Export 3D model…"].map { try XCTUnwrap(file.item(withTitle: $0)) }
        let commands = SelectionActions(editing: editing, session: session)
        for pending in ["preview", "stroke", "player"] {
            XCTAssertNil(editing.selectionExportUnavailable)
            for item in items { XCTAssertTrue(try XCTUnwrap(item.target as? NSMenuItemValidation).validateMenuItem(item)) }
            if pending == "preview" {
                editing.replacePreview(.edit(RegionEdit(selection: area, state: .air), label: "Pending edit"), accepting: nil)
                await editing.previewWork.wait()
            } else if pending == "stroke" {
                editing.brushModel.strokeActive = true
            } else {
                editing.playerPreview = true
            }
            XCTAssertNotNil(editing.selectionExportUnavailable)
            XCTAssertNotNil(commands.command(.exportStructure).disabledReason)
            XCTAssertNotNil(commands.command(.exportModel).disabledReason)
            for item in items { XCTAssertFalse(try XCTUnwrap(item.target as? NSMenuItemValidation).validateMenuItem(item)) }
            editing.exportSelection(to: output)
            editing.exportModel(to: model)
            await editing.settleCurrentAction()
            XCTAssertEqual(try Data(contentsOf: output), marker)
            XCTAssertEqual(try Data(contentsOf: model), marker)
            if pending == "preview" {
                let copied = root.appendingPathComponent("clipboard.nbt")
                editing.exportStructure(to: copied)
                await editing.settleCurrentAction()
                XCTAssertEqual(try StructureFormat.read(copied).indices, source.indices)
                XCTAssertNotNil(editing.preview)
                editing.cancel()
            }
            editing.brushModel.strokeActive = false
            editing.playerPreview = false
        }
        XCTAssertNil(commands.command(.exportStructure).disabledReason)
        editing.exportSelection(to: output)
        await editing.settleCurrentAction()
        XCTAssertEqual(try StructureFormat.read(output).indices, source.indices)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        XCTAssertFalse(editing.hasUnsavedChanges)
        await session.shutdown()
    }

    func testASelectedExportDestinationCannotWriteAfterPreviewOrStrokeStarts() async throws {
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 16 * 16 * 4))], layers: ["stone": 0])
        for model in [false, true] {
            for pending in ["preview", "stroke", "player"] {
                let root = try folder()
                defer { try? FileManager.default.removeItem(at: root) }
                let output = root.appendingPathComponent(model ? "output.obj" : "output.nbt")
                let marker = Data("Existing destination".utf8)
                try marker.write(to: output)
                let shown = expectation(description: "Export destination held")
                let choice = EditingFileChoice(shown: shown)
                let editing = EditingSession(document: WorldDocument(world: root) { _ in nil }, chooseFile: { _ in await choice.file() }) { _ in }
                editing.exportMaterials = materials
                editing.showVirtual(
                    BlockClipboard(
                        dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: []),
                    name: "Visible copy")
                if model { editing.exportModel() } else { editing.exportSelection() }
                await fulfillment(of: [shown], timeout: 5)
                let task = editing.fileSelection.task
                if pending == "preview" {
                    editing.replacePreview(.edit(RegionEdit(selection: .init(.zero, .zero), state: .air), label: "Pending edit"), accepting: nil)
                } else if pending == "stroke" {
                    editing.brushModel.strokeActive = true
                } else {
                    editing.playerPreview = true
                }
                choice.finish(output)
                await task?.value
                await editing.settleCurrentAction()
                XCTAssertEqual(try Data(contentsOf: output), marker)
                XCTAssertFalse(editing.hasUnsavedChanges)
                editing.brushModel.strokeActive = false
                editing.playerPreview = false
                await editing.finish()
            }
        }
    }

    private func clipboard(_ name: String = "minecraft:chest") -> BlockClipboard {
        let fields: NBT = .compound(["id": .string("minecraft:chest"), "custom": .longs([1, UInt64.max]), "items": .list(type: 10, [])])
        return BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: name, properties: [:])], indices: [0],
            objects: [BlockEntity(position: .zero, data: fields)])
    }

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("structura-file-flow-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func testExplicitImportAndExportKeepTypedDataWithoutChoosingAFileOrChangingTheSource() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("input.nbt")
        let output = root.appendingPathComponent("output.nbt")
        try StructureFormat.write(clipboard(), to: input)
        let original = try Data(contentsOf: input)
        let expected = try StructureFormat.read(input)
        let document = WorldDocument(world: root) { _ in nil }
        let editing = EditingSession(
            document: document,
            chooseFile: { _ in
                XCTFail("An explicit path must not open a picker")
                return nil
            }
        ) { _ in }
        editing.pasteStructure(from: input)
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.virtualStructure?.value.objects, expected.objects)
        editing.exportSelection(to: output)
        await editing.settleCurrentAction()
        let actual = try StructureFormat.read(output)
        XCTAssertEqual(actual.objects, expected.objects)
        XCTAssertEqual(actual.palette, expected.palette)
        XCTAssertEqual(actual.indices, expected.indices)
        XCTAssertEqual(try Data(contentsOf: input), original)
        let state = await document.status()
        XCTAssertFalse(state.isDirty)
        editing.exportMaterials = MaterialLibrary(textures: [], layers: [:])
        editing.exportModel(to: root.appendingPathComponent("model.stl"))
        await editing.settleCurrentAction()
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("model.stl").path), editing.statusModel.fileMessage)
        await editing.finish()
    }

    func testExportsRefuseTheOpenedStructureThroughItsPathAndLinks() async throws {
        for linked in [false, true] {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let manager = FileManager.default
            let target = root.appendingPathComponent("source.nbt")
            let openedFile = linked ? root.appendingPathComponent("opened.nbt") : target
            let alias = root.appendingPathComponent("alias.nbt")
            let other = root.appendingPathComponent("other.nbt")
            let stone = try BlockCatalog.resolve("stone")
            let value = BlockClipboard(dataVersion: 3955, size: .init(2, 1, 1), palette: [stone], indices: [0, 0], objects: [])
            guard case .compound(var fields) = try StructureFormat.root(value, spongeVersion: nil) else {
                return XCTFail("The structure fixture must have a compound root")
            }
            let foreign: NBT = .compound(["Counter": .long(9_007_199_254_740_993), "Items": .list(type: 12, [])])
            fields["Foreign"] = foreign
            try StructureFormat.writeRoot(.compound(fields), to: target)
            let original = try Data(contentsOf: target)
            if linked { try manager.createSymbolicLink(at: openedFile, withDestinationURL: target) }
            try manager.createSymbolicLink(at: alias, withDestinationURL: target)
            let source = try StructureSource(file: openedFile)
            if linked {
                try original.write(to: other)
                try manager.removeItem(at: openedFile)
                try manager.createSymbolicLink(at: openedFile, withDestinationURL: other)
            }
            let backing = DocumentPersistence.structure(source)
            let document = WorldDocument(world: openedFile, bounds: source.bounds, persistence: backing) { try backing.source($0) }
            let area = BlockSelection(.zero, .zero)
            let glass = try BlockCatalog.resolve("glass")
            _ = try await document.fill(area, with: glass, id: UUID())
            let before = await document.status()
            let history = await document.history()
            let editing = EditingSession(document: document, structure: source, chooseFile: { _ in openedFile }) { _ in }
            await editing.refreshStatus()
            editing.select(area)
            await editing.waitForSelection()
            let copied = clipboard()
            editing.retainClipboard(copied)

            let destinations: [URL?] = linked ? [nil, target, alias] : [nil, alias]
            for destination in destinations {
                editing.exportSelection(to: destination)
                await editing.settleCurrentAction()
                XCTAssertEqual(editing.statusModel.fileMessage, "Choose a new file for Export")
                editing.exportStructure(to: destination)
                await editing.settleCurrentAction()
                XCTAssertEqual(editing.statusModel.fileMessage, "Choose a new file for Export")
                XCTAssertEqual(try Data(contentsOf: target), original)
                XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: alias.path), target.path)
            }
            if linked {
                XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: openedFile.path), other.path)
                XCTAssertEqual(try Data(contentsOf: other), original)
            }

            let output = root.appendingPathComponent("export.nbt")
            editing.exportSelection(to: output)
            await editing.settleCurrentAction()
            let selected = try StructureFormat.read(output)
            XCTAssertEqual(selected.size, SIMD3(repeating: 1))
            XCTAssertEqual(selected.state(.zero), glass)
            editing.exportStructure(to: output)
            await editing.settleCurrentAction()
            XCTAssertEqual(try StructureFormat.read(output).objects.first?.data["custom"], copied.objects.first?.data["custom"])
            XCTAssertEqual(try Data(contentsOf: target), original)
            let after = await document.status()
            let afterHistory = await document.history()
            XCTAssertEqual(after.revision, before.revision)
            XCTAssertTrue(after.isDirty)
            XCTAssertTrue(after.canUndo)
            XCTAssertEqual(afterHistory, history)

            try await editing.saveAccepted(refreshView: false)
            let saved = try StructureSource(file: target)
            XCTAssertEqual(saved.clipboard.state(.zero), glass)
            XCTAssertEqual(saved.clipboard.state(.init(x: 1, y: 0, z: 0)), stone)
            XCTAssertEqual(saved.root["Foreign"], foreign)
            let savedStatus = await document.status()
            XCTAssertFalse(savedStatus.isDirty)
            await editing.finish()
        }
    }

    func testCancelledRetiredAndSupersededChoicesCannotImportOrWrite() async throws {
        for operation in ["import", "export"] {
            for change in ["cancel", "retire", "clipboard"] {
                let root = try folder()
                defer { try? FileManager.default.removeItem(at: root) }
                let input = root.appendingPathComponent("input.nbt")
                let output = root.appendingPathComponent("output.nbt")
                try StructureFormat.write(clipboard(), to: input)
                let shown = expectation(description: "File choice held")
                let choice = EditingFileChoice(shown: shown)
                let editing = EditingSession(document: WorldDocument(world: root) { _ in nil }, chooseFile: { _ in await choice.file() }) { _ in }
                let original = clipboard("minecraft:stone")
                let newer = clipboard("minecraft:gold_block")
                editing.retainClipboard(original)
                if operation == "import" { editing.pasteStructure() } else { editing.exportStructure() }
                await fulfillment(of: [shown], timeout: 5)
                let pending = editing.fileSelection.task
                XCTAssertFalse(editing.hasAcceptedWrites)
                if change == "cancel" { editing.cancel() } else if change == "retire" { editing.retire() } else { editing.retainClipboard(newer) }
                choice.finish(operation == "import" ? input : output)
                await pending?.value
                await editing.settleCurrentAction()
                XCTAssertEqual(editing.clipboard?.palette, (change == "clipboard" ? newer : original).palette)
                XCTAssertNil(editing.virtualStructure)
                XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
                XCTAssertFalse(editing.hasAcceptedWrites)
                await editing.finish()
            }
        }
    }

    func testVirtualExportKeepsItsOwnPayloadWithANewerOrEmptyClipboard() async throws {
        for empty in [false, true] {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let output = root.appendingPathComponent("visible.nbt")
            let editing = EditingSession(document: WorldDocument(world: root) { _ in nil }) { _ in }
            let original = clipboard()
            let newer = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
            editing.showVirtual(original, name: "Visible copy")
            let id = editing.virtualStructure?.id
            editing.retainClipboard(empty ? nil : newer)
            editing.exportSelection(to: output)
            await editing.settleCurrentAction()
            let actual = try StructureFormat.read(output)
            XCTAssertEqual(actual.palette, original.palette)
            XCTAssertEqual(actual.objects, original.objects.map { $0.moved(to: $0.position) })
            XCTAssertEqual(editing.virtualStructure?.id, id)
            XCTAssertEqual(editing.clipboard?.palette, empty ? nil : newer.palette)
            if !empty {
                let buffer = root.appendingPathComponent("clipboard.nbt")
                editing.exportStructure(to: buffer)
                await editing.settleCurrentAction()
                XCTAssertEqual(try StructureFormat.read(buffer).palette, newer.palette)
            }
            let status = await editing.document.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            await editing.finish()
        }
    }

    func testVirtualAndClipboardExportChoicesKeepTheirOwnNameAndContents() async throws {
        for virtual in [false, true] {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let output = root.appendingPathComponent("output.nbt")
            let original = clipboard()
            let buffer = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
            let shown = expectation(description: "Export destination held")
            let choice = EditingFileChoice(shown: shown)
            let editing = EditingSession(
                document: WorldDocument(world: root) { _ in nil },
                chooseFile: { request in
                    guard case .structure(let name, let sparse) = request else {
                        XCTFail("Expected a structure destination")
                        return nil
                    }
                    XCTAssertEqual(name, virtual ? "Visible copy" : "Clipboard")
                    XCTAssertFalse(sparse)
                    return await choice.file()
                }
            ) { _ in }
            editing.showVirtual(original, name: "Visible copy")
            editing.retainClipboard(buffer)
            if virtual { editing.exportSelection() } else { editing.exportStructure() }
            await fulfillment(of: [shown], timeout: 5)
            let pending = editing.fileSelection.task
            if virtual { editing.retainClipboard(nil) }
            choice.finish(output)
            await pending?.value
            await editing.settleCurrentAction()
            let actual = try StructureFormat.read(output)
            XCTAssertEqual(actual.palette, virtual ? original.palette : buffer.palette)
            XCTAssertEqual(actual.objects.count, virtual ? 1 : 0)
            await editing.finish()
        }
    }

    func testVirtualChangedCancelledOrRetiredWhileChoosingExportKeepsDestinationUntouched() async throws {
        for change in ["replace", "clear", "cancel", "retire"] {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let output = root.appendingPathComponent("output.nbt")
            let bytes = Data("Existing destination".utf8)
            try bytes.write(to: output)
            let shown = expectation(description: "Virtual destination held")
            let choice = EditingFileChoice(shown: shown)
            let editing = EditingSession(document: WorldDocument(world: root) { _ in nil }, chooseFile: { _ in await choice.file() }) { _ in }
            editing.showVirtual(clipboard(), name: "First")
            editing.exportSelection()
            await fulfillment(of: [shown], timeout: 5)
            let pending = editing.fileSelection.task
            if change == "replace" { editing.showVirtual(clipboard(), name: "Second") }
            if change == "clear" { editing.clear() }
            if change == "cancel" { editing.cancel() }
            if change == "retire" { editing.retire() }
            choice.finish(output)
            await pending?.value
            await editing.settleCurrentAction()
            XCTAssertEqual(try Data(contentsOf: output), bytes)
            XCTAssertFalse(editing.hasAcceptedWrites)
            await editing.finish()
        }
    }

    func testVirtualModelExportUsesItsOwnContentsAndRejectsOnlyChangedOrCancelledTargets() async throws {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0, 0], objects: [])
        let buffer = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 16 * 16 * 4))], layers: ["stone": 0])
        for change in ["clipboard", "empty", "replace", "clear", "cancel", "retire"] {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let output = root.appendingPathComponent("output.obj")
            let previous = Data("Existing destination".utf8)
            try previous.write(to: output)
            let shown = expectation(description: "Virtual model destination held")
            let choice = EditingFileChoice(shown: shown)
            let document = WorldDocument(world: root) { _ in nil }
            let editing = EditingSession(
                document: document,
                chooseFile: { request in
                    guard case .model(let name, let virtual) = request else {
                        XCTFail("Expected a model destination")
                        return nil
                    }
                    XCTAssertEqual(name, "Visible copy")
                    XCTAssertTrue(virtual)
                    return await choice.file()
                }
            ) { _ in }
            editing.exportMaterials = materials
            editing.showVirtual(value, name: "Visible copy")
            let id = editing.virtualStructure?.id
            editing.exportModel()
            await fulfillment(of: [shown], timeout: 5)
            let pending = editing.fileSelection.task
            switch change {
            case "clipboard": editing.retainClipboard(buffer)
            case "empty": editing.retainClipboard(nil)
            case "replace": editing.showVirtual(value, name: "Another copy")
            case "clear": editing.clear()
            case "cancel": editing.cancel()
            default: editing.retire()
            }
            choice.finish(output)
            await pending?.value
            await editing.settleCurrentAction()
            if change == "clipboard" || change == "empty" {
                let model = try String(contentsOf: output, encoding: .utf8)
                let xs = model.split(separator: "\n").filter { $0.hasPrefix("v ") }.compactMap { line in
                    line.split(separator: " ").dropFirst().first.flatMap { Float($0) }
                }
                XCTAssertEqual(try XCTUnwrap(xs.max()) - XCTUnwrap(xs.min()), 2)
                XCTAssertEqual(editing.virtualStructure?.id, id)
                XCTAssertEqual(editing.clipboard?.indices, change == "empty" ? nil : buffer.indices)
                XCTAssertTrue(editing.statusModel.fileMessage.contains("Exported output.obj"))
            } else {
                XCTAssertEqual(try Data(contentsOf: output), previous)
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["output.obj"])
            }
            let history = await document.history()
            let status = await document.status()
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(editing.hasAcceptedWrites)
            await editing.finish()
        }
    }

    func testSelectionExportUsesShapeThicknessAndCellsWithoutCopyingUnselectedEntities() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        let source = try StructureSource(file: fixture.file)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: fixture.file, bounds: source.bounds, persistence: backing, read: { try backing.source($0) })
        let output = fixture.root.appendingPathComponent("selection.nbt")
        let editing = EditingSession(
            document: document, structure: source,
            chooseFile: { request in
                guard case .structure(_, let sparse) = request else {
                    XCTFail("Expected a structure destination")
                    return nil
                }
                XCTAssertTrue(sparse)
                return output
            }
        ) { _ in }
        editing.select(BlockSelection(.zero, .init(x: 6, y: 3, z: 6)))
        editing.selectionModel.shape = .walls
        editing.selectionModel.thickness = 2
        editing.selectedCells = [.init(x: 5, y: 1, z: 5)]
        editing.exportSelection()
        await editing.fileSelection.wait()
        await editing.settleCurrentAction()
        let actual = try StructureFormat.read(output)
        XCTAssertEqual(actual.state(.init(x: 5, y: 1, z: 5))?.name, "minecraft:chest")
        XCTAssertNil(actual.state(.zero))
        XCTAssertEqual(actual.objects.count, 1)
        XCTAssertEqual(actual.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(actual.objects.first?.data["Items"], .list(type: 10, []))
        XCTAssertTrue(actual.entities?.isEmpty ?? true)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        await editing.finish()
        await fixture.session.shutdown()
    }

    func testStructureExportDistinguishesCapturedOmissionsFromAirAndRecognizesEntitySelection() async throws {
        let stone = try BlockCatalog.resolve("stone")
        let creature: NBT = .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Foreign": .long(9_007_199_254_740_993),
        ])
        let second = BlockPosition(x: 1, y: 0, z: 0)
        for (omitted, entityOnly) in [(true, false), (false, false), (false, true)] {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let input = root.appendingPathComponent("input.nbt")
            let output = root.appendingPathComponent("output.nbt")
            let value = BlockClipboard(
                dataVersion: 3955, size: .init(2, 1, 1), palette: [stone, .air], indices: [0, omitted ? BlockClipboard.omitted : 1], objects: [],
                entities: [creature])
            try StructureFormat.write(value, to: input)
            let source = try StructureSource(file: input)
            let backing = DocumentPersistence.structure(source)
            let document = WorldDocument(world: input, bounds: source.bounds, persistence: backing) { try backing.source($0) }
            let editing = EditingSession(
                document: document, structure: source,
                chooseFile: { request in
                    guard case .structure(_, let sparse) = request else {
                        XCTFail("Expected a structure destination")
                        return nil
                    }
                    XCTAssertEqual(sparse, omitted || entityOnly)
                    return output
                }
            ) { _ in }
            if entityOnly {
                let column = try await document.column(BlockPosition.zero.column)
                editing.select(try XCTUnwrap(column?.entities.first))
            } else {
                editing.select(source.bounds)
            }
            editing.exportSelection()
            await editing.settleCurrentAction()
            let exported = try StructureFormat.read(output)
            XCTAssertEqual(exported.entities?.first?["Foreign"], creature["Foreign"])
            if entityOnly {
                XCTAssertTrue(exported.isEntityOnly)
            } else if exported.size == value.size {
                XCTAssertEqual(exported.state(.zero), stone)
                XCTAssertEqual(exported.state(second), omitted ? nil : .air)
            } else {
                XCTFail("Exported selection changed size")
            }
            await editing.finish()
        }
    }

    func testSelectionChangedWhileChoosingExportKeepsDestinationUntouched() async throws {
        for change in ["selection", "blocks", "cancel"] {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let input = root.appendingPathComponent("input.nbt")
            try StructureFormat.write(clipboard(), to: input)
            let source = try StructureSource(file: input)
            let backing = DocumentPersistence.structure(source)
            let document = WorldDocument(world: input, bounds: source.bounds, persistence: backing) { try backing.source($0) }
            let destination = root.appendingPathComponent("output.nbt")
            let original = Data("existing destination".utf8)
            try original.write(to: destination)
            let shown = expectation(description: "Selection destination held")
            let choice = EditingFileChoice(shown: shown)
            let editing = EditingSession(document: document, structure: source, chooseFile: { _ in await choice.file() }) { _ in }
            editing.select(source.bounds)
            editing.exportSelection()
            guard await XCTWaiter.fulfillment(of: [shown], timeout: 5) == .completed else {
                editing.retire()
                choice.finish(nil)
                await editing.finish()
                XCTFail("The export dialog should open after reading the selection")
                continue
            }
            if change == "selection" {
                let next = BlockPosition(x: 1, y: 0, z: 0)
                editing.select(BlockSelection(next, next))
            } else if change == "blocks" {
                do {
                    _ = try await document.fill(source.bounds, with: BlockCatalog.resolve("glass"), id: UUID())
                } catch {
                    choice.finish(nil)
                    await editing.finish()
                    throw error
                }
            }
            choice.finish(change == "cancel" ? nil : destination)
            await editing.settleCurrentAction()
            XCTAssertEqual(try Data(contentsOf: destination), original)
            if change != "cancel" { XCTAssertTrue(editing.statusModel.fileMessage.contains("source changed")) }
            await editing.finish()
        }
    }

    func testAnAcceptedExportFinishesAfterRetirement() async throws {
        for virtual in [false, true] {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let destination = root.appendingPathComponent("output.nbt")
            let editing = EditingSession(document: WorldDocument(world: root) { _ in nil }) { _ in }
            let value = clipboard()
            if virtual {
                editing.showVirtual(value, name: "Visible copy")
                editing.retainClipboard(nil)
            } else {
                editing.retainClipboard(value)
            }
            let release = DispatchSemaphore(value: 0)
            let started = expectation(description: "File worker held")
            defer { release.signal() }
            let holding = Task {
                try await editing.files.run {
                    started.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [started], timeout: 5)
            if virtual { editing.exportSelection(to: destination) } else { editing.exportStructure(to: destination) }
            XCTAssertTrue(editing.hasAcceptedWrites)
            editing.retire()
            release.signal()
            try await holding.value
            await editing.waitForAcceptedWrites()
            XCTAssertEqual(try StructureFormat.read(destination).objects.first?.data["custom"], .longs([1, UInt64.max]))
            XCTAssertFalse(editing.hasAcceptedWrites)
            await editing.finish()
        }
    }

    func testFinishingCancelsFileChoicesOnceAndRejectsLateDestinations() async throws {
        for drainRendering in [false, true] {
            for operation in ["import", "export"] {
                let root = try folder()
                defer { try? FileManager.default.removeItem(at: root) }
                let input = root.appendingPathComponent("input.nbt")
                let output = root.appendingPathComponent("output.nbt")
                try StructureFormat.write(clipboard(), to: input)
                let original = try Data(contentsOf: input)
                let shown = expectation(description: "File choice held")
                let choice = EditingFileChoice(shown: shown)
                defer { choice.finish(nil) }
                var cancellations = 0
                let editing = EditingSession(
                    document: WorldDocument(world: root) { _ in nil },
                    chooseFile: { _ in await choice.file() }, cancelFileChoice: { cancellations += 1 }
                ) { _ in }
                let value = clipboard("minecraft:stone")
                editing.retainClipboard(value)
                if operation == "import" { editing.pasteStructure() } else { editing.exportStructure() }
                await fulfillment(of: [shown], timeout: 5)
                let pending = editing.fileSelection.task
                await editing.finish(drainRendering: drainRendering)
                XCTAssertTrue(editing.retired)
                XCTAssertFalse(editing.fileSelection.running)
                XCTAssertEqual(cancellations, 1)
                choice.finish(operation == "import" ? input : output)
                await pending?.value
                await editing.settleCurrentAction()
                XCTAssertEqual(editing.clipboard?.palette, value.palette)
                XCTAssertNil(editing.virtualStructure)
                XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
                XCTAssertFalse(editing.hasAcceptedWrites)
                XCTAssertEqual(try Data(contentsOf: input), original)
                editing.retire()
                await editing.finish(drainRendering: drainRendering)
                XCTAssertEqual(cancellations, 1)
            }
        }
    }

    func testFinishingWaitsForAcceptedExportsInBothRenderingModes() async throws {
        for drainRendering in [false, true] {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let output = root.appendingPathComponent("output.nbt")
            let retiring = expectation(description: "Editor stops accepting changes")
            let editing = EditingSession(document: WorldDocument(world: root) { _ in nil }, cancelFileChoice: { retiring.fulfill() }) { _ in }
            let value = clipboard()
            editing.retainClipboard(value)
            let release = DispatchSemaphore(value: 0)
            let started = expectation(description: "File worker held")
            defer { release.signal() }
            let holding = Task {
                try await editing.files.run {
                    started.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [started], timeout: 5)
            editing.exportStructure(to: output)
            let held = Mutex(true)
            let premature = expectation(description: "Finishing waits for the accepted export")
            premature.isInverted = true
            let finishing = Task {
                await editing.finish(drainRendering: drainRendering)
                if held.withLock({ $0 }) { premature.fulfill() }
            }
            await fulfillment(of: [retiring], timeout: 5)
            await fulfillment(of: [premature], timeout: 0.05)
            held.withLock { $0 = false }
            release.signal()
            try await holding.value
            await finishing.value
            XCTAssertFalse(editing.hasAcceptedWrites)
            let actual = try StructureFormat.read(output)
            XCTAssertEqual(actual.palette, value.palette)
            XCTAssertEqual(actual.objects, value.objects.map { $0.moved(to: $0.position) })
        }
    }
}

@MainActor private final class EditingFileChoice {
    let shown: XCTestExpectation
    private var continuation: CheckedContinuation<URL?, Never>?
    init(shown: XCTestExpectation) { self.shown = shown }
    func file() async -> URL? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            shown.fulfill()
        }
    }
    func finish(_ file: URL?) {
        continuation?.resume(returning: file)
        continuation = nil
    }
}
