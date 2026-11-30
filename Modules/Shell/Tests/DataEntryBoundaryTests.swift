import AppKit
import DataEditing
import Document
import Editing
import Formats
import PixelUI
import SwiftUI
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class DataEntryBoundaryTests: XCTestCase {
    func testInvalidSectionInputKeepsTheEditorsActualRefusalVisibleWithoutAcceptingData() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try Data(contentsOf: fixture.file)
        let invalid = "{not-valid"
        let size = CGSize(width: 320, height: 480)
        for nested in [false, true] {
            let profile = try PlayerSaveScenario(nested: nested, rich: true)
            defer { profile.remove() }
            session.players.world = profile.world
            await session.players.reload()
            await session.players.choose(profile.player.id)
            session.openPlayerDataEditor(tab: .nbt)
            let context = try XCTUnwrap(session.activeDataContext)
            session.players.text = invalid
            EditorCommand.save.perform(in: session)
            await session.waitForDataAcceptance()
            let reason = session.players.status
            XCTAssertTrue(reason.contains("SNBT"), reason)
            XCTAssertTrue(session.issues.issues.contains { $0.text.contains(profile.player.id) && $0.text.contains(reason) })
            let form = try await layout(
                DataWorkspace(session: session, editing: editing, players: session.players, context: context), size: size,
                name: "sections-player-refusal-\(nested)")
            let feedback = try XCTUnwrap(hints(in: form).first { $0.accessibilityHelp() == reason })
            XCTAssertGreaterThan(feedback.visibleRect.height, 10)
            XCTAssertEqual(session.players.text, invalid)
            XCTAssertTrue(session.players.hasUnsavedChanges)
            XCTAssertTrue(session.players.savedFiles.isEmpty)
            XCTAssertEqual(try Data(contentsOf: profile.file), profile.original)
            session.closeDataEditor()
        }
        session.openTemplateFields()
        let individual = session.individual
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        individual.editorShown = true
        individual.editorTab = .nbt
        draft.value.text = invalid
        individual.refresh(in: session)
        await individual.waitUntilIdle()
        let reason = individual.message
        XCTAssertTrue(reason.contains("SNBT"), reason)
        XCTAssertTrue(session.issues.issues.contains { $0.text.hasPrefix("Update preview · ") && $0.text.contains(reason) })
        let form = try await layout(
            TemplateFieldsPanel(session: session, editing: editing, individual: individual), size: size, name: "sections-template-refusal")
        let feedback = try XCTUnwrap(
            hints(in: form).first {
                $0.accessibilityHelp()?.hasPrefix("Template needs attention\n") == true && $0.accessibilityHelp()?.contains(reason) == true
            })
        XCTAssertGreaterThan(feedback.visibleRect.height, 10)
        XCTAssertTrue(individual.draft === draft)
        XCTAssertEqual(draft.value.text, invalid)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testSavePlayerAvailabilityFollowsOnlyItsProfileInTheListFormAndNativeMenu() async throws {
        for nested in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            let profile = try PlayerSaveScenario(nested: nested, rich: true)
            defer { profile.remove() }
            let otherID = "22345678-1234-1234-1234-123456789abc"
            let other = profile.world.appendingPathComponent("playerdata/" + otherID + ".dat")
            try FileManager.default.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard case .compound(var fields) = profile.player.player else { return XCTFail("Player compound") }
            fields["DataVersion"] = .int(3955)
            let otherBytes = try Deflater.encode(NBTWriter.encode(.compound(fields)), gzip: true)
            try otherBytes.write(to: other)
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let players = session.players
            players.world = profile.world
            await players.reload()
            await players.choose(profile.player.id)
            session.openPlayerDataEditor(tab: .nbt)
            let context = try XCTUnwrap(session.activeDataContext)
            let menu = ApplicationMenu(session: session)
            let save = try XCTUnwrap(menu.root.item(withTitle: "File")?.submenu?.item(withTitle: "Save player"))
            let validator = try XCTUnwrap(save.target as? NSMenuItemValidation)
            for phase in 0..<2 {
                if phase == 1 {
                    await players.choose(otherID)
                    let otherText = players.text
                    players.text = players.text.replacingOccurrences(of: "42L", with: "43L")
                    XCTAssertTrue(players.hasUnacceptedInput(for: otherID))
                    await players.choose(profile.player.id)
                    XCTAssertFalse(players.hasUnacceptedInput(for: otherID))
                    XCTAssertEqual(players.documentText(for: otherID), otherText)
                }
                XCTAssertEqual(EditorCommand.save.disabledReason(in: session), "All player changes are saved")
                XCTAssertFalse(validator.validateMenuItem(save))
                XCTAssertEqual(save.toolTip, "All player changes are saved")
                EditorCommand.save.perform(in: session)
                XCTAssertFalse(session.dataWork.accepting)
                XCTAssertNil(session.requestPlayerSaveData())
                let list = try await layout(
                    PlayersPanel(session: session, players: players), size: CGSize(width: 600, height: 400), name: "player-clean-list-\(nested)-\(phase)")
                let form = try await layout(
                    DataWorkspace(session: session, editing: editing, players: players, context: context), size: CGSize(width: 320, height: 480),
                    name: "player-clean-form-\(nested)-\(phase)")
                for host in [list, form] {
                    let hint = try XCTUnwrap(hints(in: host).first { $0.accessibilityHelp()?.hasPrefix("Save player") == true })
                    XCTAssertTrue(hint.accessibilityHelp()?.contains("Unavailable: All player changes are saved") == true)
                }
                XCTAssertEqual(try Data(contentsOf: profile.file), profile.original)
            }
            let properties = players.propertyInput(for: profile.player.id)
            await properties.refresh(players.text, player: true, dataVersion: 3955)
            let health = try XCTUnwrap(properties.fields.first { $0.path == [.key("Health")] })
            properties.edit("9.25", property: health)
            XCTAssertTrue(EditorCommand.save.enabled(in: session))
            XCTAssertTrue(validator.validateMenuItem(save))
            let list = try await layout(
                PlayersPanel(session: session, players: players), size: CGSize(width: 600, height: 400), name: "player-pending-list-\(nested)")
            let form = try await layout(
                DataWorkspace(session: session, editing: editing, players: players, context: context), size: CGSize(width: 320, height: 480),
                name: "player-pending-form-\(nested)")
            for host in [list, form] {
                let hint = try XCTUnwrap(hints(in: host).first { $0.accessibilityHelp()?.hasPrefix("Save player") == true })
                XCTAssertFalse(hint.accessibilityHelp()?.contains("Unavailable:") == true)
            }
            EditorCommand.save.perform(in: session)
            await session.waitForDataAcceptance()
            XCTAssertEqual(EditorCommand.save.disabledReason(in: session), "All player changes are saved")
            XCTAssertFalse(validator.validateMenuItem(save))
            XCTAssertEqual(save.toolTip, "All player changes are saved")
            XCTAssertNil(session.requestPlayerSaveData())
            XCTAssertFalse(players.hasUnsavedChanges)
            XCTAssertEqual(try Data(contentsOf: other), otherBytes)
            XCTAssertEqual(try PlayerStorage.list(profile.world).first { $0.id == profile.player.id }?.player["Health"], .float(9.25))
            await session.shutdown()
        }
    }

    func testDataActionsKeepTheSameCellsBeforeDuringAndAfterPreview() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForDataChange()
        let context = try XCTUnwrap(session.dataEditor)
        editing.objectModel.objectNBT = try SNBT.encode(try NBTPath("CustomChest").replacing(in: SNBT.decode(editing.objectModel.objectNBT), with: .long(123)))
        var initial: [String: CGRect] = [:]
        for phase in 0..<3 {
            if phase == 1 {
                editing.proposeNBT()
                await editing.waitForDataChange()
                XCTAssertNotNil(editing.preview)
            }
            if phase == 2 {
                EditorCommand.cancel.perform(in: session)
                await session.waitForDataAcceptance()
                XCTAssertNil(editing.preview)
            }
            let host = try await layout(
                VStack(alignment: .leading, spacing: 0) {
                    ActionBar(session: session)
                    DataWorkspace(session: session, editing: editing, players: session.players, context: context).frame(width: 320)
                }, size: CGSize(width: max(320, ActionBar.width), height: 400),
                name: "data-actions-fixed-\(phase)")
            var frames: [String: CGRect] = [:]
            for hint in hints(in: host) {
                let help = hint.accessibilityHelp() ?? ""
                let title = String(help.split(separator: "\n").first ?? "")
                let key = ["Apply", "Apply · Return"].contains(title) ? "Apply" : title
                guard ["Apply", "Cancel preview · Esc"].contains(key) else { continue }
                XCTAssertTrue(help.contains("\n"))
                let frame = hint.convert(hint.bounds, to: host)
                XCTAssertTrue(host.bounds.contains(frame), key)
                XCTAssertGreaterThanOrEqual(frame.width, Appearance.controlHeight, key)
                XCTAssertEqual(frame.height, Appearance.controlHeight, accuracy: 0.5, key)
                frames[key] = frame
            }
            XCTAssertEqual(frames.count, 2)
            if phase == 0 { initial = frames } else { XCTAssertEqual(frames, initial) }
        }
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testPlayerListRoutesToTheSharedFormWithPendingSlotAndSeparateSave() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let profile = try PlayerSaveScenario(nested: false)
        defer { profile.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.players.world = profile.world
        await session.players.reload()
        await session.players.choose(profile.player.id)
        let inventory = try XCTUnwrap(session.players.inventoryInput(for: profile.player.id))
        let input = inventory.editor(key: "Inventory", path: [], dataVersion: 3955)
        let entries = Dictionary(uniqueKeysWithValues: try InventoryEditing.items(profile.player.player, key: "Inventory").map { ($0["Slot"]!.integer!, $0) })
        input.choose(3, entries: entries)
        input.item = "minecraft:diamond"
        input.countText = "bad"
        session.sheet = .players
        let list = try await layout(
            PlayersPanel(session: session, players: session.players), size: CGSize(width: 600, height: 560), name: "players-shared-entry-icons")
        for title in [
            "Properties", "Go to player", "Save player", "Reload players", "Revert player changes…", "Close players · Esc",
        ] { try assertAction(title, in: list) }
        let move = try await layout(
            PlayerSupportPanel(session: session, players: session.players, id: profile.player.id).controls.padding(8).frame(width: 304, height: 160).background(
                Appearance.paper), size: CGSize(width: 304, height: 160), name: "player-move-compact-popover")
        for title in ["Use camera", "Use last death", "Apply move"] { try assertAction(title, in: move) }
        session.openPlayerDataEditor(tab: .inventory)
        XCTAssertNil(session.sheet)
        XCTAssertEqual(session.dataEditor?.playerID, profile.player.id)
        XCTAssertEqual(session.dataEditor?.tab, .inventory)
        XCTAssertTrue(session.players.inventoryInput(for: profile.player.id) === inventory)
        XCTAssertEqual(input.selected, 3)
        XCTAssertEqual(input.countText, "bad")
        XCTAssertEqual(session.saveOwner, .player(profile.player.id))
        EditorCommand.save.perform(in: session)
        await session.waitForDataAcceptance()
        XCTAssertEqual(input.countText, "bad")
        XCTAssertEqual(try Data(contentsOf: profile.file), profile.original)
        input.countText = "12"
        EditorCommand.save.perform(in: session)
        await session.waitForDataAcceptance()
        let saved = try XCTUnwrap(PlayerStorage.list(profile.world).first)
        XCTAssertEqual(saved.player["Inventory"]?.items.first?["id"], .string("minecraft:diamond"))
        XCTAssertEqual(saved.player["Inventory"]?.items.first?["count"], .int(12))
        XCTAssertEqual(saved.player["CustomPlayer"], .long(42))
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testInspectorAndPropertiesKeepTheSameInventoryDraftWithoutAcceptingInput() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        XCTAssertTrue(editing.selectionHasInventory)
        let inspector = try await layout(
            WorkspaceInspector(session: session, editing: editing, height: 480, initialPage: .info), size: CGSize(width: 320, height: 480),
            name: "inspector-shared-inventory")
        try assertAction("Properties", in: inspector)
        session.openDataEditor(tab: .inventory)
        await editing.waitForDataChange()
        XCTAssertEqual(session.dataEditor?.tab, .inventory)
        let draft = try XCTUnwrap(editing.objectModel.dataInput.current(.block(point)))
        let input = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        input.choose(17, entries: [:])
        input.item = "minecraft:diamond"
        input.countText = "bad"
        editing.objectModel.objectNBT = try SNBT.encode(try NBTPath("CustomChest").replacing(in: SNBT.decode(editing.objectModel.objectNBT), with: .long(123)))
        let text = editing.objectModel.objectNBT
        session.closeDataEditor()
        session.openDataEditor(tab: .fields)
        await editing.waitForDataChange()
        let fieldsContext = try XCTUnwrap(session.dataEditor)
        _ = try await layout(
            DataWorkspace(session: session, editing: editing, players: session.players, context: fieldsContext),
            size: CGSize(width: 320, height: 480), name: "properties-shared-inventory")
        session.openDataEditor(tab: .inventory)
        await editing.waitForDataChange()
        XCTAssertEqual(session.dataEditor?.tab, .inventory)
        XCTAssertEqual(editing.objectModel.dataInput.current(.block(point))?.id, draft.id)
        XCTAssertTrue(draft.inventory.editor(key: "Items", path: [], dataVersion: 3955) === input)
        XCTAssertEqual(input.selected, 17)
        XCTAssertEqual(input.countText, "bad")
        XCTAssertEqual(editing.objectModel.objectNBT, text)
        EditorCommand.apply.perform(in: session)
        await session.waitForDataAcceptance()
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(input.countText, "bad")
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        input.countText = "6"
        let context = try XCTUnwrap(session.dataEditor)
        editing.proposeNBT()
        await editing.waitForDataChange()
        XCTAssertNotNil(editing.preview)
        let form = try await layout(
            VStack(spacing: 0) {
                ActionBar(session: session)
                DataWorkspace(session: session, editing: editing, players: session.players, context: context)
            }, size: CGSize(width: 320, height: 400),
            name: "shared-inventory-preview")
        try assertAction("Apply · Return", in: form)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        EditorCommand.apply.perform(in: session)
        await editing.waitForAction()
        let changed = try await editing.document.column(point.column)
        let chest = try XCTUnwrap(changed?.blockEntities.first { $0.position == point })
        XCTAssertEqual(chest.data["CustomChest"], .long(123))
        XCTAssertEqual(chest.data["Items"]?.items.first?["Slot"], .byte(17))
        XCTAssertEqual(chest.data["Items"]?.items.first?["count"], .int(6))
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testTemplatePlacementRemainsVisibleInEveryFormAndUsesPendingInput() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        individual.editorShown = true
        draft.count.edit("bad")
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            for tab in DataEditorTab.allCases {
                individual.editorTab = tab
                let host = try await layout(
                    TemplateFieldsPanel(session: session, editing: editing, individual: individual).frame(width: size.width, height: size.height), size: size,
                    name: "template-actions-\(tab.rawValue)-\(Int(size.width))")
                let hints = hints(in: host)
                for title in ["Validate copy\n", "Place in structure\n", "Discard item copy\n"] {
                    let hint = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(title) == true })
                    XCTAssertTrue(host.bounds.contains(hint.convert(hint.bounds, to: host)))
                }
                let place = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Place in structure\n") == true })
                XCTAssertTrue(place.accessibilityHelp()?.contains(session.documentContextTitle) == true)
                if size.width == 1040, tab == .properties {
                    individual.place(in: session)
                    await individual.waitUntilIdle()
                    XCTAssertTrue(session.templateFieldsShown)
                    XCTAssertEqual(individual.editorTab, .properties)
                    XCTAssertEqual(draft.count.text, "bad")
                    XCTAssertNil(editing.preview)
                    XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
                }
            }
        }
        individual.editorShown = false
        let preview = try await layout(
            TemplateFieldsPanel(session: session, editing: editing, individual: individual), size: CGSize(width: 320, height: 444),
            name: "template-preview-shared-actions")
        XCTAssertNotNil(hints(in: preview).first { $0.accessibilityHelp()?.hasPrefix("Place in structure\n") == true })
        individual.editorShown = true
        individual.editorTab = .nbt
        draft.count.edit("7")
        guard case .compound(var root) = try SNBT.decode(draft.value.text) else { return XCTFail("Item template") }
        root["Foreign"] = .long(84)
        draft.value.text = try SNBT.encode(.compound(root))
        let form = try await layout(
            TemplateFieldsPanel(session: session, editing: editing, individual: individual), size: CGSize(width: 320, height: 444),
            name: "template-nbt-place-pending-input")
        try assertAction("Place in structure", in: form)
        individual.place(in: session)
        await individual.waitUntilIdle()
        XCTAssertNil(session.toolWorkspace)
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        let copy = try XCTUnwrap(editing.paintClipboard?.entities?.first)
        XCTAssertEqual(copy["Foreign"], .long(84))
        XCTAssertEqual(copy["Item"]?["count"], .int(7))
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        editing.brushModel.applyImmediately = false
        let ray = fixture.ray(8.5)
        XCTAssertTrue(editing.beginStructureStroke(ray))
        editing.releaseStructureStroke(ray)
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview?.placement)
        XCTAssertTrue(editing.moveEntityPreview(to: SIMD3(8.5, 2, 3.5)))
        editing.apply()
        await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testSharedDataRemovalKeepsTheBlockAndOtherEntitiesAndRejectsAnOldForm() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForDataChange()
        let old = try XCTUnwrap(session.dataEditor)
        session.closeDataEditor()
        session.openDataEditor()
        await editing.waitForDataChange()
        session.previewDataRemoval(old)
        await editing.waitForDataChange()
        XCTAssertNil(editing.preview)
        let context = try XCTUnwrap(session.dataEditor)
        let form = try await layout(
            DataWorkspace(session: session, editing: editing, players: session.players, context: context), size: CGSize(width: 320, height: 400),
            name: "shared-data-remove-preview")
        XCTAssertFalse(hints(in: form).contains { $0.accessibilityHelp()?.hasPrefix("Preview removing") == true })
        session.previewDataRemoval(context)
        await editing.waitForDataChange()
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        editing.apply()
        await editing.waitForAction()
        let removed = try await editing.document.column(point.column)
        XCTAssertEqual(removed?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15).name, "minecraft:chest")
        XCTAssertFalse(removed?.blockEntities.contains { $0.position == point } == true)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(point.column)
        XCTAssertEqual(restored?.blockEntities.first { $0.position == point }?.data["CustomChest"], .long(99))
        session.closeDataEditor()
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(entity)
        await editing.waitForSelection()
        session.openDataEditor(entities: true)
        await editing.waitForDataChange()
        session.previewDataRemoval(try XCTUnwrap(session.dataEditor))
        await editing.waitForDataChange()
        XCTAssertNotNil(editing.preview)
        editing.cancel()
        await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.isDirty)
        session.previewDataRemoval(try XCTUnwrap(session.dataEditor))
        await editing.waitForDataChange()
        editing.apply()
        await editing.waitForAction()
        let entities = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(entities?.entities.count, (fixture.value.entities ?? []).count - 1)
        XCTAssertFalse(entities?.entities.contains { $0.data["UUID"] == entity.data["UUID"] } == true)
        editing.undo()
        await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    private func layout<V: View>(_ view: V, size: CGSize, name: String) async throws -> NSView {
        let host = NSHostingView(
            rootView: view.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light)
                .buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle()).hoverHints())
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(origin: .zero, size: size)
        await waitForLayout(host)
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
        }
        return host
    }

    private func hints(in view: NSView) -> [HoverHintTarget] {
        if let hint = view as? HoverHintTarget { return [hint] }
        return view.subviews.flatMap { hints(in: $0) }
    }

    private func assertAction(_ title: String, in view: NSView) throws {
        let hint = try XCTUnwrap(hints(in: view).first { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true }, title)
        let frame = hint.convert(hint.bounds, to: view)
        XCTAssertTrue(view.bounds.contains(frame), title + " · \(frame) within \(view.bounds)")
    }
}
