import AppKit
import Assets
import Concurrency
import DataUI
import Formats
import ImageIO
import PixelUI
import SwiftUI
import Synchronization
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ResourceReferenceTextureTests: XCTestCase {
    func testEmptyTextureInspectorIsAnInstructionWithoutAnIssue() async throws {
        var failures = 0
        let host = NSHostingView(rootView: ResourceTexturesPanel(materials: nil, failed: { _ in failures += 1 }))
        host.frame = CGRect(x: 0, y: 0, width: 416, height: 120)
        for _ in 0..<8 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(failures, 0)
        XCTAssertGreaterThan(host.fittingSize.height, 0)
    }

    func testReferenceTargetsReadTheirOriginalImagesWithoutAWorldSelection() async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let expected = [
            "minecraft:pig": "assets/minecraft/textures/entity/pig/pig.png",
            "minecraft:skeleton": "assets/minecraft/textures/entity/skeleton/skeleton.png",
            "minecraft:stone": "assets/minecraft/textures/block/stone.png",
            "minecraft:diamond": "assets/minecraft/textures/item/diamond.png",
            "minecraft:painting": "assets/minecraft/textures/item/painting.png",
        ]
        let archive = try ZipArchive(url: XCTUnwrap(materials.sourceArchives.first), packs: Array(materials.sourceArchives.dropFirst()))
        for (id, path) in expected {
            let entry = try XCTUnwrap(materials.guide?.entry(id))
            let panel = ResourceTexturesPanel(reference: entry, materials: materials, export: { _ in })
            let textures = try await load(panel)
            let texture = try XCTUnwrap(textures.first { $0.id == path }, id)
            XCTAssertEqual(texture.png, try archive.read(path, limit: ResourceTexture.byteLimit), id)
            XCTAssertGreaterThan(texture.image.width, 0)
            XCTAssertGreaterThan(texture.image.height, 0)
        }
    }

    func testSelectedEntityVariantKeepsItsExactTextureAndTypedData() async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let node: NBT = .compound([
            "id": .string("minecraft:fox"), "Type": .string("snow"), "foreign": .longs([1, UInt64.max]),
            "Pos": .list(type: 6, [.double(4.25), .double(12), .double(-7.5)]),
        ])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [node])).first)
        let entry = try XCTUnwrap(materials.guide?.entry(entity.id))
        let selected = try await load(ResourceTexturesPanel(reference: entry, entity: entity, materials: materials))
        let reference = try await load(ResourceTexturesPanel(reference: entry, materials: materials))
        XCTAssertTrue(selected.contains { $0.id.hasSuffix("/snow_fox.png") })
        XCTAssertTrue(reference.contains { $0.id.hasSuffix("/fox.png") })
        XCTAssertEqual(entity.data, node)
    }

    func testMissingTargetAndUnsupportedReferenceVariantHaveDifferentReasons() async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let empty = try await load(ResourceTexturesPanel(materials: materials))
        XCTAssertTrue(empty.isEmpty)
        let entry = ResourceGuide.Entry(id: "example:unavailable", name: "Unavailable", kinds: ["entity"], description: "", tags: [], properties: [:])
        do {
            _ = try await load(ResourceTexturesPanel(reference: entry, materials: materials))
            XCTFail("An unsupported reference must not look like an empty image list")
        } catch { XCTAssertTrue(error.localizedDescription.contains("example:unavailable")) }
    }

    func testReferenceExportKeepsPackBytesAnimationAndTransparencyWithoutEditingTheDocument() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = try Data(contentsOf: fixture.file)
        let revision = await editing.document.revision
        let image = try png()
        let path = "assets/minecraft/textures/block/stone.png"
        let client = fixture.root.appendingPathComponent("client.jar")
        let pack = fixture.root.appendingPathComponent("pack.zip")
        try TestResources.archive([(path, try png(width: 16, height: 16))]).data.write(to: client)
        try TestResources.archive([(path, image)]).data.write(to: pack)
        let originalPack = try Data(contentsOf: pack)
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0], sourceArchives: [client, pack])
        let entry = ResourceGuide.Entry(id: "minecraft:stone", name: "Stone", kinds: ["block", "item"], description: "", tags: [], properties: [:])
        let originals = try await load(ResourceTexturesPanel(reference: entry, materials: materials))
        let texture = try XCTUnwrap(originals.first)
        XCTAssertEqual(texture.png, image)
        XCTAssertEqual([texture.image.width, texture.image.height], [32, 96])
        XCTAssertLessThan(try XCTUnwrap(TexturePixel.read(texture.image, x: 1, y: 1)).rgba.w, 255)
        session.sheet = .reference
        let output = fixture.root.appendingPathComponent("original.png")
        await session.exportTexture(
            texture,
            choosing: { panel in
                XCTAssertEqual(panel.title, "Save original PNG")
                XCTAssertEqual(panel.nameFieldStringValue, "stone.png")
                XCTAssertEqual(panel.allowedContentTypes.map(\.identifier), ["public.png"])
                return output
            })
        XCTAssertEqual(try Data(contentsOf: output), image)
        XCTAssertEqual(try Data(contentsOf: pack), originalPack)
        XCTAssertEqual(session.sheet, .reference)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await session.shutdown()
    }

    func testReferenceExportCancelAndLateChoiceLeaveTheDestinationAndIssuesUntouched() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let materials = try XCTUnwrap(session.editing?.exportMaterials)
        let originals = try await load(ResourceTexturesPanel(states: [.init(name: "minecraft:stone", properties: [:])], materials: materials))
        let texture = try XCTUnwrap(originals.first)
        let output = fixture.root.appendingPathComponent("existing.png")
        let original = Data("Existing destination".utf8)
        try original.write(to: output)
        let issues = session.issues.issues.count
        let source = try Data(contentsOf: fixture.file)
        session.sheet = .reference
        var choices = 0
        await session.exportTexture(
            texture,
            choosing: { _ in
                choices += 1
                return nil
            })
        XCTAssertEqual(choices, 1)
        XCTAssertEqual(session.sheet, .reference)
        XCTAssertEqual(session.issues.issues.count, issues)
        let shown = expectation(description: "Reference export destination held")
        var finish: CheckedContinuation<URL?, Never>?
        let pending = Task {
            await session.exportTexture(
                texture,
                choosing: { _ in
                    await withCheckedContinuation {
                        finish = $0
                        shown.fulfill()
                    }
                })
        }
        await fulfillment(of: [shown], timeout: 5)
        session.sheet = .issues
        finish?.resume(returning: output)
        await pending.value
        XCTAssertEqual(try Data(contentsOf: output), original)
        XCTAssertEqual(session.issues.issues.count, issues)
        await session.exportTexture(
            texture,
            choosing: { _ in
                XCTFail("Another sheet must keep its ownership")
                return output
            })
        session.sheet = .reference
        await session.exportTexture(texture, choosing: { _ in fixture.root })
        XCTAssertEqual(session.issues.issues.count, issues + 1)
        let retiring = expectation(description: "Reference export held before closing")
        var late: CheckedContinuation<URL?, Never>?
        let retired = Task {
            await session.exportTexture(
                texture,
                choosing: { _ in
                    await withCheckedContinuation {
                        late = $0
                        retiring.fulfill()
                    }
                })
        }
        await fulfillment(of: [retiring], timeout: 5)
        await session.shutdown()
        late?.resume(returning: output)
        await retired.value
        XCTAssertEqual(try Data(contentsOf: output), original)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
    }

    func testReferenceDialogAllowsOneAttachedSheetAndKeepsCancellationAndLateReplyOwnership() async throws {
        let window = ReferenceSheetWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        let reference = ReferenceSheetWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        window.child = reference
        let firstShown = expectation(description: "Save panel on reference")
        let nextShown = expectation(description: "Next save panel")
        var callbacks: [WindowDialogs.Completion] = []
        let originalFrame = reference.frame
        let dialogs = WindowDialogs(parentPresenter: { parent, _, completion in
            XCTAssertTrue(parent === reference)
            callbacks.append(completion)
            (callbacks.count == 1 ? firstShown : nextShown).fulfill()
        })
        dialogs.window = window
        let blocked = await dialogs.response(to: NSSavePanel())
        XCTAssertEqual(blocked, .cancel)
        reference.child = ReferenceSheetWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        let crowded = await dialogs.response(to: NSSavePanel(), allowingAttachedSheet: true)
        XCTAssertEqual(crowded, .cancel)
        XCTAssertTrue(callbacks.isEmpty)
        reference.child = nil
        let first = Task { await dialogs.response(to: NSSavePanel(), allowingAttachedSheet: true) }
        await fulfillment(of: [firstShown], timeout: 5)
        let duplicate = await dialogs.response(to: NSSavePanel(), allowingAttachedSheet: true)
        XCTAssertEqual(duplicate, .cancel)
        first.cancel()
        let cancelled = await first.value
        XCTAssertEqual(cancelled, .cancel)
        let next = Task { await dialogs.response(to: NSSavePanel(), allowingAttachedSheet: true) }
        await fulfillment(of: [nextShown], timeout: 5)
        callbacks[0](.OK)
        callbacks[1](.cancel)
        let result = await next.value
        XCTAssertEqual(result, .cancel)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(reference.isVisible)
        XCTAssertEqual(reference.frame, originalFrame)
        XCTAssertTrue(window.attachedSheet === reference)
    }

    func testRetirementBeforeThePublicExportTaskStartsDoesNotPresentInTheNewContext() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let originals = try await load(ResourceTexturesPanel(states: [.init(name: "minecraft:stone", properties: [:])], materials: materials))
        let texture = try XCTUnwrap(originals.first)
        let stale = expectation(description: "Retired PNG request must not present")
        let current = expectation(description: "Current PNG request may present")
        stale.isInverted = true
        let active = Mutex(false)
        let dialogs = WindowDialogs { _, completion in
            (active.withLock { $0 } ? current : stale).fulfill()
            completion(.cancel)
        }
        let session = DocumentSession(
            options: try LaunchOptions(["--no-cache", "--logs", fixture.root.appendingPathComponent("export-logs").path]), dialogs: dialogs)
        session.open(fixture.file, preparedMaterials: materials)
        await session.waitForOpening()
        XCTAssertNotNil(session.editing, session.details)
        session.sheet = .reference
        session.exportTexture(texture)
        dialogs.cancel()
        await fulfillment(of: [stale], timeout: 0.1)
        active.withLock { $0 = true }
        session.exportTexture(texture)
        await fulfillment(of: [current], timeout: 5)
        XCTAssertEqual(session.sheet, .reference)
        await session.shutdown()
        await fixture.session.shutdown()
    }

    func testGalleryChangesItsReferenceTargetAndKeepsActionsInside304Points() async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let pig = try XCTUnwrap(materials.guide?.entry("minecraft:pig"))
        let skeleton = try XCTUnwrap(materials.guide?.entry("minecraft:skeleton"))
        let host = makeHost(ResourceTexturesPanel(reference: pig, materials: materials, export: { _ in }))
        try await waitForTexture("entity/pig/pig.png", in: host)
        try snapshot(host, name: "reference-pig-original")
        host.rootView = galleryRoot(ResourceTexturesPanel(reference: skeleton, materials: materials, export: { _ in }))
        try await waitForTexture("entity/skeleton/skeleton.png", in: host)
        XCTAssertFalse(targets(host).contains { $0.accessibilityHelp()?.contains("entity/pig/pig.png") == true })
        let save = try XCTUnwrap(targets(host).first { $0.accessibilityHelp()?.hasPrefix("Save original PNG\n") == true })
        let rect = save.convert(save.bounds, to: host)
        XCTAssertGreaterThanOrEqual(rect.minX, 0)
        XCTAssertLessThanOrEqual(rect.maxX, 304)
        XCTAssertGreaterThanOrEqual(rect.minY, 0)
        XCTAssertLessThanOrEqual(rect.maxY, 400)
        try snapshot(host, name: "reference-skeleton-original")
    }

    private func load(_ panel: ResourceTexturesPanel) async throws -> [ResourceTexture] {
        let materials = try XCTUnwrap(panel.materials)
        let states = panel.states
        let items = panel.items
        let entity = panel.entity
        let identifier = panel.entityIdentifier
        return try await WorkPool.inventory.runCancellable { check in
            try ResourceTexturesPanel.read(states: states, items: items, entity: entity, entityIdentifier: identifier, materials: materials, check: check)
        }
    }

    private func png(width: Int = 32, height: Int = 96) throws -> Data {
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let index = (x + y * width) * 4
                rgba[index] = UInt8(x * 255 / max(1, width - 1))
                rgba[index + 1] = UInt8(y * 255 / max(1, height - 1))
                rgba[index + 2] = 120
                rgba[index + 3] = x % 2 == 0 ? 255 : 96
            }
        }
        let image = try XCTUnwrap(PixelImage.rgba(Data(rgba), width: width, height: height))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func makeHost(_ view: some View) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: galleryRoot(view))
        host.frame = CGRect(x: 0, y: 0, width: 304, height: 400)
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func galleryRoot(_ view: some View) -> AnyView {
        AnyView(
            view.padding(8).frame(width: 304, height: 400, alignment: .topLeading).font(Appearance.body)
                .foregroundStyle(Appearance.ink).background(Appearance.paper).preferredColorScheme(.light).hoverHints())
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }

    private func waitForTexture(_ suffix: String, in host: NSView) async throws {
        for _ in 0..<250 {
            host.layoutSubtreeIfNeeded()
            if targets(host).contains(where: { $0.accessibilityHelp()?.hasSuffix(suffix) == true }) { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Original texture did not finish loading: " + suffix)
    }

    private func snapshot(_ view: NSView, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}

@MainActor private final class ReferenceSheetWindow: NSWindow {
    var child: NSWindow?
    override var attachedSheet: NSWindow? { child }
}
