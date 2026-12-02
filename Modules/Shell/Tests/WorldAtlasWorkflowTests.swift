import AppKit
import Assets
import Atlas
import AtlasCore
import Document
import Formats
import Minecraft
import PixelUI
import Streaming
import SwiftUI
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WorldAtlasWorkflowTests: XCTestCase {
    func testDoubleClickChecksTheCurrentColumnBeforeTheOverviewHasAnyColors() async throws {
        let world = try makeTestWorld()
        let root = try temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let metadata: NBT = .compound([
            "Data": .compound(["DataVersion": .int(Int32(MinecraftTarget.dataVersion)), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])
        ])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = DocumentSession(
            options: try LaunchOptions([
                "--no-cache", "--diagnostics", "off", "--assets", root.appendingPathComponent("client.jar").path, "--logs",
                root.appendingPathComponent("logs").path,
            ]))
        session.open(world, preparedMaterials: materials())
        await session.waitForOpening()
        let document = try XCTUnwrap(session.editing, session.details).document
        let began = expectation(description: "Atlas column read began")
        let gate = BrushPathReadGate(began)
        let delayed = WorldDocument(world: world) { address in
            await gate.wait()
            return try await document.source(address)
        }
        await session.maps.connect(store: WorldStore(world: world), materials: materials(), height: .overworld, document: delayed, bounds: nil)
        let before = try WorldAtlasSource.read(world: world)
        let footprint = try AtlasFootprint(catalog: AtlasCatalog.read(world: world, level: 2, side: 256))
        let event = try JSONEncoder().encode(WorldAtlasEvent.footprint(footprint)).base64EncodedString()
        let executable = root.appendingPathComponent("loading.py")
        try "#!/usr/bin/env python3\nimport base64,time\nprint('STRUCTURA_ATLAS '+base64.b64decode('\(event)').decode(),flush=True)\ntime.sleep(10)\n".write(
            to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        session.openAtlas(cache: root.appendingPathComponent("cache"), executable: executable)
        for _ in 0..<200 {
            if session.atlas.footprint != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(session.atlas.running)
        XCTAssertNil(session.atlas.manifest)
        XCTAssertTrue(session.atlas.images.isEmpty)
        session.atlas.resize(SIMD2(720, 480))
        session.atlas.viewport = WorldAtlasViewport(center: SIMD2(7.5, 7.5), blocksPerPoint: 1)
        let center = SIMD2<Double>(360, 240)
        XCTAssertNotNil(session.atlas.point(at: center))
        XCTAssertNil(session.atlas.point(at: .zero))
        let camera = session.camera.position
        session.goToAtlasPoint(center)
        await fulfillment(of: [began], timeout: 3)
        let waiting = expectation(description: "Waiting for the first Atlas point")
        let pending = Task {
            waiting.fulfill()
            await session.maps.waitForPicking()
        }
        await fulfillment(of: [waiting], timeout: 3)
        session.goToAtlasPoint(.zero)
        let miss = session.atlas.pointFailure
        await gate.release()
        await pending.value
        XCTAssertEqual(session.camera.position, camera)
        XCTAssertNotNil(miss)
        XCTAssertEqual(session.atlas.pointFailure, miss)

        session.goToAtlasPoint(center)
        await session.maps.waitForPicking()
        XCTAssertTrue(session.showsScene)
        XCTAssertTrue(session.atlas.paused)
        XCTAssertEqual(session.camera.position, SIMD3(7.5, 17, 7.5))
        XCTAssertNil(session.atlas.pointFailure)
        XCTAssertEqual(try WorldAtlasSource.read(world: world), before)
        await session.shutdown()
        await WorldAtlasProcess.waitUntilIdle()
    }

    func testClearAtlasCacheCancelsPendingNavigationAndRefreshRestoresIt() async throws {
        let world = try makeTestWorld()
        let root = try temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let metadata: NBT = .compound([
            "Data": .compound(["DataVersion": .int(Int32(MinecraftTarget.dataVersion)), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])
        ])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let client = root.appendingPathComponent("client.jar")
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--diagnostics", "off", "--assets", client.path]))
        let materials = self.materials()
        session.open(world, preparedMaterials: materials)
        await session.waitForOpening()
        let document = try XCTUnwrap(session.editing, session.details).document
        let (cache, executable) = try await prepare(world: world, root: root)
        session.openAtlas(cache: cache, executable: executable)
        await session.atlas.wait()
        let request = WorldAtlasRequest(world: world, client: client, cache: cache)
        let center = SIMD2<Double>(360, 240)
        let camera = session.camera.position
        let message = "Delayed Atlas column is unreadable"

        for failing in [true, false] {
            let began = expectation(description: "Atlas column read began")
            let gate = BrushPathReadGate(began)
            let delayed = WorldDocument(world: world) { address in
                await gate.wait()
                if failing { throw WorldError.invalid(message) }
                return try await document.source(address)
            }
            await session.maps.connect(store: WorldStore(world: world), materials: materials, height: .overworld, document: delayed, bounds: nil)
            XCTAssertTrue(session.atlas.canNavigate, session.atlas.status)
            session.goToAtlasPoint(center)
            await fulfillment(of: [began], timeout: 3)
            let waiting = expectation(description: "Waiting for the pending Atlas point")
            let pending = Task {
                waiting.fulfill()
                await session.maps.waitForPicking()
            }
            await fulfillment(of: [waiting], timeout: 3)

            session.clearAtlasCache()
            XCTAssertTrue(session.atlas.clearingCache)
            session.goToAtlasPoint(center)
            await session.atlas.wait()
            await gate.release()
            await pending.value
            XCTAssertNil(session.atlas.failure)
            XCTAssertNil(session.atlas.index)
            XCTAssertNil(session.atlas.pointFailure)
            XCTAssertNil(session.maps.pointFailure)
            XCTAssertFalse(session.issues.issues.contains { $0.text.contains(message) })
            XCTAssertEqual(session.camera.position, camera)

            _ = try await WorldAtlasWorker.build(request, materials: materials)
            session.atlas.refresh()
            await session.atlas.wait()
        }

        session.goToAtlasPoint(center)
        await session.maps.waitForPicking()
        XCTAssertTrue(session.showsScene)
        XCTAssertTrue(session.atlas.paused)
        XCTAssertNil(session.atlas.pointFailure)
        XCTAssertEqual(session.camera.position, SIMD3(7.5, 17, 7.5))
        await session.shutdown()
        await WorldAtlasProcess.waitUntilIdle()
    }

    func testAtlasReturnsWithoutChangingCameraSelectionWorldHistoryOrSourceAndNavigatesKnownTerrain() async throws {
        let world = try makeTestWorld()
        let root = try temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let metadata: NBT = .compound([
            "Data": .compound(["DataVersion": .int(Int32(MinecraftTarget.dataVersion)), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])
        ])
        let level = world.appendingPathComponent("level.dat")
        let levelBytes = try Deflater.encode(NBTWriter.encode(metadata), gzip: true)
        try levelBytes.write(to: level)
        let pending: NBT = .compound([
            "DataVersion": .int(Int32(MinecraftTarget.dataVersion)), "xPos": .int(1), "zPos": .int(0), "Status": .string("minecraft:structure_starts"),
        ])
        try AnvilWriter.write([ColumnAddress(x: 1, z: 0): try NBTWriter.encode(pending)], to: world.appendingPathComponent("region"))
        let session = DocumentSession(
            options: try LaunchOptions([
                "--no-cache", "--diagnostics", "off", "--assets", root.appendingPathComponent("client.jar").path, "--logs",
                root.appendingPathComponent("logs").path,
            ]))
        session.open(world, preparedMaterials: materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let before = try WorldAtlasSource.read(world: world)
        session.camera.position = SIMD3(1, 70, 1)
        editing.select(BlockSelection(.zero, .init(x: 4, y: 2, z: 4)))
        let selection = editing.selection
        let history = editing.statusModel.history.worldActions
        let camera = session.camera.position
        let (cache, executable) = try await prepare(world: world, root: root)
        session.openAtlas(cache: cache, executable: executable)
        assertAtlas(session)
        await session.atlas.wait()
        XCTAssertTrue(session.atlas.canNavigate, session.atlas.status)
        session.atlas.zoom(0.5)
        session.atlas.pan(SIMD2(4, -3))
        await session.atlas.wait()
        let atlasView = session.atlas.viewport
        let atlasImages = session.atlas.images.mapValues(\.id)
        let atlasCreated = session.atlas.manifest?.created
        let viewport = MetalViewport(session: session)
        let mapKey = try key("m", code: ViewportKey.map)
        let escapeKey = try key("\u{1B}", code: ViewportKey.escape)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: mapKey))
        XCTAssertTrue(session.showsScene)
        XCTAssertFalse(session.maps.shown)
        XCTAssertTrue(session.atlas.paused)
        XCTAssertEqual(session.camera.position, camera)
        XCTAssertEqual(editing.selection, selection)
        XCTAssertEqual(editing.statusModel.history.worldActions, history)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: mapKey))
        assertAtlas(session)
        XCTAssertFalse(session.atlas.running)
        XCTAssertFalse(session.atlas.paused)
        XCTAssertEqual(session.atlas.viewport, atlasView)
        XCTAssertEqual(session.atlas.images.mapValues(\.id), atlasImages)
        XCTAssertEqual(session.atlas.manifest?.created, atlasCreated)
        session.selectLocalMap(.slice)
        let mapMode = session.maps.mode
        session.toggleMap()
        XCTAssertTrue(session.showsScene)
        session.toggleMap()
        XCTAssertTrue(session.maps.shown)
        XCTAssertEqual(session.maps.mode, mapMode)
        session.openAtlas(cache: cache, executable: executable)
        await session.atlas.wait()
        XCTAssertTrue(viewport.handleWorkspaceKey(with: escapeKey))
        XCTAssertTrue(session.showsScene)
        XCTAssertFalse(session.maps.shown)
        XCTAssertEqual(session.maps.mode, mapMode)
        XCTAssertEqual(session.camera.position, camera)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: mapKey))
        assertAtlas(session)
        XCTAssertEqual(session.atlas.viewport, atlasView)
        await session.atlas.wait()
        session.atlas.resize(SIMD2(720, 480))
        session.atlas.viewport = WorldAtlasViewport(center: SIMD2(7.5, 7.5), blocksPerPoint: 1)
        session.atlas.pan(.zero)
        await session.atlas.wait()
        session.goToAtlasPoint(SIMD2(0, 0))
        assertAtlas(session)
        XCTAssertNotNil(session.atlas.pointFailure)
        XCTAssertEqual(session.camera.position, camera)
        session.goToAtlasPoint(SIMD2(360, 240))
        await session.maps.waitForPicking()
        XCTAssertTrue(session.showsScene)
        XCTAssertTrue(session.atlas.paused)
        XCTAssertEqual(session.camera.position, SIMD3(7.5, 17, 7.5))
        let coarse = try coarseScript(cache: cache, world: world, root: root)
        session.openAtlas(cache: cache, executable: coarse)
        await session.atlas.wait()
        session.atlas.viewport = WorldAtlasViewport(center: SIMD2(20.5, 4.5), blocksPerPoint: 32)
        session.atlas.pan(.zero)
        await session.atlas.wait()
        XCTAssertTrue(session.atlas.canNavigate, session.atlas.status)
        XCTAssertNotNil(session.atlas.surface(at: SIMD2(360, 240)), "\(session.atlas.images.keys.sorted()) · \(session.atlas.status)")
        let issues = session.issues.occurrenceCount
        let knownCamera = session.camera.position
        session.goToAtlasPoint(SIMD2(360, 240))
        await session.maps.waitForPicking()
        assertAtlas(session)
        XCTAssertNotNil(session.atlas.pointFailure)
        XCTAssertEqual(session.camera.position, knownCamera)
        XCTAssertEqual(session.issues.occurrenceCount, issues)
        session.escapeWorkspace()
        XCTAssertEqual(editing.selection, selection)
        XCTAssertEqual(editing.statusModel.history.worldActions, history)
        XCTAssertEqual(try WorldAtlasSource.read(world: world), before)
        XCTAssertEqual(try Data(contentsOf: level), levelBytes)
        await session.shutdown()
        await WorldAtlasProcess.waitUntilIdle()
    }

    func testAtlasEntryBelongsToExpandedMapAndCanvasHelpBelongsToInformation() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        XCTAssertNotNil(session.atlasDisabledReason)
        for (expanded, content) in [(false, AnyView(MapPanel(session: session))), (true, AnyView(MapWorkspace(session: session, usesMetal: false)))] {
            let host = NSHostingView(rootView: content.font(Appearance.body).hoverHints())
            host.frame = .init(x: 0, y: 0, width: 1040, height: 650)
            await waitForLayout(
                host, when: { !expanded || self.hints(host).contains { $0.accessibilityHelp()?.hasPrefix("World atlas\n") == true } })
            let targets = hints(host)
            let atlas = targets.first { $0.accessibilityHelp()?.hasPrefix("World atlas\n") == true }
            if expanded {
                let atlas = try XCTUnwrap(atlas)
                XCTAssertTrue(host.bounds.contains(atlas.convert(atlas.bounds, to: host)))
            } else {
                XCTAssertNil(atlas)
            }
            XCTAssertFalse(targets.contains { $0.accessibilityHelp()?.hasPrefix("Map navigation\n") == true })
            if targets.contains(where: { $0.accessibilityHelp()?.hasPrefix("Document information\n") == true }) {
                XCTAssertTrue(targets.contains { $0.accessibilityHelp()?.contains(MapWorkspace.navigationHelp) == true })
            }
        }
        await session.shutdown()
    }

    func testSharedMapWorkspaceFitsAtlasControlsAndCanvasAtBothScales() async throws {
        let world = try makeTestWorld()
        let root = try temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(Int32(MinecraftTarget.dataVersion))])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = DocumentSession(
            options: try LaunchOptions(["--no-cache", "--diagnostics", "off", "--assets", root.appendingPathComponent("client.jar").path]))
        session.open(world, preparedMaterials: materials())
        await session.waitForOpening()
        let (cache, executable) = try await prepare(world: world, root: root)
        session.openMap(.top)
        session.openAtlas(cache: cache, executable: executable)
        assertAtlas(session)
        await session.atlas.wait()
        XCTAssertTrue(session.atlas.canNavigate)
        let host = NSHostingView(
            rootView: MapWorkspace(session: session, usesMetal: false).buttonStyle(PixelButtonStyle()).foregroundStyle(Appearance.ink)
                .preferredColorScheme(.light).hoverHints())
        host.appearance = NSAppearance(named: .aqua)
        func pauseTitle() -> String { session.atlas.paused ? "Resume atlas" : "Pause atlas" }
        for width in [304, 960] {
            host.frame = CGRect(x: 0, y: 0, width: CGFloat(width), height: 480)
            await waitForLayout(
                host, until: { self.canvasColors($0).contains { $0.redComponent > $0.blueComponent + 0.1 } },
                when: { self.hints(host).contains { $0.accessibilityHelp()?.hasPrefix(pauseTitle() + "\n") == true } })
            XCTAssertNil(host.window)
            let targets = hints(host)
            let titles = [
                "Surface", "Slice", "Projection", "Isometric", "World atlas", "Document information", "Close map · M / Esc", "Refresh saved world",
                pauseTitle(),
                "Fit saved world", "Zoom atlas out", "Zoom atlas in", "Clear atlas cache",
            ]
            var frames: [CGRect] = []
            for title in titles {
                let matching = targets.filter { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true }
                XCTAssertEqual(matching.count, 1, title)
                let target = try XCTUnwrap(matching.first, title)
                let frame = target.convert(target.bounds, to: host)
                XCTAssertEqual(frame.width, 28, accuracy: 0.1)
                XCTAssertEqual(frame.height, 28, accuracy: 0.1)
                XCTAssertTrue(host.bounds.contains(frame))
                XCTAssertFalse(frames.contains(where: { $0.intersects(frame) }), title)
                frames.append(frame)
            }
            XCTAssertTrue(targets.contains { $0.accessibilityHelp()?.contains(MapWorkspace.atlasNavigationHelp) == true })
            XCTAssertFalse(targets.contains { $0.accessibilityHelp()?.hasPrefix("Atlas help\n") == true })
            for scale in [1.0, 2.0] {
                let bitmap = try XCTUnwrap(
                    NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: Int(Double(width) * scale), pixelsHigh: Int(480 * scale), bitsPerSample: 8, samplesPerPixel: 4,
                        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                bitmap.size = host.bounds.size
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let colors = canvasColors(bitmap)
                XCTAssertTrue(colors.contains { $0.redComponent > $0.blueComponent + 0.1 }, "Known stone coverage must reach the displayed canvas")
                if let path = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                        to: URL(fileURLWithPath: path).appendingPathComponent("world-atlas-\(width)-\(Int(scale))x.png"))
                }
            }
        }
        await session.shutdown()
        await WorldAtlasProcess.waitUntilIdle()
    }

    func testKnownEmptyCoverageUsesPaperWhileMissingCoverageKeepsCheckerboard() async throws {
        let world = try makeTestWorld(block: "minecraft:air")
        let root = try temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--diagnostics", "off"]))
        let (cache, executable) = try await prepare(world: world, root: root)
        session.atlas.open(WorldAtlasRequest(world: world, client: root.appendingPathComponent("client.jar"), cache: cache), executable: executable)
        await session.atlas.wait()
        let host = NSHostingView(
            rootView: WorldAtlasWorkspace(session: session).font(Appearance.body).buttonStyle(PixelButtonStyle()).foregroundStyle(Appearance.ink)
                .preferredColorScheme(.light).hoverHints())
        host.frame = CGRect(x: 0, y: 0, width: 304, height: 480)
        host.appearance = NSAppearance(named: .aqua)
        await waitForLayout(host)
        await session.atlas.wait()
        XCTAssertNil(host.window)
        var resolvedPaper: NSColor?
        host.effectiveAppearance.performAsCurrentDrawingAppearance {
            resolvedPaper = NSColor(Appearance.paper).usingColorSpace(.deviceRGB)
        }
        let paper = try XCTUnwrap(resolvedPaper)
        await waitForLayout(
            host,
            until: { bitmap in
                let scale = Double(bitmap.pixelsHigh) / 480
                return [220, 244, 268].allSatisfy { y in
                    guard let color = bitmap.colorAt(x: Int(152 * scale), y: Int(Double(y) * scale))?.usingColorSpace(.deviceRGB) else { return false }
                    return abs(color.redComponent - paper.redComponent) < 0.01
                        && abs(color.greenComponent - paper.greenComponent) < 0.01
                        && abs(color.blueComponent - paper.blueComponent) < 0.01
                }
            })
        for scale in [1.0, 2.0] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(304 * scale), pixelsHigh: Int(480 * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            for y in [220, 244, 268] {
                let color = try XCTUnwrap(bitmap.colorAt(x: Int(152 * scale), y: Int(Double(y) * scale))?.usingColorSpace(.deviceRGB))
                XCTAssertEqual(color.redComponent, paper.redComponent, accuracy: 0.01)
                XCTAssertEqual(color.greenComponent, paper.greenComponent, accuracy: 0.01)
                XCTAssertEqual(color.blueComponent, paper.blueComponent, accuracy: 0.01)
            }
            let a = try XCTUnwrap(bitmap.colorAt(x: Int(12 * scale), y: Int(220 * scale))?.usingColorSpace(.deviceRGB))
            let b = try XCTUnwrap(bitmap.colorAt(x: Int(12 * scale), y: Int(244 * scale))?.usingColorSpace(.deviceRGB))
            XCTAssertGreaterThan(abs(a.redComponent - b.redComponent), 0.02)
            if let path = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: path).appendingPathComponent("world-atlas-empty-304-\(Int(scale))x.png"))
            }
        }
        XCTAssertNil(session.atlas.surface(at: SIMD2(152, 240)))
        await session.shutdown()
        await WorldAtlasProcess.waitUntilIdle()
    }

    func testProvisionalSavedChunkLayoutRendersBeforeResourcesAndStaysVisibleAfterStop() async throws {
        let world = try makeTestWorld()
        let root = try temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--diagnostics", "off"]))
        let earlyHost = NSHostingView(
            rootView: WorldAtlasWorkspace(session: session).font(Appearance.body).buttonStyle(PixelButtonStyle())
                .foregroundStyle(Appearance.ink).preferredColorScheme(.light).hoverHints())
        earlyHost.frame = CGRect(x: 0, y: 0, width: 304, height: 480)
        await waitForLayout(earlyHost)
        let footprint = try AtlasFootprint(catalog: AtlasCatalog.read(world: world, level: 2, side: 256))
        let encoded = try JSONEncoder().encode(WorldAtlasEvent.footprint(footprint)).base64EncodedString()
        let executable = root.appendingPathComponent("pending.py")
        try "#!/usr/bin/env python3\nimport base64,time\nprint('STRUCTURA_ATLAS '+base64.b64decode('\(encoded)').decode(),flush=True)\ntime.sleep(10)\n"
            .write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        session.atlas.open(
            WorldAtlasRequest(world: world, client: root.appendingPathComponent("client.jar"), cache: root.appendingPathComponent("cache")),
            executable: executable)
        for _ in 0..<100 {
            if session.atlas.footprint != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(session.atlas.footprint, footprint)
        XCTAssertNil(session.atlas.index)
        XCTAssertTrue(session.atlas.canNavigate)
        XCTAssertNil(session.atlas.surface(at: SIMD2(360, 240)))
        session.atlas.cancel()
        await WorldAtlasProcess.waitUntilIdle()
        for width in [304, 960] {
            let host =
                width == 304
                ? earlyHost
                : NSHostingView(
                    rootView: WorldAtlasWorkspace(session: session).font(Appearance.body)
                        .buttonStyle(PixelButtonStyle()).foregroundStyle(Appearance.ink).preferredColorScheme(.light).hoverHints())
            host.frame = CGRect(x: 0, y: 0, width: CGFloat(width), height: 480)
            host.appearance = NSAppearance(named: .aqua)
            await waitForLayout(host, until: { self.canvasColors($0).contains { $0.blueComponent > $0.redComponent + 0.08 } })
            XCTAssertNil(host.window)
            for scale in [1.0, 2.0] {
                let bitmap = try XCTUnwrap(
                    NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: Int(Double(width) * scale), pixelsHigh: Int(480 * scale),
                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                bitmap.size = host.bounds.size
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let colors = canvasColors(bitmap)
                XCTAssertTrue(colors.contains { $0.blueComponent > $0.redComponent + 0.08 }, "Provisional layout must be visible while terrain is unavailable")
                if let path = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                        to: URL(fileURLWithPath: path).appendingPathComponent("world-atlas-footprint-\(width)-\(Int(scale))x.png"))
                }
            }
        }
        XCTAssertFalse(session.atlas.canNavigate)
        XCTAssertTrue(session.atlas.images.isEmpty)
        XCTAssertEqual(session.atlas.footprint, footprint)
        await session.shutdown()
    }

    private func key(_ text: String, code: UInt16) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }

    private func canvasColors(_ bitmap: NSBitmapImageRep) -> [NSColor] {
        let scale = Double(bitmap.pixelsHigh) / 480
        return stride(from: 180, to: 400, by: 8).compactMap {
            bitmap.colorAt(x: bitmap.pixelsWide / 2, y: Int(Double($0) * scale))?.usingColorSpace(.deviceRGB)
        }
    }

    private func assertAtlas(_ session: DocumentSession, file: StaticString = #filePath, line: UInt = #line) {
        if case .atlas = session.destination {} else { XCTFail("World atlas must remain visible", file: file, line: line) }
    }

    private func temporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func prepare(world: URL, root: URL) async throws -> (URL, URL) {
        let cache = root.appendingPathComponent("cache")
        let manifest = try await WorldAtlasWorker.build(
            WorldAtlasRequest(world: world, client: root.appendingPathComponent("client.jar"), cache: cache), materials: materials())
        return (cache, try script(manifest, root: root))
    }

    private func coarseScript(cache: URL, world: URL, root: URL) throws -> URL {
        let manifest = try XCTUnwrap(WorldAtlasCache.latest(root: cache, world: world))
        let store = try AtlasTileStore(directory: cache, sourceKey: manifest.sourceKey, world: world)
        var tile = try XCTUnwrap(store.read(try XCTUnwrap(manifest.tiles.first)))
        for level in 3...5 {
            var parent = AtlasTileAccumulator(key: try AtlasTileKey(x: 0, z: 0, level: level, side: 256))
            try parent.add(tile)
            tile = parent.finish(sourceKey: manifest.sourceKey, columns: manifest.columns, notGenerated: manifest.notGenerated)
        }
        try store.write(tile)
        XCTAssertNotNil(WorldAtlasImage(tile).surface(x: 20, z: 4))
        let coarse = WorldAtlasManifest(
            world: manifest.world, sourceFingerprint: manifest.sourceFingerprint, sourceKey: manifest.sourceKey,
            level: 5, bounds: manifest.bounds, tiles: [tile.key], columns: manifest.columns, notGenerated: manifest.notGenerated)
        try WorldAtlasCache(root: cache, world: world, limit: 512 << 20).save(coarse)
        return try script(coarse, root: root)
    }

    private func script(_ manifest: WorldAtlasManifest, root: URL) throws -> URL {
        let index = WorldAtlasIndex(
            sourceKey: manifest.sourceKey, level: manifest.level, bounds: manifest.bounds, columns: manifest.columns, totalTiles: manifest.tiles.count)
        let events = [WorldAtlasEvent.indexed(index)] + manifest.tiles.map(WorldAtlasEvent.tile) + [.completed(manifest)]
        var text = "#!/usr/bin/env python3\nimport base64\n"
        for event in events {
            let data = Data("STRUCTURA_ATLAS ".utf8) + (try JSONEncoder().encode(event))
            text += "print(base64.b64decode('" + data.base64EncodedString() + "').decode(), flush=True)\n"
        }
        let executable = root.appendingPathComponent(UUID().uuidString + ".py")
        try text.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        return executable
    }

    private func hints(_ view: NSView) -> [HoverHintTarget] {
        if let hint = view as? HoverHintTarget { return [hint] }
        return view.subviews.flatMap { hints($0) }
    }

    private func materials() -> MaterialLibrary {
        MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in [UInt8(180), 100, 50, 255] })], layers: ["stone": 0])
    }
}
