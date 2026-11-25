import Document
import Formats
import Foundation
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class EntityVersionTransferTests: XCTestCase {
    func testActualEntityVersionSurvivesDirectAndCachedReaders() async throws {
        let fixture = try VersionWorld(targetVersion: .known(3700))
        defer { fixture.base.remove() }
        let direct = try XCTUnwrap(fixture.backing.source(.init(x: 0, z: 0)))
        XCTAssertEqual(direct.column.dataVersion, 3955)
        XCTAssertEqual(direct.column.entityVersion, .known(3700))
        XCTAssertEqual(direct.column.entities.first?.version, .known(3700))
        for limit in [0, 1_048_576] {
            let store = WorldStore(world: fixture.base.world, byteLimit: limit)
            for _ in 0..<2 {
                let source = try await store.documentSource(.init(x: 0, z: 0))
                XCTAssertEqual(source?.column.entityDataVersion, 3700)
                XCTAssertEqual(source?.column.entities.first?.dataVersion, 3700)
                let target = try await store.documentSource(.init(x: 1, z: 0))
                XCTAssertEqual(target?.column.entityVersion, .known(3700))
                XCTAssertTrue(target?.column.entities.isEmpty == true)
            }
            if limit > 0 {
                let target = await store.cachedCartographyColumn(.init(x: 1, z: 0))
                XCTAssertEqual(target?.entityVersion, .known(3700), "An empty entity file still has its own schema")
            }
        }
        let captured = try await fixture.capture()
        XCTAssertEqual(captured.value.dataVersion, 3700)
        XCTAssertEqual(captured.value.entities?.first?["Item"]?["Count"], .byte(64))
        XCTAssertEqual(captured.request?.entity?.dataVersion, 3700)
    }

    func testCopyMoveTransformAndGroupRefuseIncompatibleEntityContainersBeforeHistory() async throws {
        for sourceTerrain in [3700, 3955] {
            for targetVersion: EntityVersion? in [nil, .known(3955), .unknown] {
                for route in Route.allCases {
                    let fixture = try VersionWorld(sourceTerrain: sourceTerrain, targetVersion: targetVersion)
                    defer { fixture.base.remove() }
                    let document = fixture.document
                    let captured = try await fixture.capture()
                    let edits = try fixture.edits(route, capture: captured)
                    let files = try fixture.files()
                    let before = await document.snapshot()
                    do {
                        let prepared = try await document.prepareEdit(edits, label: "Transfer")
                        _ = try await document.apply(prepared.edit, id: UUID())
                        XCTFail("Accepted incompatible \(route)")
                    } catch { XCTAssertTrue(error.localizedDescription.contains("DataVersion"), error.localizedDescription) }
                    let after = await document.snapshot()
                    let status = await document.status()
                    XCTAssertEqual(after.stateDigest, before.stateDigest)
                    XCTAssertFalse(status.isDirty)
                    XCTAssertFalse(status.canUndo)
                    XCTAssertEqual(try fixture.files(), files)
                }
            }
        }
    }

    func testImmediateRefusalKeepsEarlierDirtyWorkAndAllSourceFiles() async throws {
        let fixture = try VersionWorld()
        defer { fixture.base.remove() }
        let point = SaveWorldFixture.distant
        _ = try await fixture.document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
        let captured = try await fixture.capture()
        let before = await fixture.document.snapshot()
        let files = try fixture.files()
        do {
            _ = try await fixture.document.edit(fixture.edits(.move, capture: captured), label: "Move", id: UUID())
            XCTFail("Immediate Move accepted incompatible data")
        } catch { XCTAssertTrue(error.localizedDescription.contains("DataVersion")) }
        let after = await fixture.document.snapshot()
        let status = await fixture.document.status()
        let history = await fixture.document.history()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(try fixture.files(), files)
    }

    func testTransfersUseEntityVersionsEvenWhenTerrainVersionsDiffer() async throws {
        for version in [3700, 3955] {
            let terrain = version == 3700 ? 3955 : 3700
            for targetVersion: EntityVersion? in [nil, .known(version)] {
                for route in Route.allCases {
                    let fixture = try VersionWorld(sourceTerrain: terrain, sourceVersion: version, targetTerrain: version, targetVersion: targetVersion)
                    defer { fixture.base.remove() }
                    try await fixture.savedTransfer(route, name: "v\(version)-\(route)-\(targetVersion == nil ? "new" : "existing")")
                }
            }
        }
    }

    func testLegacyEntityCanUseAnExistingLegacyContainerInModernTerrain() async throws {
        for route in [Route.copy, .move] {
            let fixture = try VersionWorld(targetVersion: .known(3700))
            defer { fixture.base.remove() }
            try await fixture.savedTransfer(route, name: "legacy-header-\(route)")
        }
    }

    func testTheItemSchemaBoundaryCannotBeCrossedInEitherDirection() async throws {
        for (source, target) in [(3700, 3837), (3837, 3700), (3837, 3955), (3955, 3837)] {
            let fixture = try VersionWorld(sourceTerrain: source, sourceVersion: source, targetTerrain: target)
            defer { fixture.base.remove() }
            let capture = try await fixture.capture()
            for route in [Route.copy, .move] {
                do {
                    _ = try await fixture.document.edit(fixture.edits(route, capture: capture), label: "Transfer", id: UUID())
                    XCTFail("Version conversion was accepted")
                } catch { XCTAssertTrue(error.localizedDescription.contains("DataVersion")) }
            }
            let status = await fixture.document.status()
            XCTAssertFalse(status.canUndo)
            XCTAssertFalse(status.isDirty)
        }
    }

    func testBlockAndEntityCaptureChecksOnlyTheIncludedContents() async throws {
        let fixture = try VersionWorld()
        defer { fixture.base.remove() }
        let source = BlockPosition(x: 3, y: 2, z: 3)
        let request = SelectionRequest(selection: BlockSelection(source, source))
        do {
            _ = try await fixture.document.readSelection(request)
            XCTFail("Mixed block/entity schemas were declared uniform")
        } catch { XCTAssertTrue(error.localizedDescription.contains("DataVersion")) }
        let blocks = try await fixture.document.readSelection(request, includingEntities: false)
        XCTAssertEqual(blocks.value.dataVersion, 3955)
        XCTAssertNil(blocks.value.entities)
        let empty = try await fixture.document.readSelection(SelectionRequest(selection: request.selection, cells: []))
        XCTAssertNil(empty.value.entities)
        let elsewhere = try await fixture.document.readSelection(SelectionRequest(selection: BlockSelection(.zero, .zero)))
        XCTAssertEqual(elsewhere.value.dataVersion, 3955)
        let raw = try XCTUnwrap(fixture.backing.source(source.column)).column
        XCTAssertEqual(try ClipboardCapture.read(request.selection, columns: [source.column: raw]).entities?.first?["Item"]?["Count"], .byte(64))
    }

    func testUnknownEntityHeadersArePreservedAndCannotAcquireTheTerrainVersion() async throws {
        for header: NBT? in [nil, .string("unknown"), .int(0)] {
            let fixture = try VersionWorld()
            defer { fixture.base.remove() }
            var root = try SaveWorldFixture.fields(fixture.base.root(folder: "entities"))
            root["DataVersion"] = header
            try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(root))], to: fixture.base.world.appendingPathComponent("entities"))
            let column = try XCTUnwrap(fixture.backing.source(SaveWorldFixture.first)).column
            XCTAssertEqual(column.entityVersion, header == .int(0) ? .known(0) : .unknown)
            XCTAssertNotEqual(column.entityDataVersion, column.dataVersion)
            XCTAssertEqual(column.entities.first?.version, column.entityVersion)
            do {
                _ = try await fixture.capture()
                XCTFail("Unknown version was promoted to terrain DataVersion")
            } catch { XCTAssertTrue(error.localizedDescription.contains("DataVersion")) }
            XCTAssertEqual(try fixture.base.root(folder: "entities"), .compound(root))
        }
    }

    func testEntityOnlyExportKeepsTheActualContainerSchema() async throws {
        let fixture = try VersionWorld()
        defer { fixture.base.remove() }
        let capture = try await fixture.capture()
        let path = fixture.base.world.appendingPathComponent("entity-export.nbt")
        try StructureFormat.write(capture.value, to: path)
        let reopened = try StructureFormat.read(path)
        XCTAssertEqual(reopened.dataVersion, 3700)
        XCTAssertEqual(reopened.entities?.first?["Item"], fixture.item)
    }

    func testPassengerMoveUsesItsOwningFileAndCopyChecksTheNewOwner() async throws {
        let fixture = try VersionWorld()
        defer { fixture.base.remove() }
        var root = try SaveWorldFixture.fields(fixture.base.root(folder: "entities"))
        var child = try SaveWorldFixture.fields(XCTUnwrap(root["Entities"]?.items.first))
        child["UUID"] = .ints([0, 0, 0, 78])
        child["Pos"] = .list(type: 6, [.double(16.5), .double(2), .double(3.5)])
        let parent: NBT = .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, 77]),
            "Pos": .list(type: 6, [.double(3.5), .double(2), .double(3.5)]), "Passengers": .list(type: 10, [.compound(child)]),
        ])
        root["Entities"] = .list(type: 10, [parent])
        try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(root))], to: fixture.base.world.appendingPathComponent("entities"))
        let column = try await fixture.document.column(SaveWorldFixture.first)
        let passenger = try XCTUnwrap(column?.entities.first { $0.id == "minecraft:item" })
        XCTAssertEqual(passenger.containerColumn, SaveWorldFixture.first)
        XCTAssertEqual(passenger.version, .known(3700))
        let point = try EntityTree.block(passenger.data)
        let capture = try await fixture.document.readSelection(SelectionRequest(selection: BlockSelection(point, point), entity: passenger))
        let moved = try PlacementPlan(clipboard: capture.value, origin: point, source: capture, blocks: false).movingEntity(to: VersionWorld.target)
        _ = try await fixture.document.edit(moved.edits(), label: "Move passenger", id: UUID())
        _ = try await fixture.document.save()
        let saved = try fixture.base.root(folder: "entities")
        let savedChild = try XCTUnwrap(saved["Entities"]?.items.first?["Passengers"]?.items.first)
        XCTAssertEqual(saved["DataVersion"], .int(3700))
        XCTAssertEqual(savedChild["Item"], fixture.item)
        XCTAssertEqual(savedChild["UUID"], child["UUID"])
        XCTAssertEqual(try EntityTree.position(savedChild), VersionWorld.target)
        XCTAssertNil(try AnvilReader(world: fixture.base.world).source(SaveWorldFixture.neighbor, folder: "entities"))
        try fixture.emit(saved, name: "passenger-owner")
        let copied = try PlacementPlan(clipboard: capture.value, origin: point, blocks: false).movingEntity(to: VersionWorld.target)
        do {
            _ = try await fixture.document.edit(copied.edits(), label: "Copy passenger", id: UUID())
            XCTFail("A new owner accepted a different entity schema")
        } catch { XCTAssertTrue(error.localizedDescription.contains("DataVersion")) }
    }

    func testMixedSchemaGroupsCanMoveLocallyButCannotClaimAUniformClipboard() async throws {
        let fixture = try VersionWorld(targetVersion: .known(3955))
        defer { fixture.base.remove() }
        var second = try SaveWorldFixture.fields(fixture.base.root(SaveWorldFixture.neighbor, folder: "entities"))
        var node = try SaveWorldFixture.fields(XCTUnwrap(fixture.base.root(folder: "entities")["Entities"]?.items.first))
        node["UUID"] = .ints([0, 0, 0, 79])
        node["Pos"] = .list(type: 6, [.double(20.5), .double(2), .double(3.5)])
        node["Item"] = .compound(["id": .string("minecraft:diamond"), "count": .int(64)])
        second["Entities"] = .list(type: 10, [.compound(node)])
        try AnvilWriter.write([SaveWorldFixture.neighbor: NBTWriter.encode(.compound(second))], to: fixture.base.world.appendingPathComponent("entities"))
        let a = try await fixture.document.column(SaveWorldFixture.first)
        let b = try await fixture.document.column(SaveWorldFixture.neighbor)
        let group = try EntitySelection([XCTUnwrap(a?.entities.first), XCTUnwrap(b?.entities.first)])
        do {
            _ = try await fixture.document.readSelection(SelectionRequest(selection: group.bounds, group: group))
            XCTFail("Mixed entity schemas were labelled with a single version")
        } catch { XCTAssertTrue(error.localizedDescription.contains("DataVersion")) }
        let plan = try EntityGroupEdit(before: group, after: group.moved(by: SIMD3(1, 0, 0)))
        _ = try await fixture.document.edit(plan.edits(), label: plan.label, id: UUID())
        _ = try await fixture.document.save()
        XCTAssertEqual(try fixture.base.root(folder: "entities")["DataVersion"], .int(3700))
        XCTAssertEqual(try fixture.base.root(SaveWorldFixture.neighbor, folder: "entities")["DataVersion"], .int(3955))
        XCTAssertEqual(try fixture.base.root(folder: "entities")["Entities"]?.items.first?["Item"], fixture.item)
    }

    func testEntityOnlyExportKeepsTheActualSchemaAndTypedInventory() async throws {
        let fixture = try VersionWorld()
        defer { fixture.base.remove() }
        let capture = try await fixture.capture()
        let path = fixture.base.world.appendingPathComponent("export.nbt")
        try StructureFormat.write(capture.value, to: path)
        let reopened = try StructureFormat.read(path)
        XCTAssertEqual(reopened.dataVersion, 3700)
        XCTAssertEqual(reopened.entities, capture.value.entities)
        XCTAssertEqual(reopened.entities?.first?["Item"]?["Count"], .byte(64))
    }

    private enum Route: String, CaseIterable { case copy, move, transform, group }

    private struct VersionWorld {
        let base: SaveWorldFixture
        let backing: DocumentPersistence
        let document: WorldDocument
        let sourceVersion: Int
        let targetTerrain: Int
        let targetVersion: EntityVersion?
        let item: NBT
        static let target = SIMD3<Double>(20.5, 2, 3.5)

        init(sourceTerrain: Int = 3955, sourceVersion: Int = 3700, targetTerrain: Int = 3955, targetVersion: EntityVersion? = nil) throws {
            let base = try SaveWorldFixture(version: sourceTerrain)
            self.base = base
            self.sourceVersion = sourceVersion
            self.targetTerrain = targetTerrain
            self.targetVersion = targetVersion
            var destination = try SaveWorldFixture.fields(base.root(SaveWorldFixture.neighbor))
            destination["DataVersion"] = .int(Int32(targetTerrain))
            try AnvilWriter.write([SaveWorldFixture.neighbor: NBTWriter.encode(.compound(destination))], to: base.world.appendingPathComponent("region"))
            item = .compound([
                "id": .string("minecraft:diamond"), sourceVersion >= 3837 ? "count" : "Count": sourceVersion >= 3837 ? .int(64) : .byte(64),
                "Foreign": .long(9_007_199_254_740_993), "ForeignEmpty": .list(type: 4, []),
            ])
            let node: NBT = .compound([
                "id": .string("minecraft:item"), "UUID": .ints([0, 0, 0, 77]), "Item": item,
                "Pos": .list(type: 6, [.double(3.5), .double(2), .double(3.5)]), "Rotation": .list(type: 5, [.float(0), .float(0)]),
                "Motion": .list(type: 6, [.double(0), .double(0), .double(0)]), "Age": .short(0), "PickupDelay": .short(0),
            ])
            var payloads = [
                SaveWorldFixture.first: try NBTWriter.encode(
                    .compound([
                        "DataVersion": .int(Int32(sourceVersion)), "Position": .ints([0, 0]), "Entities": .list(type: 10, [node]),
                        "Foreign": SaveWorldFixture.typed,
                    ]))
            ]
            if let targetVersion {
                var fields = NBTCompound(["Position": .ints([1, 0]), "Entities": .list(type: 10, []), "Foreign": SaveWorldFixture.typed])
                fields["DataVersion"] = targetVersion.value.map { .int(Int32($0)) }
                payloads[SaveWorldFixture.neighbor] = try NBTWriter.encode(.compound(fields))
            }
            try AnvilWriter.write(payloads, to: base.world.appendingPathComponent("entities"))
            backing = .world(base.world)
            document = base.document()
        }

        func capture() async throws -> CapturedSelection {
            let column = try await document.column(SaveWorldFixture.first)
            let selected = try XCTUnwrap(column?.entities.first)
            let point = try EntityTree.block(selected.data)
            return try await document.readSelection(SelectionRequest(selection: BlockSelection(point, point), entity: selected))
        }

        func edits(_ route: Route, capture: CapturedSelection) throws -> [RegionEdit] {
            let selected = try XCTUnwrap(capture.request?.entity)
            switch route {
            case .copy, .move:
                return try PlacementPlan(clipboard: capture.value, origin: .init(x: 3, y: 2, z: 3), source: route == .move ? capture : nil, blocks: false)
                    .movingEntity(to: Self.target).edits()
            case .transform:
                var pose = EntityPose(selected)
                pose.position = Self.target
                return try EntityTransformPlan(before: selected, after: EntityTransform.applying(pose, to: selected), label: "Move").edits()
            case .group:
                let group = try EntitySelection([selected])
                return try EntityGroupEdit(before: group, after: group.moved(by: SIMD3(17, 0, 0))).edits()
            }
        }

        func files() throws -> [Data] {
            try ["region/r.0.0.mca", "region/r.1.0.mca", "entities/r.0.0.mca", "poi/r.0.0.mca"].map {
                try Data(contentsOf: base.world.appendingPathComponent($0))
            }
        }

        func savedTransfer(_ route: Route, name: String) async throws {
            let captured = try await capture()
            let initial = try base.root(folder: "entities")
            let selected = try XCTUnwrap(captured.request?.entity)
            let prepared = try await document.prepareEdit(edits(route, capture: captured), label: "Transfer")
            let before = await document.status()
            XCTAssertFalse(before.isDirty)
            _ = try await document.apply(prepared.edit, id: UUID())
            for phase in 0..<3 {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let source = try base.root(folder: "entities")
                if phase == 1 {
                    XCTAssertEqual(source["Entities"], initial["Entities"])
                } else {
                    let target = try base.root(SaveWorldFixture.neighbor, folder: "entities")
                    XCTAssertEqual(target["DataVersion"]?.integer, targetVersion?.value ?? targetTerrain)
                    let placed = try XCTUnwrap(target["Entities"]?.items.first)
                    XCTAssertEqual(placed["Item"], item)
                    XCTAssertEqual(try EntityTree.position(placed), Self.target)
                    if route == .copy {
                        XCTAssertEqual(source["Entities"], initial["Entities"])
                        XCTAssertNotEqual(placed["UUID"], selected.data["UUID"])
                    } else {
                        XCTAssertTrue(source["Entities"]?.items.isEmpty == true)
                        XCTAssertEqual(placed["UUID"], selected.data["UUID"])
                    }
                    if phase == 2 { try emit(target, name: name) }
                }
            }
        }

        func emit(_ root: NBT, name: String) throws {
            guard let path = ProcessInfo.processInfo.environment["STRUCTURA_ENTITY_VERSION_INPUTS"] else { return }
            let directory = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try SNBT.encode(root).write(to: directory.appendingPathComponent(name + ".snbt"), atomically: true, encoding: .utf8)
        }
    }
}
