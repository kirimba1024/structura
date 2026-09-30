import XCTest
import SwiftUI
import CoreText
@testable import Structura

@MainActor final class InterfaceTests: XCTestCase {
    private func layout<V: View>(_ view: V,name: String) throws -> NSSize {
        if let font = Bundle.main.url(forResource: "Monocraft",withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL,.process,nil) }
        let host = NSHostingView(rootView: view.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light))
        host.frame = NSRect(origin: .zero,size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero,size: size)
        host.layoutSubtreeIfNeeded()
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds,to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png,properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name+".png"))
        }
        return size
    }

    func testEditingPanelsFitTheSidePanel() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let editing = EditingSession(document: document) { _ in }
        let chosenView = editing.projections.mode
        defer { editing.projections.mode = chosenView }
        editing.projections.mode = .sides
        let glass = BlockState(name: "minecraft:glass",properties: [:])
        for x in 1...3 { _ = try await document.fill(BlockSelection(BlockPosition(x: x,y: 1,z: 1),BlockPosition(x: x,y: 2,z: 1)),with: glass,id: UUID()) }
        _ = try await document.undo(id: UUID())
        await editing.refreshStatus()
        editing.setCorner(BlockPosition(x: 1,y: 1,z: 1),second: false)
        editing.setCorner(BlockPosition(x: 12,y: 6,z: 9),second: true)
        editing.search.text = "glass"
        editing.search.find(selection: editing.selection,cells: nil,center: SIMD3(8,8,8))
        await editing.search.waitUntilIdle()
        XCTAssertEqual(editing.search.result?.total,4)
        editing.search.chosen = editing.search.rows.first
        let session = EditorSession(options: try LaunchOptions([]))

        for (name,size) in [
            ("editing-panel",try layout(EditingPanel(editing: editing,session: session),name: "editing-panel")),
            ("action-bar",try layout(ActionBar(editing: editing),name: "action-bar")),
            ("history",try layout(HistoryPanel(editing: editing,expanded: true).frame(width: Appearance.panelWidth-16),name: "history")),
            ("find",try layout(ObjectSearchPanel(search: editing.search,editing: editing,session: session,expanded: true).frame(width: Appearance.panelWidth-16),name: "find"))
        ] {
            XCTAssertLessThanOrEqual(size.width,Appearance.panelWidth,name)
            XCTAssertGreaterThan(size.height,40,name)
        }
        await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.projections.images.count,6)
        let sides = try layout(ProjectionPanel(projections: editing.projections,session: session),name: "six-sides")
        XCTAssertEqual(sides.width,ProjectionPanel.width); XCTAssertGreaterThan(sides.height,120)
        editing.propose(erase: false)
        let preview = try layout(ActionBar(editing: editing),name: "action-bar-preview")
        XCTAssertLessThanOrEqual(preview.width,Appearance.panelWidth)
        let clipboard = BlockClipboard(dataVersion: 3955,size: SIMD3(2,1,1),palette: [glass],indices: [0,0],objects: [])
        editing.acceptProposal(FillPreview(selection: clipboard.selection(at: BlockPosition(x: 1,y: 4,z: 1)),state: BlockFill.air,clipboard: clipboard))
        editing.setPlacement(creatures: false)
        XCTAssertEqual(editing.preview?.creatures,false)
        let placement = try layout(ActionBar(editing: editing),name: "action-bar-placement")
        XCTAssertLessThanOrEqual(placement.width,Appearance.panelWidth)
        editing.setPlacement(blocks: false)
        XCTAssertEqual(editing.preview?.blocks,true,"At least one of blocks or creatures stays on")
        editing.setPlacement(creatures: true)
        editing.cancel()
        session.issues.report("Unable to open A: The world changed while it was read")
        session.issues.report("Save failed: Disk full")
        XCTAssertEqual(try layout(IssuesSheet(log: session.issues),name: "issues").width,560)
        editing.projections.mode = .model
        XCTAssertEqual(try layout(ProjectionPanel(projections: editing.projections,session: session),name: "selection-3d").width,ProjectionPanel.width)
        let tree = try layout(NBTTreePanel(text: .constant(#"{id:"minecraft:chest",Items:[{Slot:0b,id:"minecraft:diamond",count:64}],CustomName:"Loot"}"#),expanded: true)
            .frame(width: Appearance.panelWidth-16),name: "nbt-tree")
        XCTAssertLessThanOrEqual(tree.width,Appearance.panelWidth)
        let goTo = try layout(GoToSheet(session: session),name: "go-to"),controls = try layout(ControlsSheet(),name: "controls")
        XCTAssertEqual(goTo.width,400); XCTAssertEqual(controls.width,560)
        XCTAssertEqual(try layout(BackupSheet(session: session),name: "backups").width,520)
        XCTAssertGreaterThan(controls.height,300)
    }
}
