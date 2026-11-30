import AppKit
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

final class ChangedFilesTests: XCTestCase {
    func testServerListIncludesDimensionAndProfilePathsAndSeparatesDeletedPayloads() {
        let root = URL(fileURLWithPath: "/server copy/world")
        let server = root.deletingLastPathComponent()
        let region = root.appendingPathComponent("region/r.-1.0.mca")
        let payload = root.appendingPathComponent("region/c.-1.0.mcc")
        let profile = root.appendingPathComponent("playerdata/player.dat")
        let nether = server.appendingPathComponent("world_nether/DIM-1/entities/r.0.0.mca")
        let files = [
            SavedFileChange(file: region), SavedFileChange(file: payload, removed: true),
            SavedFileChange(file: profile), SavedFileChange(file: nether),
        ]
        let list = ChangedFilesList(files: files, root: root)
        XCTAssertEqual(list.root, server)
        XCTAssertEqual(list.written, ["world/playerdata/player.dat", "world/region/r.-1.0.mca", "world_nether/DIM-1/entities/r.0.0.mca"])
        XCTAssertEqual(list.removed, ["world/region/c.-1.0.mcc"])
        XCTAssertEqual(list.count, 4)
        XCTAssertEqual(list.paths(list.written), "world/playerdata/player.dat\nworld/region/r.-1.0.mca\nworld_nether/DIM-1/entities/r.0.0.mca\n")
        XCTAssertTrue(list.text.contains("Folder: /server copy\n"))
        XCTAssertTrue(list.text.contains("Deleted files:\nworld/region/c.-1.0.mcc\n"))
    }

    func testLaterSaveReplacesADeletionWithoutDuplicatingOrDroppingOtherFiles() {
        let root = URL(fileURLWithPath: "/world")
        let file = root.appendingPathComponent("region/c.0.0.mcc")
        let region = SavedFileChange(file: root.appendingPathComponent("region/r.0.0.mca"))
        let first = SavedFileChange.merging([], with: [region, SavedFileChange(file: file, removed: true)])
        let latest = first + [SavedFileChange(file: file), region]
        let list = ChangedFilesList(files: latest, root: root)
        XCTAssertEqual(list.written, ["region/c.0.0.mcc", "region/r.0.0.mca"])
        XCTAssertTrue(list.removed.isEmpty)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.text, "Folder: /world\n\nWritten files:\nregion/c.0.0.mcc\nregion/r.0.0.mca\n\nDeleted files:\n")
        let deletedAgain = ChangedFilesList(files: latest + [SavedFileChange(file: file, removed: true)], root: root)
        XCTAssertEqual(deletedAgain.written, ["region/r.0.0.mca"])
        XCTAssertEqual(deletedAgain.removed, ["region/c.0.0.mcc"])
        XCTAssertTrue(ChangedFilesList(files: []).text.isEmpty)
    }

    @MainActor func testWorldAndPaperReceiptsUseThePhysicalFolderWhenOpenedThroughShortcuts() async throws {
        let files = FileManager.default
        let materials = try TestResources.materials()
        for split in [false, true] {
            let player = try PlayerSaveScenario(nested: false)
            defer { player.remove() }
            let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? files.removeItem(at: folder) }
            let source = folder.appendingPathComponent("source")
            let shortcuts = folder.appendingPathComponent("shortcuts")
            for directory in [source, shortcuts] { try files.createDirectory(at: directory, withIntermediateDirectories: true) }
            let world = source.appendingPathComponent("World")
            try files.moveItem(at: player.world, to: world)
            let shortcut = shortcuts.appendingPathComponent("World")
            try files.createSymbolicLink(at: shortcut, withDestinationURL: world)
            let input: URL
            if split {
                let nether = source.appendingPathComponent("World_nether")
                let region = nether.appendingPathComponent("DIM-1/region")
                try files.createDirectory(at: region, withIntermediateDirectories: true)
                let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955)])])
                try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: nether.appendingPathComponent("level.dat"))
                try files.moveItem(at: world.appendingPathComponent("region/r.0.0.mca"), to: region.appendingPathComponent("r.0.0.mca"))
                input = shortcuts.appendingPathComponent("World_nether")
                try files.createSymbolicLink(at: input, withDestinationURL: nether)
            } else {
                input = shortcut
            }

            let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
            session.open(input, preparedMaterials: materials)
            await session.waitForOpening()
            let editing = try XCTUnwrap(session.editing, session.details)
            let point = SaveWorldFixture.point
            _ = try await editing.document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
            try await editing.saveAccepted(refreshView: false)
            await session.players.reload()
            await session.players.choose(player.player.id)
            session.players.text = try SNBT.encode(player.updated)
            let saved = await session.players.save()
            XCTAssertTrue(saved, session.players.status)

            let list = DocumentChangedFilesPanel(editing: editing, players: session.players).list
            let profile = "playerdata/" + player.file.lastPathComponent
            XCTAssertEqual(list.root?.path, (split ? source : world).resolvingSymlinksInPath().path)
            XCTAssertEqual(list.written, split ? ["World/" + profile, "World_nether/DIM-1/region/r.0.0.mca"] : [profile, "region/r.0.0.mca"])
            XCTAssertTrue(list.removed.isEmpty)
            await session.shutdown()
        }
    }

    @MainActor func testFilesCopiesAcceptedPathsDuringApplyAndRefreshesAfterTheNextSave() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let editing = EditingSession(document: fixture.document()) { _ in }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        session.players.world = fixture.world
        let first = BlockSelection(SaveWorldFixture.point, SaveWorldFixture.point)
        _ = try await editing.document.fill(first, with: SaveWorldFixture.glass, id: UUID())
        try await editing.saveAccepted(refreshView: false)

        let (held, release) = AsyncStream<Void>.makeStream()
        defer { release.finish() }
        editing.perform(label: "Fill") { document, id in
            for await _ in held {}
            return try await document.fill(BlockSelection(SaveWorldFixture.distant, SaveWorldFixture.distant), with: SaveWorldFixture.glass, id: id)
        }
        XCTAssertTrue(editing.busy)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let view = ChangedFilesReport(editing: editing, session: session)
        let host = NSHostingView(rootView: view)
        let frame = NSRect(x: 0, y: 0, width: 320, height: 340)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        host.frame = frame
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }

        func hint(_ title: String, in view: NSView) -> String? {
            if let control = view as? HoverHintTarget, let text = control.accessibilityHelp(), text.hasPrefix(title + "\n") { return text }
            return view.subviews.lazy.compactMap { hint(title, in: $0) }.first
        }
        func panel() -> ChangedFilesPanel {
            ChangedFilesPanel(list: DocumentChangedFilesPanel(editing: editing, players: session.players).list, pasteboard: pasteboard)
        }
        await waitForLayout(host, when: { hint("Copy paths", in: host) != nil })
        for title in ["Copy list", "Copy paths"] {
            XCTAssertFalse(try XCTUnwrap(hint(title, in: host)).contains("\nUnavailable:"))
        }
        XCTAssertTrue(try XCTUnwrap(hint("Export 3D model", in: host)).contains("\nUnavailable:"))
        XCTAssertTrue(editing.busy)

        let prefix = "Folder: \(fixture.world.resolvingSymlinksInPath().path)\n\nWritten files:\n"
        let suffix = "\nDeleted files:\n"
        let firstPaths = "poi/r.0.0.mca\nregion/r.0.0.mca\n"
        let accepted = panel()
        accepted.copyList()
        XCTAssertEqual(pasteboard.string(forType: .string), prefix + firstPaths + suffix)
        accepted.copyPaths(accepted.list.written)
        XCTAssertEqual(pasteboard.string(forType: .string), firstPaths)

        release.finish()
        await editing.waitForAction()
        editing.save()
        await editing.waitForAcceptedWrites()
        panel().copyList()
        XCTAssertEqual(pasteboard.string(forType: .string), prefix + firstPaths + "region/r.1.0.mca\n" + suffix)
        await editing.finish()
        await session.shutdown()
    }
}
