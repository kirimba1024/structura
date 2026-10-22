import TestSupport
import Formats
import DataEditing
import Editing
import Inspection
import Analysis
import Voxel
import Meshing
import MapsCore
import WorldModel
import Assets
import Document
import Streaming
import Rendering
import PixelUI
import DataUI
import AppKit
import Metal
import SwiftUI
import XCTest
import simd
@testable import Shell

@MainActor final class EditorTourTests: XCTestCase {
    private var session: DocumentSession!
    private var host: NSHostingView<WorkspaceView>!
    private var size = CGSize(width: 1480,height: 800)
    private var scale = 2.0
    private var output: URL!
    private var log: [String] = []
    private var records: [[String: Any]] = []
    private var pointer: SIMD2<Double>?
    private var persistentHost = false
    private var tourWorld: URL!
    private var tourMaterials: MaterialLibrary!
    private var savedNBT: [String: NBT] = [:]
    private var sourceEntity: WorldEntity?
    private var expectedEntity: WorldEntity?
    private var inventorySlot = 0
    private var acceptedInventory: NBT?


    func testTour() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let script = environment["STRUCTURA_TOUR"] else { throw XCTSkip("Set STRUCTURA_TOUR to a tour script") }
        let data = try Data(contentsOf: URL(fileURLWithPath: script))
        let tour = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        output = URL(fileURLWithPath: try XCTUnwrap(tour["output"] as? String))
        try FileManager.default.createDirectory(at: output,withIntermediateDirectories: true)
        if let value = tour["size"] as? [Double] { size = CGSize(width: value[0],height: value[1]) }
        if let value = tour["scale"] as? Double { scale = value }
        persistentHost = tour["persistentHost"] as? Bool ?? false
        let only = (tour["only"] as? [String]).map(Set.init)
        PixelUI.registerFonts()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tour-"+UUID().uuidString)
        try FileManager.default.createDirectory(at: root,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        session = DocumentSession(options: try LaunchOptions(["--no-cache","--logs",root.path]))
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let world = URL(fileURLWithPath: try XCTUnwrap(tour["world"] as? String))
        tourWorld = world; tourMaterials = materials
        let started = Date()
        session.open(world,preparedMaterials: materials)
        await session.waitForOpening()
        XCTAssertNotNil(session.editing,session.details)
        note("opened in \(Int(Date().timeIntervalSince(started)*1000)) ms · \(session.status) · \(session.details)")
        mount()
        try await settle(800)
        for case let shot as [String: Any] in tour["shots"] as? [Any] ?? [] {
            let name = try XCTUnwrap(shot["name"] as? String)
            if let only,!only.contains(name) { continue }
            let begun = Date()
            var failures: [String] = []
            for case let step as [String: Any] in shot["steps"] as? [Any] ?? [] {
                do { try await perform(step) } catch {
                    let failure = "\(step["op"] ?? "?"): \(error)"
                    failures.append(failure)
                    note("\(name): step failed: \(failure)")
                }
            }
            if shot["nowait"] as? Bool == true { try await Task.sleep(for: .milliseconds((shot["settle"] as? Int) ?? 300)); host.layoutSubtreeIfNeeded() }
            else { try await settle((shot["settle"] as? Int) ?? 600) }
            try await capture(name)
            let terrainStatus = await session.coordinator?.statistics()
            records.append(["name": name,"status": failures.isEmpty ? "captured" : "step_failed","step_errors": failures,
                "state": state(),"image": name+".png","seconds": Date().timeIntervalSince(begun),
                "camera": [session.camera.position.x,session.camera.position.y,session.camera.position.z],
                "terrain_loaded": terrainStatus?.loaded ?? 0,"terrain_missing": terrainStatus?.missing ?? 0,
                "terrain_requested": terrainStatus?.requested ?? 0,"terrain_active": terrainStatus?.active ?? 0,
                "terrain_errors": terrainStatus?.errors ?? []])
            try JSONSerialization.data(withJSONObject: records,options: [.prettyPrinted,.sortedKeys]).write(to: output.appendingPathComponent("frames.json"))
            try log.joined(separator: "\n").write(to: output.appendingPathComponent("tour.log"),atomically: true,encoding: .utf8)
            note("\(name): terrain \((terrainStatus?.loaded ?? 0)+(terrainStatus?.missing ?? 0))/\(terrainStatus?.requested ?? 0) · \(Int(Date().timeIntervalSince(begun)*1000)) ms · camera \(session.camera.position) yaw \(session.camera.yaw) pitch \(session.camera.pitch) · \(state())")
        }
        for issue in session.issues.issues { note("issue: \(issue.text)") }
        try log.joined(separator: "\n").write(to: output.appendingPathComponent("tour.log"),atomically: true,encoding: .utf8)
        XCTAssertTrue(records.allSatisfy { ($0["step_errors"] as? [String] ?? []).isEmpty },"Tour steps or palette assertions failed; see frames.json")
        await session.shutdown()
    }

    private func mount() {
        host = NSHostingView(rootView: WorkspaceView(session: session))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(origin: .zero,size: size)
        host.layoutSubtreeIfNeeded()
    }

    private func note(_ text: String) { log.append(text); print("TOUR "+text) }

    private func state() -> String {
        guard let editing = session.editing else { return "no document" }
        var parts = ["tool \(editing.brushModel.pointerTool.rawValue)","status \(editing.statusModel.message)"]
        if let selection = editing.selection { parts.append("selection \(selection.lower)…\(selection.upper)") }
        if let entity = editing.selectedEntity { parts.append("entity \(entity.id)") }
        if editing.preview != nil { parts.append("preview \(editing.preview?.label ?? "")") }
        if !session.hoverLabel.isEmpty { parts.append("hover \(session.hoverLabel)") }
        return parts.joined(separator: " · ")
    }

    private func vector(_ value: Any?) throws -> SIMD3<Double> {
        let list = try XCTUnwrap(value as? [Double])
        return SIMD3(list[0],list[1],list[2])
    }

    private func block(_ value: Any?) throws -> BlockPosition {
        let v = try vector(value)
        return BlockPosition(x: Int(floor(v.x)),y: Int(floor(v.y)),z: Int(floor(v.z)))
    }

    private var viewport: MetalViewport? { find(MetalViewport.self,in: host).first }

    private func find<T: NSView>(_ type: T.Type,in view: NSView) -> [T] {
        var result: [T] = []
        for child in view.subviews {
            if let match = child as? T { result.append(match) }
            result += find(type,in: child)
        }
        return result
    }

    private func camera(for viewport: MetalViewport) -> CameraSnapshot {
        CameraSnapshot(position: session.camera.position,forward: session.camera.forward,aspect: Float(max(1,viewport.bounds.width)/max(1,viewport.bounds.height)),inputAt: nil)
    }

    private func configured(_ base: BlockRay) -> BlockRay {
        var ray = base
        ray.placementLook = SIMD3<Double>(session.camera.forward)
        ray.terrain = session.editing?.usesTerrainBrush == true
        ray.terrainGuide = session.editing?.exportMaterials?.guide
        ray.visible = session.sceneFilter
        ray.skipsContainingSolid = true
        if let materials = session.editing?.exportMaterials {
            ray.isOpaqueVolume = { state in
                let block = RenderBlock(state: state,materials: materials)
                return block.kind == 0 && block.occlusion.allSatisfy { $0 == .full }
            }
        }
        if let mask = session.editing?.isolationMask,mask.entity != nil { ray.entityVisible = { mask.containsEntity($0) } }
        if let editing = session.editing,editing.brushModel.pointerTool != .select { ray.maximumDistance = Double(TerrainRange.blocks*2) }
        ray.additionalEntities = session.scenePlayer.entity.map { [$0] } ?? []
        ray.bounds = session.editing?.editingBounds
        if let shapes = session.entityShapes { ray.entityShape = { try await shapes.shape($0) } }
        return ray
    }

    private func ray(_ step: [String: Any]) throws -> BlockRay {
        let viewport = try XCTUnwrap(viewport)
        let snapshot = camera(for: viewport)
        if let target = step["toward"] {
            let point = try vector(target),direction = SIMD3<Float>(point-session.camera.position),depth = simd_dot(direction,snapshot.forward)
            let x = Double(simd_dot(direction,snapshot.right)/(depth*CameraSnapshot.tangent*snapshot.aspect)),y = Double(simd_dot(direction,snapshot.up)/(depth*CameraSnapshot.tangent))
            pointer = SIMD2((x+1)/2,1-(y+1)/2)
            return configured(snapshot.ray(x: x,y: y))
        }
        let at = try XCTUnwrap(step["at"] as? [Double])
        pointer = SIMD2(at[0],at[1])
        return configured(snapshot.ray(x: at[0]*2-1,y: (1-at[1])*2-1))
    }

    private func aim(from eye: SIMD3<Double>,to target: SIMD3<Double>) {
        let forward = simd_normalize(target-eye)
        session.camera.yaw = atan2(-forward.x,forward.z)*180/Double.pi
        session.camera.pitch = asin(-forward.y)*180/Double.pi
        session.moveCamera(to: eye)
    }

    private func perform(_ step: [String: Any]) async throws {
        let op = try XCTUnwrap(step["op"] as? String)
        let editing = try XCTUnwrap(session.editing)
        switch op {
        case "camera":
            if let yaw = step["yaw"] as? Double { session.camera.yaw = yaw }
            if let pitch = step["pitch"] as? Double { session.camera.pitch = pitch }
            if let position = step["pos"] { session.moveCamera(to: try vector(position)) }
            if let target = step["target"] { aim(from: try vector(step["eye"] ?? [session.camera.position.x,session.camera.position.y,session.camera.position.z]),to: try vector(target)) }
            try await terrain()
        case "fly": session.input.active = true; session.startLooking()
        case "cursor": session.input.active = true; session.startSelecting()
        case "hover":
            let ray = try ray(step)
            session.hover(ray); editing.trackPlacement(ray)
        case "pointer": pointer = (step["at"] as? [Double]).map { SIMD2($0[0],$0[1]) }
        case "selectPlayer": session.scenePlayer.selectDisplayed(editing: editing); await session.scenePlayer.waitUntilIdle()
        case "pick": session.pickTarget(try ray(step),extending: step["extend"] as? Bool ?? false)
        case "selectBox": editing.select(BlockSelection(try block(step["a"]),try block(step["b"])))
        case "selectBlock": editing.choose(try block(step["block"]),extending: false)
        case "selectEntityAt": editing.selectCreature(at: try block(step["block"]))
        case "tool": session.choosePointerTool(try XCTUnwrap(PointerTool(rawValue: try XCTUnwrap(step["name"] as? String))))
        case "material": editing.chooseMaterial(try XCTUnwrap(step["name"] as? String))
        case "brush":
            if let radius = step["radius"] as? Int { editing.brushModel.brushRadius = radius }
            if let shape = step["shape"] as? String { editing.brushModel.brushShape = try XCTUnwrap(BrushShape(rawValue: shape)) }
            if let place = step["place"] as? Bool { editing.brushModel.placeBlocks = place }
        case "immediate": editing.setApplyImmediately(step["value"] as? Bool ?? true)
        case "fill": if let name = step["material"] as? String { editing.chooseMaterial(name) }; editing.propose(erase: false)
        case "erasePreview": editing.propose(erase: true)
        case "replace":
            editing.materialModel.replaceIdentifier = try XCTUnwrap(step["from"] as? String)
            if let mode = step["match"] as? String { editing.materialModel.replaceMatch = try XCTUnwrap(ReplaceMatchMode(rawValue: mode)) }
            editing.chooseMaterial(try XCTUnwrap(step["to"] as? String))
            editing.propose(erase: false,replace: true)
        case "copy":
            let intent: CopyIntent = switch step["intent"] as? String ?? "copy" { case "move": .move; case "duplicate": .duplicate; case "stamp": .stamp; default: .copy }
            editing.copy(intent)
        case "paste": editing.paste()
        case "turn": editing.transform(mirror: step["mirror"] as? Bool ?? false,quarters: step["quarters"] as? Int ?? 1)
        case "apply": editing.apply()
        case "cancel": _ = session.cancelGhost()
        case "isolate": session.isolateSelection()
        case "world": session.showWorld()
        case "frame": session.frameSelection(); await session.waitForFraming()
        case "search":
            session.openSearch()
            let search = editing.search
            if let kind = step["kind"] as? String { search.kind = try XCTUnwrap(ObjectSearchKind(rawValue: kind)) }
            search.text = step["text"] as? String ?? ""
            if let scope = step["scope"] as? String { search.scope = try XCTUnwrap(ObjectSearchScope(rawValue: scope)) }
            search.find(selection: editing.selection,cells: editing.selectedCells,center: session.camera.position,playersWorld: session.players.world,dimension: session.dimensionID,documentRevision: editing.documentRevision)
            await search.waitUntilIdle()
            if let index = step["choose"] as? Int,index < search.rows.count { search.chosen = search.rows[search.rows.startIndex+index] }
        case "map":
            if let name = step["projection"] as? String { session.openMap(try XCTUnwrap(MapProjection(rawValue: name))) }
            else { session.toggleMap() }
        case "panels": session.toggleSidePanels()
        case "lighting": session.lightingShown = step["shown"] as? Bool ?? true
        case "view":
            var current = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(session.viewOptions)) as? [String: Any])
            for (key,value) in try XCTUnwrap(step["set"] as? [String: Any]) { current[key] = value is NSNull ? nil : value }
            session.viewOptions = try JSONDecoder().decode(ViewOptions.self,from: JSONSerialization.data(withJSONObject: current))
        case "clip": session.clipMode = try XCTUnwrap(ClipMode(rawValue: try XCTUnwrap(step["mode"] as? String)))
        case "data":
            let tab = try XCTUnwrap(DataEditorTab(rawValue: step["tab"] as? String ?? "Properties"))
            session.openDataEditor(entities: step["entities"] as? Bool ?? false,tab: tab)
        case "tools": session.openTools(try XCTUnwrap(ToolSection(rawValue: try XCTUnwrap(step["section"] as? String))))
        case "palette": session.choosePaletteTab(try XCTUnwrap(ScenePaletteTab(rawValue: try XCTUnwrap(step["tab"] as? String))))
        case "chooseResource":
            let kind = try XCTUnwrap(IndividualKind(rawValue: try XCTUnwrap(step["kind"] as? String)))
            session.choosePalette(try XCTUnwrap(step["id"] as? String),kind: kind)
            await session.palettePlacement.wait()
        case "expectPalette":
            var failures: [String] = []
            if let expected = step["tab"] as? String,session.paletteTab.rawValue != expected { failures.append("tab: \(session.paletteTab.rawValue), expected \(expected)") }
            if let expected = step["tool"] as? String,editing.brushModel.pointerTool.rawValue != expected { failures.append("tool: \(editing.brushModel.pointerTool.rawValue), expected \(expected)") }
            if let expected = step["material"] as? String,editing.materialModel.blockIdentifier != expected { failures.append("material: \(editing.materialModel.blockIdentifier), expected \(expected)") }
            if let expected = step["stamping"] as? Bool,editing.isStamping != expected { failures.append("stamping: \(editing.isStamping), expected \(expected)") }
            if let expected = step["prompt"] as? String,(session.palettePrompt ?? "") != expected { failures.append("prompt: \(session.palettePrompt ?? "nil"), expected \(expected)") }
            let state = await editing.document.status()
            if state.isDirty || state.canUndo { failures.append("Palette navigation introduced accepted changes or Undo") }
            if let expected = step["sceneGhost"] as? Bool {
                let view = try XCTUnwrap(viewport),target = try texture(width: 64,height: 64)
                let frame = view.sceneFrame(texture: target,camera: camera(for: view))
                let hasGhost = frame.brush != nil || frame.preview != nil
                if hasGhost != expected { failures.append("scene ghost: \(hasGhost), expected \(expected)") }
            }
            if !failures.isEmpty { throw NSError(domain: "tour.palette",code: 2,userInfo: [NSLocalizedDescriptionKey: failures.joined(separator: "; ")]) }
        case "player":
            await session.players.loadIfNeeded()
            if let player = session.players.players.first {
                session.goToPlayer(player); await session.waitForPlayerGeometry()
            } else { note("no player profiles") }
        case "escape":
            for _ in 0..<(step["times"] as? Int ?? 1) { session.escapeWorkspace(); try await settle(100) }
        case "reset":
            pointer = nil
            _ = session.cancelGhost()
            if editing.isolation != nil { session.showWorld() }
            session.lightingShown = false
            if !session.sidePanelsShown { session.toggleSidePanels() }
            session.showWorkspace(.scene)
            session.choosePointerTool(.select)
            session.clearSelection()
            session.clearHover()
            session.clipMode = .off
            try await settle(100)
        case "selectInventorySlot", "setInventoryFields", "removeInventoryItem":
            let point = try block(step["block"])
            let draft = try XCTUnwrap(editing.objectModel.drafts.current(.block(point)))
            let root = try SNBT.decode(draft.text)
            let entries = Dictionary(uniqueKeysWithValues: try InventoryEditing.items(root,key: "Items").map { ($0["Slot"]!.integer!,$0) })
            let input = draft.inventory.editor(key: "Items",path: [],dataVersion: editing.objectModel.inspectedDataVersion)
            if op == "selectInventorySlot" {
                input.select(step["slot"] as? Int,entries: entries,source: draft.text,key: "Items",path: [],dataVersion: editing.objectModel.inspectedDataVersion,acceptance: "Save changes saves these items.",current: { editing.objectModel.objectNBT },accept: { editing.objectModel.objectNBT = $0 })
                await input.waitUntilIdle()
            } else if op == "removeInventoryItem" {
                input.update(0,source: draft.text,key: "Items",path: [],dataVersion: editing.objectModel.inspectedDataVersion,acceptance: "Save changes saves these items.",current: { editing.objectModel.objectNBT },accept: { editing.objectModel.objectNBT = $0 })
                await input.waitUntilIdle()
            } else {
                if let value = step["item"] as? String { input.item = value }
                if let value = step["countText"] as? String { input.countText = value }
            }
            note("INPUT slot \(input.selected) · \(input.item) × \(input.countText) · \(input.message)")
        case "applyData":
            session.acceptDataEditorChanges(try XCTUnwrap(session.activeDataContext),saving: false)
            await session.waitForDataAcceptance()
        case "expectSelectedSlot":
            let point = try block(step["block"])
            let draft = try XCTUnwrap(editing.objectModel.drafts.current(.block(point)))
            let input = draft.inventory.editor(key: "Items",path: [],dataVersion: editing.objectModel.inspectedDataVersion)
            let expected = try XCTUnwrap(step["slot"] as? Int)
            guard input.selected == expected else { throw WorldError.invalid("Selected slot reset from \(expected) to \(input.selected)") }
            note("CHECK selected slot \(expected)")
        case "expectFeedbackClear":
            guard !editing.statusModel.fileMessage.contains("Enter a whole number"),!editing.statusModel.fileMessage.contains("resource identifier") else { throw WorldError.invalid("Old refusal still shown: \(editing.statusModel.fileMessage)") }
        case "expectStoredSlot":
            let point = try block(step["block"])
            let root: NBT
            if step["draft"] as? Bool == true {
                root = try SNBT.decode(try XCTUnwrap(editing.objectModel.drafts.current(.block(point))).text)
            } else {
                let column = try await editing.document.column(point.column)
                root = try XCTUnwrap(column?.blockEntities.first { $0.position == point }?.data)
            }
            let slot = try XCTUnwrap(step["slot"] as? Int)
            let value = try InventoryEditing.items(root,key: "Items").first { $0["Slot"]?.integer == slot }
            if step["absent"] as? Bool == true { guard value == nil else { throw WorldError.invalid("Removed slot is still stored") } }
            else {
                guard value?["id"]?.text == step["item"] as? String,ItemStackSchema.countTag(in: value)?.integer == step["count"] as? Int else { throw WorldError.invalid("Stored slot value differs") }
            }
            note("CHECK stored slot \(slot): \(String(describing: value))")
        case "expectInput":
            let point = try block(step["block"])
            let draft = try XCTUnwrap(editing.objectModel.drafts.current(.block(point)))
            let input = draft.inventory.editor(key: "Items",path: [],dataVersion: editing.objectModel.inspectedDataVersion)
            if let value = step["item"] as? String,input.item != value { throw WorldError.invalid("Inventory input item was lost") }
            if let value = step["countText"] as? String,input.countText != value { throw WorldError.invalid("Inventory quantity input was lost") }
            if let value = step["dirty"] as? Bool,draft.isDirty != value { throw WorldError.invalid("Inventory draft dirty state differs") }
            note("CHECK input retained (input.item) × (input.countText), dirty (draft.isDirty)")
        case "rejectInvalidSave":
            guard tourWorld.path.contains("/scratchpad/world-a-copy-") else { throw WorldError.invalid("Only temporary copies may be saved") }
            let before = await editing.document.status()
            guard EditorCommand.save.enabled(in: session) else { throw WorldError.invalid("Save is unexpectedly unavailable before validation") }
            EditorCommand.save.perform(in: session)
            await session.waitForDataAcceptance()
            await editing.waitForDataChange()
            let after = await editing.document.status()
            guard before.revision == after.revision,!after.isDirty,!after.canUndo,editing.objectModel.drafts.isDirty,!editing.statusModel.fileMessage.isEmpty else { throw WorldError.invalid("Invalid input was accepted, lost, or refused without an explanation") }
            note("CHECK invalid Save refused, revision unchanged, pending input retained, reason: (editing.statusModel.fileMessage)")
        case "discardInput": editing.inspectBlock(reload: true)
        case "expectSavedCaptionCleared":
            guard !editing.statusModel.fileMessage.contains("Saved") else { throw WorldError.invalid("Stale Saved caption remains after Undo") }
            note("CHECK old successful Save caption cleared")
        case "expectPlacementName":
            guard editing.placementName == step["name"] as? String else { throw WorldError.invalid("Unexpected placement name: (editing.placementName)") }
            note("CHECK placement name (editing.placementName)")
        case "expectEntityHistory":
            let entry = try XCTUnwrap(editing.statusModel.history.entries.last)
            guard !entry.countsBlocks,!entry.summary.contains("blocks"),!EditorCommand.undo.hint(in: editing).contains("blocks") else { throw WorldError.invalid("Entity history still claims blocks") }
            note("CHECK history (entry.summary)")
        case "inspectAgreement":
            try await settle(800)
            let point = try block(step["block"])
            let column = try await editing.document.column(point.column)
            let actual = try XCTUnwrap(column?.blockEntities.first { $0.position == point }?.data)
            let draft = try XCTUnwrap(editing.objectModel.drafts.current(.block(point)))
            let shown = try SNBT.decode(draft.text)
            try SNBT.encode(shown).write(to: output.appendingPathComponent("inspector-after-undo.snbt"),atomically: true,encoding: .utf8)
            try SNBT.encode(actual).write(to: output.appendingPathComponent("document-after-undo.snbt"),atomically: true,encoding: .utf8)
            note("CHECK inspector/document equality \(shown == actual), draft dirty \(draft.isDirty), inventory input changes \(draft.inventory.hasChanges), draft revision \(draft.revision), document revision \(editing.documentRevision)")
            guard shown == actual else { throw WorldError.invalid("Inspector typed NBT does not match the accepted document after Undo") }
        case "redo": editing.redo()
        case "rememberNBT":
            let point = try block(step["block"]),key = try XCTUnwrap(step["key"] as? String)
            let column = try await editing.document.column(point.column)
            let root = try XCTUnwrap(column?.blockEntities.first { $0.position == point }?.data)
            savedNBT[key] = root
            try SNBT.encode(root).write(to: output.appendingPathComponent(key+".snbt"),atomically: true,encoding: .utf8)
            if key == "chest-after" { acceptedInventory = root }
        case "inventoryInput":
            let point = try block(step["block"])
            let draft = try XCTUnwrap(editing.objectModel.drafts.current(.block(point)))
            let root = try SNBT.decode(draft.text)
            let entries = Dictionary(uniqueKeysWithValues: try InventoryEditing.items(root,key: "Items").map { ($0["Slot"]!.integer!, $0) })
            inventorySlot = step["slot"] as? Int ?? (0..<27).first { entries[$0] == nil } ?? 0
            let input = draft.inventory.editor(key: "Items",path: [],dataVersion: editing.objectModel.inspectedDataVersion)
            input.choose(inventorySlot,entries: entries)
            input.item = step["item"] as? String ?? "minecraft:diamond"; input.countText = step["countText"] as? String ?? "7"
            note("inventory input slot \(inventorySlot) · \(input.item) × \(input.countText)")
        case "nbtPreview": editing.proposeNBT()
        case "expectNBT":
            let point = try block(step["block"]),key = try XCTUnwrap(step["key"] as? String)
            let column = try await editing.document.column(point.column)
            let actual = try XCTUnwrap(column?.blockEntities.first { $0.position == point }?.data)
            let expected = try XCTUnwrap(savedNBT[key])
            guard actual == expected else { throw WorldError.invalid("NBT differs from checkpoint \(key)") }
            note("CHECK typed NBT matches \(key)")
        case "expectInventory":
            let point = try block(step["block"])
            let column = try await editing.document.column(point.column)
            let actual = try XCTUnwrap(column?.blockEntities.first { $0.position == point }?.data)
            let original = try XCTUnwrap(savedNBT["chest-before"])
            guard case .compound(var before) = original,case .compound(var after) = actual else { throw WorldError.invalid("Chest NBT must be a compound") }
            before.removeValue(forKey: "Items"); after.removeValue(forKey: "Items")
            guard before == after else { throw WorldError.invalid("Inventory edit changed unrelated typed chest fields") }
            let entries = try InventoryEditing.items(actual,key: "Items")
            let changed = try XCTUnwrap(entries.first { $0["Slot"]?.integer == inventorySlot })
            guard changed["id"] == .string("minecraft:diamond"),changed["count"] == .int(7),changed["Slot"] == .byte(Int8(inventorySlot)) else { throw WorldError.invalid("Inventory ID, count or Slot type is incorrect") }
            let otherBefore = try InventoryEditing.items(original,key: "Items").filter { $0["Slot"]?.integer != inventorySlot }
            guard entries.filter({ $0["Slot"]?.integer != inventorySlot }) == otherBefore else { throw WorldError.invalid("Inventory edit changed other stored slots") }
            note("CHECK diamond × 7 at slot \(inventorySlot), other slots and typed chest fields retained")
        case "expectStatus":
            let state = await editing.document.status()
            let observed = ["dirty":state.isDirty,"undo":state.canUndo,"redo":state.canRedo,"preview":editing.preview != nil]
            for (key,value) in observed {
                if let expected = step[key] as? Bool,expected != value { throw WorldError.invalid("Status \(key) = \(value), expected \(expected)") }
            }
            note("CHECK status \(observed)")
        case "saveCopy":
            guard tourWorld.path.contains("/scratchpad/world-a-copy-"),!tourWorld.resolvingSymlinksInPath().path.contains("Application Support") else { throw WorldError.invalid("Save is restricted to the temporary world copy") }
            guard EditorCommand.save.enabled(in: session) else { throw WorldError.invalid(EditorCommand.save.disabledReason(in: session) ?? "Save is disabled") }
            EditorCommand.save.perform(in: session)
            await session.waitForDataAcceptance()
            await editing.waitForDataChange()
            let status = await editing.document.status()
            guard !status.isDirty else { throw WorldError.invalid("Save did not reach a clean state: \(editing.statusModel.fileMessage)") }
            let changed = await editing.document.savedFiles
            note("CHECK saved files \(changed)")
        case "reopenCopy":
            guard !(await editing.document.status()).isDirty,!editing.objectModel.drafts.isDirty else { throw WorldError.invalid("Refuse reopen with unsaved changes") }
            await session.shutdown()
            session = DocumentSession(options: try LaunchOptions(["--no-cache","--logs",output.appendingPathComponent("reopen-logs-"+UUID().uuidString).path]))
            session.open(tourWorld,preparedMaterials: tourMaterials)
            await session.waitForOpening()
            guard session.editing != nil else { throw WorldError.invalid("Reopen failed: \(session.details)") }
            mount()
        case "rememberEntity":
            sourceEntity = try XCTUnwrap(editing.selectedEntity)
            let source = try XCTUnwrap(sourceEntity)
            try SNBT.encode(source.data).write(to: output.appendingPathComponent("entity-before.snbt"),atomically: true,encoding: .utf8)
            note("entity baseline \(source.position) · \(source.data["UUID"]!)")
        case "entityPose":
            let source = try XCTUnwrap(sourceEntity)
            session.entityTransform.activate(.move,in: session)
            var pose = EntityPose(source)
            pose.position += SIMD3(20.375,1.125,-0.625)
            pose.yaw += 90; pose.pitch = 25
            expectedEntity = try EntityTransform.applying(pose,to: source)
            session.entityTransform.update(pose,in: session)
            await session.entityTransform.waitUntilIdle()
            try SNBT.encode(try XCTUnwrap(expectedEntity).data).write(to: output.appendingPathComponent("entity-expected.snbt"),atomically: true,encoding: .utf8)
        case "expectEntity":
            let source = try XCTUnwrap(sourceEntity)
            let expected = step["moved"] as? Bool == true ? try XCTUnwrap(expectedEntity) : source
            let addresses = Set([try BlockPosition.containing(source.position).column,try BlockPosition.containing(try XCTUnwrap(expectedEntity).position).column])
            var found: [WorldEntity] = []
            for address in addresses {
                let column = try await editing.document.column(address)
                found += column?.entities.filter { $0.data["UUID"] == source.data["UUID"] } ?? []
            }
            guard found.count == 1,found.first?.data == expected.data else { throw WorldError.invalid("Entity UUID, pose, typed fields or occurrence count differs from expected: \(found.count)") }
            note("CHECK entity exactly once, UUID and typed NBT retained, position \(expected.position)")
        case "selectRememberedEntity":
            let expected = step["moved"] as? Bool == true ? try XCTUnwrap(expectedEntity) : try XCTUnwrap(sourceEntity)
            let column = try await editing.document.column(try BlockPosition.containing(expected.position).column)
            let entity = try XCTUnwrap(column?.entities.first { $0.data["UUID"] == expected.data["UUID"] })
            editing.select(entity)
        case "frameRememberedEntity":
            let expected = step["moved"] as? Bool == true ? try XCTUnwrap(expectedEntity) : try XCTUnwrap(sourceEntity)
            aim(from: expected.position+SIMD3(-12,6,-8),to: expected.position+SIMD3(0,1,0))
            try await terrain()
        case "sliceMap":
            let projection = try XCTUnwrap(MapProjection(rawValue: try XCTUnwrap(step["projection"] as? String)))
            session.openMap(projection)
            session.maps.chooseMode(.slice)
            session.maps.selectProjection(projection)
            session.maps.setPlane(try XCTUnwrap(step["plane"] as? Int))
            await session.maps.waitUntilIdle()
            let frame = try XCTUnwrap(session.maps.contents[projection]?.frame)
            let geometry = try XCTUnwrap(frame.geometry)
            let plane = try XCTUnwrap(step["plane"] as? Int)
            guard session.maps.mode == .slice,session.maps.projection == projection,geometry.mode == .slice,geometry.projection == projection,geometry.plane == plane else { throw WorldError.invalid("Slice UI state and rendered geometry do not match the requested axis and plane") }
            note("CHECK actual geometry \(geometry.projection.rawValue) · \(geometry.mode.rawValue) · plane \(geometry.plane) · loaded \(frame.loaded)/\(frame.total)")
            guard frame.pixels.contains(where: { $0 != 0 }) else { throw WorldError.invalid("Slice map has no painted pixels") }
            note("CHECK Slice \(projection.rawValue), plane \(session.maps.effectivePlane), pixels \(frame.pixels.count)")
        case "click":
            let ray = try ray(step)
            if session.entityTransform.pickLookTarget(ray,in: session) { break }
            if editing.isStamping { editing.stamp(ray); session.entityDrag.release(ray); break }
            if editing.preview?.isPlacement == true {
                session.entityDrag.begin(ray,editing: editing,session: session)
                editing.confirmPlacement(ray)
                session.entityDrag.release(ray)
                break
            }
            if editing.brushModel.pointerTool == .select {
                let extending = step["extend"] as? Bool ?? false
                if !extending { session.entityDrag.begin(ray,editing: editing,session: session) }
                session.pickTarget(ray,extending: extending)
                session.entityDrag.release(ray)
            } else {
                session.entityDrag.cancel(); session.scenePlayer.clear()
                editing.beginStroke(ray)
                await editing.waitForStroke()
                editing.releaseStroke(ray)
                await editing.waitForStroke()
            }
        case "expectBlocks":
            var failures: [String] = []
            for case let entry as [Any] in step["blocks"] as? [Any] ?? [] {
                let numbers = entry.prefix(3).map { ($0 as? NSNumber)?.doubleValue ?? 0 }
                let point = try block(numbers)
                let actual = try await blockText(point,editing: editing)
                note("BLOCK \(point.x),\(point.y),\(point.z) = \(actual)")
                if entry.count > 3,let expected = entry[3] as? String,!matches(actual,expected) { failures.append("\(point.x),\(point.y),\(point.z): \(actual), expected \(expected)") }
            }
            if !failures.isEmpty { throw NSError(domain: "tour.blocks",code: 3,userInfo: [NSLocalizedDescriptionKey: failures.joined(separator: "; ")]) }
        case "expectBlockEntity":
            let point = try block(step["block"])
            let column = try await editing.document.column(point.column)
            let found = column?.blockEntities.first { $0.position == point }
            note("BE \(point.x),\(point.y),\(point.z) = \(found.map { String((try? SNBT.encode($0.data))?.prefix(500) ?? "?") } ?? "none")")
            if let expected = step["present"] as? Bool,expected != (found != nil) { throw NSError(domain: "tour.be",code: 4,userInfo: [NSLocalizedDescriptionKey: "block entity at \(point) present \(found != nil), expected \(expected)"]) }
        case "logEntities":
            let center = try vector(step["near"]),radius = step["radius"] as? Double ?? 3
            let base = try BlockPosition.containing(center).column
            var lines: [String] = []
            for dx in -1...1 {
                for dz in -1...1 {
                    let column = try await editing.document.column(base.offset(dx,dz))
                    for entity in column?.entities ?? [] where simd_distance(entity.position,center) <= radius {
                        lines.append("\(entity.data["id"].map { "\($0)" } ?? "?") @ \(entity.position) PersistenceRequired \(entity.data["PersistenceRequired"].map { "\($0)" } ?? "absent")")
                    }
                }
            }
            note("ENTITIES near \(center): "+(lines.isEmpty ? "none" : lines.joined(separator: " | ")))
        case "logPreview":
            note("PREVIEW \(editing.preview.map { "\($0.label) \($0.selection.lower)…\($0.selection.upper)" } ?? "none") · status \(editing.statusModel.message)")
        case "snapshotWorld":
            let name = try XCTUnwrap(step["name"] as? String)
            let target = output.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: target)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/cp")
            process.arguments = ["-cR",tourWorld.path,target.path]
            try process.run(); process.waitUntilExit()
            note("SNAPSHOT \(name) exit \(process.terminationStatus)")
        case "undoAll":
            var count = 0
            for _ in 0..<(step["max"] as? Int ?? 60) {
                guard await editing.document.status().canUndo else { break }
                editing.undo(); try await settle(200); count += 1
            }
            note("UNDO ALL \(count)")
        case "redoAll":
            var count = 0
            for _ in 0..<(step["max"] as? Int ?? 60) {
                guard await editing.document.status().canRedo else { break }
                editing.redo(); try await settle(200); count += 1
            }
            note("REDO ALL \(count)")
        case "command":
            let name = try XCTUnwrap(step["name"] as? String)
            let command = try XCTUnwrap(EditorCommand.allCases.first { "\($0)" == name })
            let enabled = command.enabled(in: session)
            note("COMMAND \(name) enabled \(enabled) · title \(command.title(in: editing)) · reason \(command.disabledReason(in: session) ?? "-")")
            if enabled,step["perform"] as? Bool != false { command.perform(in: session) }
        case "searchGo":
            let match = try XCTUnwrap(editing.search.chosen)
            await session.goToSearchResult(match,editing: editing)
            try await terrain()
            note("SEARCH go \(match.name) \(match.block) camera \(session.camera.position) · in block \(try await blockText(try BlockPosition.containing(session.camera.position),editing: editing)) · prefersLook \(session.input.prefersLook)")
        case "searchSelect":
            let match = try XCTUnwrap(editing.search.chosen)
            let selected = await session.selectSearchResult(match,editing: editing)
            note("SEARCH select \(selected) \(match.name) \(match.block)")
        case "searchLog":
            let search = editing.search
            note("SEARCH status \(search.status) · rows \(search.rows.count) · total \(search.result?.matches.count ?? -1) · chosen \(search.chosen.map { "\($0.name) \($0.block)" } ?? "-") · first \(search.rows.prefix(8).map { "\($0.name) \($0.block)" })")
        case "mapClick":
            let point = try block(step["block"])
            session.mapClick(point,teleport: step["teleport"] as? Bool ?? false,exact: step["exact"] as? Bool ?? true,projection: session.maps.projection)
            try await terrain()
            note("MAP click \(point) · camera \(session.camera.position) · selection \(editing.selection.map { "\($0.lower)…\($0.upper)" } ?? "-") · details \(session.details)")
        case "size":
            let value = try XCTUnwrap(step["value"] as? [Double])
            size = CGSize(width: value[0],height: value[1]); mount()
        case "issues":
            let issues = session.issues.issues
            note("ISSUES \(issues.count): "+issues.map(\.text).joined(separator: " | "))
        case "logStatus":
            note("STATUS \(editing.statusModel.message) · file \(editing.statusModel.fileMessage) · details \(session.details) · history \(editing.statusModel.history.entries.map(\.summary)) · hover \(session.hoverLabel)")
        case "cameraBlock":
            note("CAMERA \(session.camera.position) yaw \(session.camera.yaw) pitch \(session.camera.pitch) · in block \(try await blockText(try BlockPosition.containing(session.camera.position),editing: editing))")
        case "logEntitiesFull":
            let center = try vector(step["near"]),radius = step["radius"] as? Double ?? 3
            let base = try BlockPosition.containing(center).column
            var lines: [String] = []
            for dx in -1...1 {
                for dz in -1...1 {
                    let column = try await editing.document.column(base.offset(dx,dz))
                    for entity in column?.entities ?? [] where simd_distance(entity.position,center) <= radius {
                        let passengers = entity.data["Passengers"].map { "\($0)".prefix(120) } ?? "none"
                        lines.append("\(entity.id) @ \(entity.position) UUID \(entity.data["UUID"].map { "\($0)" } ?? "absent") passengers \(passengers) keys \(fieldCount(entity.data))")
                    }
                }
            }
            note("ENTITIES+ near \(center): "+(lines.isEmpty ? "none" : lines.joined(separator: " | ")))
        case "rotateSelection":
            editing.blockTransform.rotate(around: .y,quarters: step["quarters"] as? Int ?? 1,from: editing.blockTransform.rotation,in: editing)
            for _ in 0..<200 where editing.blockTransform.isRunning { try await Task.sleep(for: .milliseconds(50)) }
            note("ROTATE running \(editing.blockTransform.isRunning) · preview \(editing.preview?.label ?? "-") · status \(editing.statusModel.message)")
        case "finishTransform":
            editing.blockTransform.finish(in: editing)
            for _ in 0..<200 where editing.blockTransform.isRunning { try await Task.sleep(for: .milliseconds(50)) }
            note("FINISH preview \(editing.preview?.label ?? "-") · status \(editing.statusModel.message)")
        case "escape1":
            session.escapeWorkspace()
            note("ESC preview \(editing.preview?.label ?? "-") · selection \(editing.selection.map { "\($0.lower)…\($0.upper)" } ?? "-") · tool \(editing.brushModel.pointerTool.rawValue) · status \(editing.statusModel.message)")
        case "placeTo":
            for (key,axis) in [("x",BlockAxis.x),("y",BlockAxis.y),("z",BlockAxis.z)] {
                if let value = step[key] as? Double { editing.setPlacementCoordinate(axis,to: value) }
            }
            note("PLACE to \(String(describing: editing.preview?.selection.lower)) · status \(editing.statusModel.message)")
        case "externalModify":
            let point = try block(step["block"])
            let rx = floorDiv(floorDiv(point.x,16),32),rz = floorDiv(floorDiv(point.z,16),32)
            let file = tourWorld.appendingPathComponent(step["folder"] as? String ?? "region").appendingPathComponent("r.\(rx).\(rz).mca")
            guard file.path.contains("/scratchpad/world-a-copy-") else { throw WorldError.invalid("External modification is limited to scratch copies") }
            let handle = try FileHandle(forUpdating: file)
            let index = (floorDiv(point.x,16) & 31) + 32*(floorDiv(point.z,16) & 31)
            try handle.seek(toOffset: UInt64(4096 + index*4))
            let stamp = UInt32(Date().timeIntervalSince1970)
            try handle.write(contentsOf: withUnsafeBytes(of: stamp.bigEndian) { Data($0) })
            try handle.close()
            note("EXTERNAL modified timestamp of \(file.lastPathComponent) index \(index)")
        case "logBusy":
            note("BUSY busy \(editing.busy) · fileBusy \(editing.fileBusy) · preview \(editing.preview?.label ?? "-") · status \(editing.statusModel.message) · details \(session.details)")
        case "shell":
            let arguments = try XCTUnwrap(step["args"] as? [String]).map { $0.replacingOccurrences(of: "$WORLD",with: tourWorld.path) }
            let process = Process(),pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = ["-I"]+arguments
            process.standardOutput = pipe; process.standardError = pipe
            try process.run(); process.waitUntilExit()
            let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(),encoding: .utf8) ?? ""
            note("SHELL exit \(process.terminationStatus) · \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
        case "undo": editing.undo()
        case "sleep": try await Task.sleep(for: .milliseconds(step["ms"] as? Int ?? 500))
        default: throw NSError(domain: "tour",code: 1,userInfo: [NSLocalizedDescriptionKey: "Unknown op \(op)"])
        }
        if step["nowait"] as? Bool == true { try await Task.sleep(for: .milliseconds(step["sleep"] as? Int ?? 200)); host.layoutSubtreeIfNeeded() }
        else { try await settle(step["settle"] as? Int ?? 150) }
    }

    private func blockText(_ p: BlockPosition,editing: EditingSession) async throws -> String {
        guard let column = try await editing.document.column(p.column) else { return "unloaded" }
        guard let page = column.sections[floorDiv(p.y,16)] else { return "minecraft:air" }
        let state = page.state(p.x & 15,p.y & 15,p.z & 15)
        return state.properties.isEmpty ? state.name : state.name+"["+state.properties.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")+"]"
    }

    private func fieldCount(_ node: NBT) -> Int {
        if case .compound(let values) = node { return values.count }
        return 0
    }

    private func matches(_ actual: String,_ expected: String) -> Bool {
        guard expected.hasPrefix("~") else { return actual == expected }
        return expected.dropFirst().split(separator: ",").allSatisfy { actual.contains($0) }
    }

    private func terrain() async throws {
        guard let coordinator = session.coordinator else { return }
        for _ in 0..<2400 {
            let status = await coordinator.statistics()
            if !status.errors.isEmpty || status.active == 0 && status.loaded+status.missing >= status.requested { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        let status = await coordinator.statistics()
        note("terrain did not settle · \(status.loaded+status.missing)/\(status.requested) active \(status.active)")
    }

    private func settle(_ milliseconds: Int) async throws {
        host.layoutSubtreeIfNeeded()
        if let editing = session.editing {
            await editing.waitForSelection()
            await editing.waitForAction()
            await editing.previewWork.wait()
            await editing.brushHoverWork.wait()
            await editing.placement.waitForTracking()
            await editing.isolationWork.wait()
            await editing.rotationWork.wait()
            await session.inspection.waitUntilIdle()
            await session.waitForFraming()
            try await terrain()
            await editing.projections.waitUntilIdle()
            await session.maps.waitUntilIdle()
            await editing.search.waitUntilIdle()
        }
        try await Task.sleep(for: .milliseconds(milliseconds))
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        host.layoutSubtreeIfNeeded()
    }

    private func texture(width: Int,height: Int) throws -> any MTLTexture {
        let device = try XCTUnwrap(session.device)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: max(1,width),height: max(1,height),mipmapped: false)
        descriptor.usage = [.renderTarget,.shaderRead]; descriptor.storageMode = .shared
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func image(_ texture: any MTLTexture) throws -> CGImage {
        let width = texture.width,height = texture.height
        var pixels = [UInt8](repeating: 0,count: width*height*4)
        texture.getBytes(&pixels,bytesPerRow: width*4,from: MTLRegionMake2D(0,0,width,height),mipmapLevel: 0)
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue|CGImageAlphaInfo.noneSkipFirst.rawValue)
        return try XCTUnwrap(CGImage(width: width,height: height,bitsPerComponent: 8,bitsPerPixel: 32,bytesPerRow: width*4,space: CGColorSpace(name: CGColorSpace.sRGB)!,bitmapInfo: info,provider: provider,decode: nil,shouldInterpolate: false,intent: .defaultIntent))
    }

    private func drawScene(_ viewport: MetalViewport) async throws -> CGImage {
        let camera = camera(for: viewport)
        viewport.updateGizmo(camera: camera)
        let target = try texture(width: Int((viewport.bounds.width*scale).rounded()),height: Int((viewport.bounds.height*scale).rounded()))
        for _ in 0..<3 { _ = try await SceneCapture.pixels(viewport.sceneFrame(texture: target,camera: camera),in: session) }
        return try image(target)
    }

    private func drawModel(_ canvas: NSView) async throws -> CGImage? {
        guard let renderer = session.renderer,let projections = session.editing?.projections,let model = projections.model,canvas.bounds.width > 4,canvas.bounds.height > 4 else { return nil }
        let target = try texture(width: Int((canvas.bounds.width*scale).rounded()),height: Int((canvas.bounds.height*scale).rounded()))
        try await renderer.setModel(model,revision: UInt64(projections.modelRevision))
        let aspect = Float(canvas.bounds.width/canvas.bounds.height)
        let frame = ModelFrame(texture: target,eye: projections.orbit.eye(center: model.center,radius: model.radius,aspect: aspect,projectionTangent: CameraSnapshot.tangent),center: model.center,aspect: aspect,animatedTextures: false,animatedEntities: false,time: 0)
        await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in
            Task { await renderer.drawModel(frame) { done.resume() } }
        }
        return try image(target)
    }

    private func stand(_ image: CGImage,in view: NSView) -> NSImageView {
        let picture = NSImageView(frame: view.bounds)
        picture.image = NSImage(cgImage: image,size: view.bounds.size)
        picture.imageScaling = .scaleAxesIndependently
        picture.imageFrameStyle = .none
        view.addSubview(picture,positioned: .below,relativeTo: nil)
        for layer in view.layer?.sublayers ?? [] where layer is CAMetalLayer { layer.isHidden = true }
        return picture
    }

    private func capture(_ name: String) async throws {
        if !persistentHost { mount() }
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        var stands: [NSImageView] = []
        defer { for picture in stands { picture.removeFromSuperview() } }
        if let editing = session.editing {
            note("\(name) gizmo: viewports \(find(MetalViewport.self,in: host).count) · cursorMode \(session.cursorMode) · displayedPlayer \(session.scenePlayer.entity != nil) · selectedPlayer \(session.scenePlayer.selected != nil) · sceneEntity \(editing.sceneEntity?.id ?? "-") · busy \(editing.busy) · axes \(editing.rotationAxes.count) · stamping \(editing.isStamping)")
        }
        if let viewport {
            stands.append(stand(try await drawScene(viewport),in: viewport))
        }
        for canvas in find(SelectionModelCanvas.self,in: host) {
            if let picture = try await drawModel(canvas) { stands.append(stand(picture,in: canvas)) }
        }
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: Int(size.width*scale),pixelsHigh: Int(size.height*scale),bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds,to: rep)
        if let pointer,let viewport,let context = NSGraphicsContext(bitmapImageRep: rep) {
            let local = NSPoint(x: pointer.x*viewport.bounds.width,y: viewport.isFlipped ? pointer.y*viewport.bounds.height : (1-pointer.y)*viewport.bounds.height)
            let point = viewport.convert(local,to: host),top = host.isFlipped ? point.y : host.bounds.height-point.y
            let cursor = NSCursor.arrow,image = cursor.image,pixels = Double(rep.pixelsWide)/size.width/max(1,Double(context.cgContext.ctm.a))
            if let picture = image.cgImage(forProposedRect: nil,context: context,hints: nil) {
                let width = image.size.width*pixels,height = image.size.height*pixels
                let x = (point.x-cursor.hotSpot.x)*pixels,y = (host.bounds.height-top-(image.size.height-cursor.hotSpot.y))*pixels
                context.cgContext.draw(picture,in: CGRect(x: x,y: y,width: width,height: height))
            }
        }
        if session.lightingShown,let context = NSGraphicsContext(bitmapImageRep: rep) {
            let panelSize = CGSize(width: 328,height: 540)
            let panel = NSHostingView(rootView: SceneLightingControls(session: session).controls.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).disclosureGroupStyle(PixelDisclosureStyle()))
            panel.appearance = NSAppearance(named: .aqua); panel.frame = NSRect(origin: .zero,size: panelSize); panel.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(200)); panel.layoutSubtreeIfNeeded()
            let panelRep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: Int(panelSize.width*scale),pixelsHigh: Int(panelSize.height*scale),bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
            panelRep.size = panelSize
            panel.cacheDisplay(in: panel.bounds,to: panelRep)
            let unit = Double(rep.pixelsWide)/size.width/max(1,Double(context.cgContext.ctm.a))
            let origin = CGPoint(x: session.scenePanelWidth+8,y: 8+28+10)
            let frame = CGRect(x: origin.x*unit,y: (size.height-origin.y-panelSize.height)*unit,width: panelSize.width*unit,height: panelSize.height*unit)
            let cg = context.cgContext
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0,height: -3*unit),blur: 12*unit,color: NSColor.black.withAlphaComponent(0.35).cgColor)
            cg.setFillColor(NSColor(Appearance.paper).cgColor); cg.fill(frame)
            cg.restoreGState()
            if let picture = panelRep.cgImage { cg.draw(picture,in: frame) }
            cg.setStrokeColor(NSColor(Appearance.muted).cgColor); cg.setLineWidth(unit); cg.stroke(frame.insetBy(dx: unit/2,dy: unit/2))
        }
        try XCTUnwrap(rep.representation(using: .png,properties: [:])).write(to: output.appendingPathComponent(name+".png"))
    }
}
