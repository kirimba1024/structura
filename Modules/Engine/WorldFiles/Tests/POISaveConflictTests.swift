import Concurrency
import Document
import Formats
import Foundation
import Synchronization
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class POISaveConflictTests: XCTestCase {
    func testChangeBetweenPlanningAndFilePreparationRefusesAndRetryPreservesExternalData() async throws {
        try await checkChange(.betweenPlanAndFiles)
    }

    func testChangeBeforePlanningPreservesClaimsAndUntouchedSections() async throws {
        try await checkChange(.beforePlanning)
    }

    func testChangeAfterFilePreparationRefusesAndRetryPreservesExternalData() async throws {
        try await checkChange(.afterPreparation)
    }

    func testNeighborChangeInTheSameRegionBetweenPlanningAndPreparationIsPreserved() async throws {
        try await checkChange(.betweenPlanAndFiles, mutation: .neighbor)
    }

    func testMissingPOIAppearingDuringPreparationRefusesAndRetryInvalidatesTheNewData() async throws {
        for initial in [POIInitial.missingChunk, .missingRegion, .emptyRegion] {
            for phase in [POIConflictPhase.betweenPlanAndFiles, .afterPreparation] {
                try await checkChange(phase, initial: initial)
            }
        }
    }

    func testPOIAppearingBeforePlanningIsPreservedAndInvalidated() async throws {
        try await checkChange(.beforePlanning, initial: .missingRegion)
    }

    func testPOIDeletionDuringPreparationRefusesAndRetryDoesNotRecreateIt() async throws {
        for mutation in [POIMutation.deleteChunk, .deleteRegion] {
            for phase in [POIConflictPhase.betweenPlanAndFiles, .afterPreparation] {
                try await checkChange(phase, mutation: mutation)
            }
        }
    }

    func testAlreadyInvalidPOIStillRejectsChangesWhenNoPOIWriteWasPrepared() async throws {
        for phase in [POIConflictPhase.betweenPlanAndFiles, .afterPreparation] {
            try await checkChange(phase, initial: .invalid)
        }
    }

    func testMissingPOIIsNotCreatedBySave() async throws {
        for initial in [POIInitial.missingChunk, .missingRegion, .emptyRegion] {
            let fixture = try POIConflictFixture(initial: initial)
            defer { fixture.remove() }
            let file = fixture.world.appendingPathComponent("poi/r.0.0.mca")
            let before = try FileManager.default.fileExists(atPath: file.path) ? Data(contentsOf: file) : nil
            let document = fixture.document()
            try await fixture.edit(document)
            _ = try await document.save()
            let after = try FileManager.default.fileExists(atPath: file.path) ? Data(contentsOf: file) : nil
            XCTAssertEqual(after, before)
            XCTAssertNil(try AnvilReader(world: fixture.world).source(POIConflictFixture.first, folder: "poi"))
            try await assertSaved(document, fixture: fixture)
        }
    }

    func testExternalPayloadChangeWithoutARegionChangeRefusesAndRetryPreservesIt() async throws {
        for phase in [POIConflictPhase.betweenPlanAndFiles, .afterPreparation] {
            let fixture = try POIConflictFixture()
            defer { fixture.remove() }
            let region = fixture.world.appendingPathComponent("poi/r.0.0.mca")
            let external = fixture.world.appendingPathComponent("poi/c.0.0.mcc")
            try NBTWriter.encode(fixture.poi).write(to: external)
            var bytes = try Data(contentsOf: region)
            let location = bytes.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            let offset = (location >> 8) * 4096
            bytes.replaceSubrange(offset..<offset + 5, with: [0, 0, 0, 1, 131])
            try bytes.write(to: region)
            XCTAssertTrue(try XCTUnwrap(AnvilReader(world: fixture.world).source(POIConflictFixture.first, folder: "poi")).external)
            let updated = try fixture.externallyUpdatedPOI()
            let backing = POIConflictBacking(backing: .world(fixture.world), phase: phase) {
                try NBTWriter.encode(updated).write(to: external)
            }
            let document = fixture.document(backing)
            try await fixture.edit(document)
            try await refuseSave(document, fixture: fixture)
            XCTAssertEqual(try Data(contentsOf: region), bytes)
            XCTAssertEqual(try fixture.root(folder: "poi"), updated)
            _ = try await document.save()
            XCTAssertEqual(try fixture.root(folder: "poi"), try fixture.invalidated(updated))
            XCTAssertEqual(try fixture.root(POIConflictFixture.neighbor, folder: "poi"), fixture.neighborRoot)
            try await assertSaved(document, fixture: fixture)
        }
    }

    func testTerrainChangeInTheSameWindowRefusesSave() async throws {
        let fixture = try POIConflictFixture()
        defer { fixture.remove() }
        var changed = try SaveWorldFixture.fields(fixture.terrain)
        changed["mod:external"] = .long(9_007_199_254_740_993)
        let bytes = try NBTWriter.encode(.compound(changed))
        let backing = POIConflictBacking(backing: .world(fixture.world), phase: .betweenPlanAndFiles) {
            try AnvilWriter.write([POIConflictFixture.first: bytes], to: fixture.world.appendingPathComponent("region"))
        }
        let document = fixture.document(backing)
        try await fixture.edit(document)
        let before = await document.snapshot()
        let history = await document.history()
        do {
            _ = try await document.save()
            XCTFail("An external terrain change was overwritten")
        } catch {
            XCTAssertFalse(error is SaveInstallationFailure)
            XCTAssertTrue(error.localizedDescription.contains("source changed"), error.localizedDescription)
        }
        XCTAssertEqual(try fixture.root(folder: "region"), .compound(changed))
        XCTAssertEqual(try fixture.root(folder: "poi"), fixture.poi)
        let after = await document.snapshot()
        let afterHistory = await document.history()
        let status = await document.status()
        let files = await document.savedFiles
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(afterHistory, history)
        XCTAssertTrue(status.isDirty)
        XCTAssertFalse(status.saving)
        XCTAssertTrue(files.isEmpty)
    }

    func testRemovingAnUndoneCreatedColumnRejectsPOIAppearingDuringPreparation() async throws {
        for phase in [POIConflictPhase.betweenPlanAndFiles, .afterPreparation] {
            let fixture = try POIConflictFixture(initial: .missingRegion)
            defer { fixture.remove() }
            try AnvilWriter.write([:], to: fixture.world.appendingPathComponent("region"), removing: [POIConflictFixture.first])
            let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("POI conflict")])])
            try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: fixture.world.appendingPathComponent("level.dat"))
            let document = fixture.document()
            _ = try await document.createColumns(BlockSelection(.zero, .zero), id: UUID())
            _ = try await document.save()
            _ = try await document.undo(id: UUID())
            let updated = try fixture.externallyUpdatedPOI()
            let backing = POIConflictBacking(backing: .world(fixture.world), phase: phase) {
                try AnvilWriter.write([POIConflictFixture.first: NBTWriter.encode(updated)], to: fixture.world.appendingPathComponent("poi"))
            }
            try await refuseSave(document, fixture: fixture, destination: backing)
            XCTAssertEqual(try fixture.root(folder: "poi"), updated)
            XCTAssertNotNil(try AnvilReader(world: fixture.world).source(POIConflictFixture.first))
            _ = try await document.save()
            for folder in ["region", "entities", "poi"] {
                XCTAssertNil(try AnvilReader(world: fixture.world).source(POIConflictFixture.first, folder: folder))
            }
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
        }
    }

    private func checkChange(_ phase: POIConflictPhase, initial: POIInitial = .present, mutation: POIMutation = .replace) async throws {
        let fixture = try POIConflictFixture(initial: initial)
        defer { fixture.remove() }
        let external = try fixture.externallyUpdatedPOI()
        let neighbor: NBT = .compound(["DataVersion": .int(3955), "Sections": .compound([:]), "mod:external": .long(99)])
        let changes = try [POIConflictFixture.first: NBTWriter.encode(external), POIConflictFixture.neighbor: NBTWriter.encode(neighbor)]
        let backing = POIConflictBacking(backing: .world(fixture.world), phase: phase) {
            let folder = fixture.world.appendingPathComponent("poi")
            switch mutation {
            case .replace: try AnvilWriter.write(changes, to: folder)
            case .neighbor: try AnvilWriter.write([POIConflictFixture.neighbor: NBTWriter.encode(neighbor)], to: folder)
            case .deleteChunk:
                try AnvilWriter.write([POIConflictFixture.neighbor: NBTWriter.encode(neighbor)], to: folder, removing: [POIConflictFixture.first])
            case .deleteRegion: try FileManager.default.removeItem(at: folder.appendingPathComponent("r.0.0.mca"))
            }
        }
        let document = fixture.document(backing)
        try await fixture.edit(document)
        if phase != .beforePlanning, mutation != .neighbor {
            try await refuseSave(document, fixture: fixture)
            if mutation == .replace {
                XCTAssertEqual(try fixture.root(folder: "poi"), external)
            } else {
                XCTAssertNil(try AnvilReader(world: fixture.world).source(POIConflictFixture.first, folder: "poi"))
            }
        }
        _ = try await document.save()
        if mutation == .replace || mutation == .neighbor {
            XCTAssertEqual(try fixture.root(folder: "poi"), try fixture.invalidated(mutation == .neighbor ? fixture.poi : external))
        } else {
            XCTAssertNil(try AnvilReader(world: fixture.world).source(POIConflictFixture.first, folder: "poi"))
        }
        if mutation != .deleteRegion { XCTAssertEqual(try fixture.root(POIConflictFixture.neighbor, folder: "poi"), neighbor) }
        try await assertSaved(document, fixture: fixture)
    }

    private func refuseSave(_ document: WorldDocument, fixture: POIConflictFixture, destination: (any DocumentBacking)? = nil) async throws {
        let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let beforeTerrain = try Data(contentsOf: file)
        let before = await document.snapshot()
        let history = await document.history()
        let files = await document.savedFiles
        do {
            _ = try await document.save(destination: destination)
            XCTFail("An external POI change was accepted")
        } catch {
            XCTAssertFalse(error is SaveInstallationFailure, error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("Point-of-interest data changed"), error.localizedDescription)
        }
        XCTAssertEqual(try Data(contentsOf: file), beforeTerrain)
        let after = await document.snapshot()
        let afterHistory = await document.history()
        let afterFiles = await document.savedFiles
        let status = await document.status()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(afterHistory, history)
        XCTAssertEqual(afterFiles, files)
        XCTAssertTrue(status.isDirty)
        XCTAssertFalse(status.saving)
    }

    private func assertSaved(_ document: WorldDocument, fixture: POIConflictFixture) async throws {
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertTrue(status.canUndo)
        XCTAssertFalse(status.saving)
        let reopened = try XCTUnwrap(DocumentPersistence.world(fixture.world).source(POIConflictFixture.first))
        XCTAssertEqual(reopened.column.sections[0]?.state(1, 1, 1).name, "minecraft:glass")
    }
}

private enum POIConflictPhase: Sendable {
    case beforePlanning, betweenPlanAndFiles, afterPreparation
}

private enum POIInitial {
    case present, invalid, missingChunk, missingRegion, emptyRegion
}

private enum POIMutation {
    case replace, neighbor, deleteChunk, deleteRegion
}

private final class POIConflictBacking: DocumentBacking {
    let backing: DocumentPersistence
    let phase: POIConflictPhase
    let mutate: @Sendable () throws -> Void
    private let mutated = Mutex(false)
    var url: URL { backing.url }
    var isWorld: Bool { true }
    var structureVersion: Int? { nil }

    init(backing: DocumentPersistence, phase: POIConflictPhase, mutate: @escaping @Sendable () throws -> Void) {
        self.backing = backing
        self.phase = phase
        self.mutate = mutate
    }

    func growthInfo() throws -> DocumentGrowthInfo { try backing.growthInfo() }
    func editingHeight() throws -> WorldHeight? { try backing.editingHeight() }
    func source(_ address: ColumnAddress) throws -> DocumentSource? { try backing.source(address) }
    func checkSources(_ expected: [ColumnAddress: Data]) throws { try backing.checkSources(expected) }

    private func mutateOnce() throws {
        let run = mutated.withLock { value in
            if value { return false }
            value = true
            return true
        }
        if run { try mutate() }
    }

    func prepare(view: DocumentView, sources: [ColumnAddress: Data], progress: @Sendable (LoadingStep) -> Void) throws -> any PreparedDocumentSave {
        if phase == .beforePlanning { try mutateOnce() }
        let failure = Mutex<(any Error)?>(nil)
        let prepared: any PreparedDocumentSave
        do {
            prepared = try backing.prepare(view: view, sources: sources) { step in
                if self.phase == .betweenPlanAndFiles, step.title == "Preparing changed files" {
                    do { try self.mutateOnce() } catch { failure.withLock { $0 = error } }
                }
                progress(step)
            }
        } catch {
            if let mutationError = failure.withLock({ $0 }) { throw mutationError }
            throw error
        }
        do {
            if let error = failure.withLock({ $0 }) { throw error }
            if phase == .afterPreparation { try mutateOnce() }
        } catch {
            prepared.release()
            throw error
        }
        return prepared
    }
}

private struct POIConflictFixture: Sendable {
    static let first = ColumnAddress(x: 0, z: 0)
    static let neighbor = ColumnAddress(x: 1, z: 0)
    let world: URL
    let terrain: NBT
    let poi: NBT
    let neighborRoot: NBT = .compound(["DataVersion": .int(3955), "Sections": .compound([:]), "mod:external": .long(9)])

    init(initial: POIInitial = .present) throws {
        world = try makeTestWorld()
        let input = try XCTUnwrap(AnvilReader(world: world).source(Self.first))
        var decoder = NBTReader(try AnvilReader.payload(input))
        var fields = try SaveWorldFixture.fields(decoder.read())
        fields["DataVersion"] = .int(3955)
        fields["Status"] = .string("minecraft:full")
        fields["Heightmaps"] = nil
        fields["isLightOn"] = .byte(1)
        let palette = try [BlockCatalog.resolve("stone"), BlockCatalog.resolve("composter[level=0]")]
        let sections = (0...1).map { y -> NBT in
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[BlockPosition(x: 2, y: 1, z: 2).index] = 1
            indices[BlockPosition(x: 3, y: 1, z: 3).index] = 1
            let page = SectionPage(y: y, palette: palette, indices: indices)
            return .compound([
                "Y": .byte(Int8(y)), "block_states": AnvilWriter.blockStates(page),
                "biomes": .compound(["palette": .list(type: 8, [.string("minecraft:plains")])]),
            ])
        }
        fields["sections"] = .list(type: 10, sections)
        fields["block_entities"] = .list(type: 10, [])
        fields["block_ticks"] = .list(type: 10, [])
        fields["fluid_ticks"] = .list(type: 10, [])
        terrain = .compound(fields)
        try AnvilWriter.write([Self.first: NBTWriter.encode(terrain)], to: world.appendingPathComponent("region"))
        poi = .compound([
            "DataVersion": .int(3955), "mod:epoch": .long(7),
            "Sections": .compound([
                "0": .compound(["Valid": .byte(initial == .invalid ? 0 : 1), "Records": .list(type: 10, [Self.record(2, 1, 2)])]),
                "1": .compound(["Valid": .byte(1), "Records": .list(type: 10, [Self.record(2, 17, 2)])]),
            ]),
        ])
        let folder = world.appendingPathComponent("poi")
        switch initial {
        case .present, .invalid:
            try AnvilWriter.write([Self.first: NBTWriter.encode(poi), Self.neighbor: NBTWriter.encode(neighborRoot)], to: folder)
        case .missingChunk: try AnvilWriter.write([Self.neighbor: NBTWriter.encode(neighborRoot)], to: folder)
        case .missingRegion: break
        case .emptyRegion:
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appendingPathComponent("r.0.0.mca"))
        }
    }

    static func record(_ x: Int32, _ y: Int32, _ z: Int32, tickets: Int32 = 1) -> NBT {
        .compound(["pos": .ints([x, y, z]), "type": .string("minecraft:farmer"), "free_tickets": .int(tickets)])
    }

    func externallyUpdatedPOI() throws -> NBT {
        var root = try SaveWorldFixture.fields(poi)
        root["mod:epoch"] = .long(9_007_199_254_740_993)
        root["Sections"] = .compound([
            "0": .compound(["Valid": .byte(1), "Records": .list(type: 10, [Self.record(2, 1, 2, tickets: 0)])]),
            "1": .compound([
                "Valid": .byte(1), "Records": .list(type: 10, [Self.record(2, 17, 2), Self.record(3, 17, 3, tickets: 0)]),
                "mod:typed": .list(type: 4, []),
            ]),
        ])
        return .compound(root)
    }

    func invalidated(_ value: NBT) throws -> NBT {
        var root = try SaveWorldFixture.fields(value)
        var sections = try SaveWorldFixture.fields(XCTUnwrap(root["Sections"]))
        var first = try SaveWorldFixture.fields(XCTUnwrap(sections["0"]))
        first["Valid"] = .byte(0)
        sections["0"] = .compound(first)
        root["Sections"] = .compound(sections)
        return .compound(root)
    }

    func root(_ address: ColumnAddress = Self.first, folder: String) throws -> NBT {
        let input = try XCTUnwrap(AnvilReader(world: world).source(address, folder: folder))
        var decoder = NBTReader(try AnvilReader.payload(input))
        return try decoder.read()
    }

    func document(_ backing: (any DocumentBacking)? = nil) -> WorldDocument {
        WorldDocument(world: world, persistence: backing ?? DocumentPersistence.world(world)) { try DocumentPersistence.world(world).source($0) }
    }

    func edit(_ document: WorldDocument) async throws {
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(point, point), with: BlockCatalog.resolve("glass"), id: UUID())
    }

    func remove() { try? FileManager.default.removeItem(at: world) }
}
