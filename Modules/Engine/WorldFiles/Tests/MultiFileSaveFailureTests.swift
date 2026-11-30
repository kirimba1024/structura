import Concurrency
import Document
import FileIO
import Formats
import Synchronization
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class MultiFileSaveFailureTests: XCTestCase {
    func testStructureFailureBeforeOrAfterReplacementKeepsReceiptsAndAllowsRetryOrUndo() async throws {
        for format in ["nbt", "snbt", "schem", "litematic", "mcstructure"] {
            for after in [false, true] {
                for undo in [false, true] {
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: folder) }
                    let file = folder.appendingPathComponent("source." + format)
                    let stone = BlockState(name: "minecraft:stone", properties: [:])
                    let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [stone], indices: [0, 0], objects: [])
                    try StructureFormat.write(value, to: file)
                    let source = try StructureSource(file: file)
                    let backing = DocumentPersistence.structure(source)
                    let fault = SaveFault(index: 0, after: after)
                    let document = WorldDocument(world: file, bounds: source.bounds, persistence: FaultBacking(backing: backing, fault: fault)) {
                        try backing.source($0)
                    }
                    _ = try await document.fill(BlockSelection(.zero, .zero), with: SaveWorldFixture.glass, id: UUID())
                    do {
                        _ = try await document.save()
                        XCTFail("Expected a structure write failure")
                    } catch { XCTAssertTrue(after ? error is SaveInstallationFailure : error is SaveFault.Failure, error.localizedDescription) }
                    let failed = await document.status()
                    let files = await document.savedFiles
                    XCTAssertTrue(failed.isDirty)
                    XCTAssertFalse(failed.saving)
                    XCTAssertTrue(failed.canUndo)
                    XCTAssertEqual(files, after ? [SavedFileChange(file: file)] : [])
                    XCTAssertEqual(try StructureFormat.read(file).state(.zero), after ? SaveWorldFixture.glass : stone)
                    if undo {
                        _ = try await document.undo(id: UUID())
                        let undone = await document.status()
                        XCTAssertEqual(undone.isDirty, after)
                    }
                    _ = try await document.save()
                    let saved = await document.status()
                    XCTAssertFalse(saved.isDirty)
                    XCTAssertEqual(try StructureFormat.read(file).state(.zero), undo ? stone : SaveWorldFixture.glass)
                    if undo {
                        _ = try await document.redo(id: UUID())
                        _ = try await document.save()
                        XCTAssertEqual(try StructureFormat.read(file).state(.zero), SaveWorldFixture.glass)
                    }
                }
            }
        }
    }

    func testFirstStructureSaveLateFailureKeepsDestinationAndRejectsExternalChangesOnRetry() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("chosen.nbt")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        let source = try StructureSource(value: value, file: folder.appendingPathComponent("Untitled.nbt"))
        let backing = DocumentPersistence.structure(source)
        let fault = SaveFault(index: 0, after: true)
        let document = WorldDocument(world: source.file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        _ = try await document.fill(BlockSelection(.zero, .zero), with: SaveWorldFixture.glass, id: UUID())
        do {
            _ = try await document.save(destination: FaultBacking(backing: .newStructure(source, file), fault: fault))
            XCTFail("Expected late failure")
        } catch { XCTAssertTrue(error is SaveInstallationFailure, error.localizedDescription) }
        let destination = await document.persistence?.url
        let files = await document.savedFiles
        XCTAssertEqual(destination, file)
        XCTAssertEqual(files, [SavedFileChange(file: file)])
        let foreign = BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: [BlockState(name: "minecraft:dirt", properties: [:])], indices: value.indices,
            objects: [])
        try StructureFormat.write(foreign, to: file)
        let bytes = try Data(contentsOf: file)
        do {
            _ = try await document.save()
            XCTFail("Accepted an external replacement")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed"), error.localizedDescription) }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let status = await document.status()
        XCTAssertTrue(status.isDirty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.file.path))
    }

    func testCyclicTransfersPublishBothEntityRegionsTogetherAndRetryEveryFailure() async throws {
        for version in [3465, 3955] {
            for after in [false, true] {
                for index in 0..<4 {
                    let fixture = try SaveWorldFixture(version: version)
                    defer { fixture.remove() }
                    let other = try EntityTree.translated([fixture.parent], by: SIMD3(512, 0, 0), copy: true)[0]
                    var fields = try SaveWorldFixture.fields(fixture.root(folder: "entities"))
                    fields["Position"] = .ints([32, 0])
                    fields["Entities"] = .list(type: 10, [other])
                    try AnvilWriter.write([SaveWorldFixture.second: NBTWriter.encode(.compound(fields))], to: fixture.world.appendingPathComponent("entities"))
                    let first = try WorldEntity.read(.list(type: 10, [fixture.parent]), dataVersion: version)[0]
                    let second = try WorldEntity.read(.list(type: 10, [other]), dataVersion: version)[0]
                    let firstMoved = try EntityTree.translated([fixture.parent], by: SIMD3(512, 0, 0))[0]
                    let secondMoved = try EntityTree.translated([other], by: SIMD3(-512, 0, 0))[0]
                    let firstPlan = EntityTransformPlan(
                        before: first, after: try WorldEntity.read(.list(type: 10, [firstMoved]), dataVersion: version)[0], label: "Swap first")
                    let secondPlan = EntityTransformPlan(
                        before: second, after: try WorldEntity.read(.list(type: 10, [secondMoved]), dataVersion: version)[0], label: "Swap second")
                    let fault = SaveFault(index: index, after: after)
                    let backing = DocumentPersistence.world(fixture.world)
                    let document = fixture.document(backing: FaultBacking(backing: backing, fault: fault))
                    try await fixture.edit(document, entities: false)
                    _ = try await document.edit(firstPlan.edits() + secondPlan.edits(), label: "Swap parent trees", id: UUID())
                    let before = try [SaveWorldFixture.first, SaveWorldFixture.second].map { try fixture.root($0, folder: "entities")["Entities"] }
                    let ids = Set(try WorldEntity.read(.list(type: 10, [fixture.parent, other])).compactMap { EntityIdentity($0.data) })
                    do {
                        _ = try await document.save()
                        XCTFail("Expected injected cycle failure")
                    } catch { XCTAssertTrue(error is SaveFault.Failure || error is SaveInstallationFailure, error.localizedDescription) }
                    let disk = try [SaveWorldFixture.first, SaveWorldFixture.second].map { try backing.source($0)?.column.entities ?? [] }
                    XCTAssertEqual(Set(disk.flatMap { $0 }.compactMap { EntityIdentity($0.data) }), ids)
                    let lists = try [SaveWorldFixture.first, SaveWorldFixture.second].map { try fixture.root($0, folder: "entities")["Entities"] }
                    XCTAssertTrue(lists == before || lists == [.list(type: 10, [secondMoved]), .list(type: 10, [firstMoved])])
                    let status = await document.status()
                    XCTAssertTrue(status.isDirty)
                    XCTAssertTrue(status.canUndo)
                    _ = try await document.save()
                    XCTAssertEqual(try fixture.root(SaveWorldFixture.first, folder: "entities")["Entities"], .list(type: 10, [secondMoved]))
                    XCTAssertEqual(try fixture.root(SaveWorldFixture.second, folder: "entities")["Entities"], .list(type: 10, [firstMoved]))
                    let saved = await document.status()
                    XCTAssertFalse(saved.isDirty)
                    let files = try FileManager.default.contentsOfDirectory(at: fixture.world, includingPropertiesForKeys: nil)
                    XCTAssertFalse(files.contains { $0.lastPathComponent.hasPrefix(".structura-directory-") })
                }
            }
        }
    }
    func testEveryCrossRegionMoveFailureKeepsParentAndPassengerUUIDsAndConverges() async throws {
        for version in [3465, 3955] {
            for reverse in [false, true] {
                for after in [false, true] {
                    for index in 0..<5 {
                        let fixture = try EntityRegionMoveFixture(version: version, reverse: reverse)
                        defer { fixture.remove() }
                        let fault = SaveFault(index: index, after: after)
                        let document = fixture.base.document(backing: FaultBacking(backing: .world(fixture.base.world), fault: fault))
                        try await fixture.edit(document)
                        let label = "DataVersion \(version), reverse \(reverse), after \(after), install \(index)"
                        do {
                            _ = try await document.save()
                            XCTFail("Expected injected failure: " + label)
                        } catch { XCTAssertTrue(error is SaveFault.Failure || error is SaveInstallationFailure, label) }
                        XCTAssertEqual(fault.writes.count, 5, label)
                        XCTAssertTrue(fixture.identities.isSubset(of: try fixture.savedIdentities()), label)
                        let status = await document.status()
                        let history = await document.history()
                        XCTAssertTrue(status.isDirty, label)
                        XCTAssertTrue(status.canUndo, label)
                        XCTAssertEqual(history.cursor, 3, label)
                        _ = try await document.save()
                        let saved = await document.status()
                        XCTAssertFalse(saved.isDirty, label)
                        let reader = AnvilReader(world: fixture.base.world)
                        XCTAssertTrue(try reader.documentSource(fixture.source)?.column.entities.isEmpty == true, label)
                        XCTAssertEqual(
                            try reader.documentSource(fixture.target)?.column.entities.map(\.data),
                            try WorldEntity.read(.list(type: 10, [fixture.moved])).map(\.data), label)
                        XCTAssertEqual(try fixture.savedIdentities(), fixture.identities, label)
                        XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass, label)
                        XCTAssertEqual(try reader.read(SaveWorldFixture.second)?.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass, label)
                        XCTAssertEqual(try fixture.base.root(SaveWorldFixture.neighbor), try fixture.base.relitNeighbor(), label)
                        XCTAssertEqual(try Data(contentsOf: fixture.base.profile), fixture.base.profileBytes, label)
                        _ = try await document.travel(to: 0, id: UUID())
                        _ = try await document.save()
                        XCTAssertEqual(
                            try reader.documentSource(fixture.source)?.column.entities.map(\.data),
                            try WorldEntity.read(.list(type: 10, [fixture.parent])).map(\.data), label)
                        XCTAssertTrue(try reader.documentSource(fixture.target)?.column.entities.isEmpty == true, label)
                    }
                }
            }
        }
    }

    func testAnonymousCrossRegionMovePublishesBothRegionsTogetherAndRetries() async throws {
        for reverse in [false, true] {
            for afterExchange in [false, true] {
                let fixture = try EntityRegionMoveFixture(reverse: reverse, anonymous: true)
                defer { fixture.remove() }
                let fault = SaveFault(index: 3, after: afterExchange)
                let backing = DocumentPersistence.world(fixture.base.world)
                let document = fixture.base.document(backing: FaultBacking(backing: backing, fault: fault))
                let before = try WorldEntity.read(.list(type: 10, [fixture.parent]))[0]
                let after = try WorldEntity.read(.list(type: 10, [fixture.moved]))[0]
                let source = try EntityTree.block(before.data)
                let target = try EntityTree.block(after.data)
                let edits = [
                    RegionEdit(selection: BlockSelection(source, source), replacingEntities: RegionEntityReplacement(dataVersion: 3955, roots: [])),
                    RegionEdit(selection: BlockSelection(target, target), replacingEntities: RegionEntityReplacement(dataVersion: 3955, roots: [after.data])),
                ]
                _ = try await document.edit(edits, label: "Move anonymous tree", id: UUID())
                do {
                    _ = try await document.save()
                    XCTFail("Expected a directory exchange failure")
                } catch { XCTAssertTrue(error is SaveFault.Failure || error is SaveInstallationFailure) }
                let disk = try [fixture.source, fixture.target].map { try backing.source($0)?.column.entities ?? [] }
                let expected = try WorldEntity.read(.list(type: 10, [afterExchange ? fixture.moved : fixture.parent]), dataVersion: 3955)
                XCTAssertEqual(disk.flatMap { $0 }, expected)
                XCTAssertTrue(disk.flatMap { $0 }.allSatisfy { EntityIdentity($0.data) == nil })
                let failed = await document.status()
                XCTAssertTrue(failed.isDirty)
                XCTAssertTrue(failed.canUndo)
                _ = try await document.save()
                let saved = await document.status()
                XCTAssertFalse(saved.isDirty)
                XCTAssertTrue(try backing.source(fixture.source)?.column.entities.isEmpty == true)
                XCTAssertEqual(try backing.source(fixture.target)?.column.entities, try WorldEntity.read(.list(type: 10, [fixture.moved]), dataVersion: 3955))
                _ = try await document.undo(id: UUID())
                _ = try await document.save()
                XCTAssertEqual(try backing.source(fixture.source)?.column.entities, try WorldEntity.read(.list(type: 10, [fixture.parent]), dataVersion: 3955))
                XCTAssertTrue(try backing.source(fixture.target)?.column.entities.isEmpty == true)
            }
        }
    }

    func testLateRegionConflictReceiptsIncludeOnlyThePublishedRegion() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let backing = DocumentPersistence.world(fixture.world)
        let regions = fixture.world.appendingPathComponent("region")
        let first = regions.appendingPathComponent("r.0.0.mca")
        let second = regions.appendingPathComponent("r.1.0.mca")
        let poi = fixture.world.appendingPathComponent("poi/r.0.0.mca")
        let entities = fixture.world.appendingPathComponent("entities/r.0.0.mca")
        let untouched = try [poi, entities].map { try Data(contentsOf: $0) }
        let oldSecond = try XCTUnwrap(backing.source(SaveWorldFixture.second)).digest
        var foreignRoot = try SaveWorldFixture.fields(fixture.root(SaveWorldFixture.second))
        foreignRoot["test:external"] = .long(42)
        let prepared = try AnvilWriter.prepare([SaveWorldFixture.second: NBTWriter.encode(.compound(foreignRoot))], to: regions)
        let foreign = try XCTUnwrap(prepared.first { $0.file.path == second.path }?.data)
        let raced = SaveInstallOverride(backing: backing) { write in
            guard write.file.path == second.path else { return try write.install() }
            try write.install { target in
                try foreign.write(to: target, options: .atomic)
                return try DurableFile.digest(target)
            }
        }
        let document = fixture.document(backing: raced)
        try await fixture.edit(document)
        do {
            _ = try await document.save()
            XCTFail("Overwrote the conflicting region")
        } catch {
            let failure = try XCTUnwrap(error as? SaveInstallationFailure)
            XCTAssertTrue(failure.cause.localizedDescription.contains("r.1.0.mca changed outside Structura"))
            XCTAssertEqual(failure.installation.files, [SavedFileChange(file: first)])
            XCTAssertEqual(failure.installation.sources[SaveWorldFixture.first], try backing.source(SaveWorldFixture.first)?.digest)
            XCTAssertEqual(failure.installation.sources[SaveWorldFixture.second], oldSecond)
        }
        XCTAssertNotEqual(try backing.source(SaveWorldFixture.second)?.digest, oldSecond)
        XCTAssertEqual(try Data(contentsOf: second), foreign)
        XCTAssertEqual(try [poi, entities].map { try Data(contentsOf: $0) }, untouched)
        XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass)
        let receipts = await document.savedFiles
        let status = await document.status()
        XCTAssertEqual(receipts, [SavedFileChange(file: first)])
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
    }

    func testEveryFailureBeforeAnInstallKeepsWholeFilesAndRetryFinishesPOIAndEntities() async throws {
        try await failures(after: false)
    }

    func testEveryFailureAfterAnInstallKeepsReceiptsDirtyHistoryAndRetryFinishesTheSave() async throws {
        try await failures(after: true)
    }

    func testWorldSaveRetriesExternalEntityCleanupWithoutRewritingTheRegion() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let address = SaveWorldFixture.first
        let nearby = SaveWorldFixture.neighbor
        let folder = fixture.world.appendingPathComponent("entities")
        let region = folder.appendingPathComponent("r.0.0.mca")
        let external = folder.appendingPathComponent("c.0.0.mcc")
        let root = try fixture.root(folder: "entities")
        var neighbor = try SaveWorldFixture.fields(root)
        neighbor["Position"] = .ints([Int32(nearby.x), Int32(nearby.z)])
        neighbor["Entities"] = .list(type: 10, try EntityTree.translated([fixture.parent], by: SIMD3(16, 0, 0), copy: true))
        try AnvilWriter.write([nearby: NBTWriter.encode(.compound(neighbor))], to: folder)
        let externalBytes = try Deflater.encode(NBTWriter.encode(root))
        try externalBytes.write(to: external)
        var regionBytes = try Data(contentsOf: region)
        let offset = regionBytes.prefix(3).reduce(0) { $0 << 8 | Int($1) } * 4096
        regionBytes.replaceSubrange(offset..<offset + 5, with: [0, 0, 0, 1, 0x82])
        try regionBytes.write(to: region)

        let reader = AnvilReader(world: fixture.world)
        let neighborSource = try XCTUnwrap(reader.source(nearby, folder: "entities"))
        let backing = DocumentPersistence.world(fixture.world)
        let fault = SaveFault(index: 1, after: false)
        let document = fixture.document(backing: FaultBacking(backing: backing, fault: fault))
        let source = try XCTUnwrap(backing.source(address))
        let original = try XCTUnwrap(source.column.entities.first)
        var changed = try SaveWorldFixture.fields(original.data)
        changed["test:edited"] = .long(7)
        let values = try WorldEntity.read(.list(type: 10, [.compound(changed)]), dataVersion: 3955)
        let plan = EntityTransformPlan(before: original, after: try XCTUnwrap(values.first), label: "Edit entity")
        _ = try await document.edit(plan.edits(), label: plan.label, id: UUID())
        do {
            _ = try await document.save()
            XCTFail("Expected the external cleanup to fail")
        } catch let error as SaveInstallationFailure {
            XCTAssertEqual(error.installation.files, [SavedFileChange(file: region)])
        }
        XCTAssertEqual(fault.writes.map(\.file), [region, external])
        let installed = try Data(contentsOf: region)
        XCTAssertNotEqual(installed, regionBytes)
        XCTAssertFalse(try XCTUnwrap(reader.source(address, folder: "entities")).external)
        XCTAssertEqual(try backing.source(address)?.column.entities.first?.data["test:edited"], .long(7))
        XCTAssertEqual(try Data(contentsOf: external), externalBytes)
        let history = await document.history()

        let foreign = Data("External writer".utf8)
        try foreign.write(to: external)
        do {
            _ = try await document.save()
            XCTFail("Expected the retry to detect a changed external file")
        } catch { XCTAssertTrue(error.localizedDescription.contains(external.lastPathComponent), error.localizedDescription) }
        XCTAssertEqual(try Data(contentsOf: external), foreign)
        XCTAssertEqual(try Data(contentsOf: region), installed)
        let partial = await document.status()
        let partialFiles = await document.savedFiles
        XCTAssertTrue(partial.isDirty)
        XCTAssertEqual(partialFiles, [SavedFileChange(file: region)])

        try externalBytes.write(to: external)
        _ = try await document.save()
        let completed = await document.status()
        let completedHistory = await document.history()
        let completedFiles = await document.savedFiles
        XCTAssertFalse(completed.isDirty)
        XCTAssertEqual(completedHistory.entries, history.entries)
        XCTAssertEqual(completedFiles.filter(\.removed), [SavedFileChange(file: external, removed: true)])
        XCTAssertFalse(FileManager.default.fileExists(atPath: external.path))
        XCTAssertEqual(try Data(contentsOf: region), installed)
        XCTAssertEqual(try reader.source(nearby, folder: "entities")?.digest, neighborSource.digest)
        XCTAssertEqual(try backing.source(address)?.column.entities.first?.data["test:edited"], .long(7))
    }

    private func failures(after: Bool) async throws {
        for version in [3465, 3955] {
            for index in 0..<4 {
                let label = "DataVersion \(version), install \(index), after \(after)"
                let fixture = try SaveWorldFixture(version: version)
                defer { fixture.remove() }
                let fault = SaveFault(index: index, after: after)
                let document = fixture.document(backing: FaultBacking(backing: .world(fixture.world), fault: fault))
                try await fixture.edit(document)
                let paths = ["region/r.0.0.mca", "region/r.1.0.mca", "poi/r.0.0.mca", "entities/r.0.0.mca"]
                let before = try Dictionary(
                    uniqueKeysWithValues: paths.map {
                        (fixture.world.appendingPathComponent($0), try Data(contentsOf: fixture.world.appendingPathComponent($0)))
                    })
                do {
                    _ = try await document.save()
                    XCTFail("Expected injected failure: \(label)")
                } catch {
                    if index > 0 || after {
                        let failure = try XCTUnwrap(error as? SaveInstallationFailure, label)
                        let backing = DocumentPersistence.world(fixture.world)
                        let actual = try Dictionary(
                            uniqueKeysWithValues: [SaveWorldFixture.first, SaveWorldFixture.second, SaveWorldFixture.neighbor].map {
                                ($0, try XCTUnwrap(backing.source($0)).digest)
                            })
                        XCTAssertEqual(failure.installation.sources, actual, label)
                    } else {
                        XCTAssertTrue(error is SaveFault.Failure, label)
                    }
                }
                XCTAssertEqual(fault.writes.count, 4, label)
                let installed = Array(fault.writes.prefix(index + (after ? 1 : 0))).map(\.savedChange)
                let installedFiles = await document.savedFiles
                XCTAssertEqual(installedFiles, SavedFileChange.merging([], with: installed), label)
                for write in fault.writes {
                    let actual = try Data(contentsOf: write.file)
                    XCTAssertTrue(actual == before[write.file] || actual == write.data, label + " " + write.file.lastPathComponent)
                }
                let status = await document.status()
                let history = await document.history()
                XCTAssertTrue(status.isDirty, label)
                XCTAssertTrue(status.canUndo, label)
                XCTAssertFalse(status.saving, label)
                XCTAssertEqual(history.cursor, 3, label)
                XCTAssertEqual(history.entries.count, 3, label)
                let ids = try XCTUnwrap(DocumentPersistence.world(fixture.world).source(SaveWorldFixture.first)).column.entities.compactMap {
                    EntityIdentity($0.data)
                }
                XCTAssertEqual(Set(ids.map(\.words)), Set([[1, 2, 3, 4], [5, 6, 7, 8]]), label)
                _ = try await document.save()
                let saved = await document.status()
                XCTAssertFalse(saved.isDirty, label)
                XCTAssertTrue(saved.canUndo, label)
                let allFiles = await document.savedFiles
                XCTAssertEqual(allFiles, SavedFileChange.merging([], with: fault.writes.map(\.savedChange)), label)
                XCTAssertFalse(allFiles.contains { $0.file == fixture.profile }, label)
                let reader = AnvilReader(world: fixture.world)
                XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass, label)
                XCTAssertEqual(try reader.read(SaveWorldFixture.second)?.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass, label)
                XCTAssertEqual(try fixture.root(folder: "poi")["Sections"]?["0"]?["Valid"], .byte(0), label)
                XCTAssertEqual(try fixture.root(folder: "poi")["Sections"]?["1"]?["Valid"], .byte(1), label)
                var parent = try SaveWorldFixture.fields(fixture.parent)
                parent["CustomName"] = .string("{\"text\":\"Updated\"}")
                XCTAssertEqual(try fixture.root(folder: "entities")["Entities"], .list(type: 10, [.compound(parent)]), label)
                XCTAssertEqual(try fixture.root(SaveWorldFixture.neighbor), try fixture.relitNeighbor(), label)
                XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes, label)
                let files = FileManager.default.enumerator(at: fixture.world, includingPropertiesForKeys: nil)
                while let file = files?.nextObject() as? URL { XCTAssertFalse(file.lastPathComponent.hasPrefix(".structura-write-"), label) }
                _ = try await document.travel(to: 0, id: UUID())
                _ = try await document.save()
                XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1).name, "minecraft:stone", label)
                XCTAssertEqual(try fixture.root(folder: "entities")["Entities"], .list(type: 10, [fixture.parent]), label)
            }
        }
    }
}

private final class SaveFault: Sendable {
    struct Failure: Error {}
    private struct State {
        var writes: [FileWrite] = []
        var fired = false
    }
    private let state = Mutex(State())
    let index: Int
    let after: Bool
    var writes: [FileWrite] { state.withLock { $0.writes } }
    init(index: Int, after: Bool) {
        self.index = index
        self.after = after
    }
    func prepared(_ writes: [FileWrite]) { state.withLock { if $0.writes.isEmpty { $0.writes = writes } } }
    func install(_ write: FileWrite) throws {
        let fails = state.withLock { state in
            guard !state.fired, state.writes.indices.contains(index), state.writes[index].file == write.file else { return false }
            state.fired = true
            return true
        }
        if fails, !after { throw Failure() }
        try write.install()
        if fails { throw Failure() }
    }
    func exchange(_ stage: DirectoryStage) throws {
        let fails = state.withLock { value in
            guard index == 3, !value.fired else { return false }
            value.fired = true
            return true
        }
        if fails, !after { throw Failure() }
        try stage.exchange()
        if fails { throw Failure() }
    }
}

private struct FaultBacking: DocumentBacking {
    let backing: DocumentPersistence
    let fault: SaveFault
    var url: URL { backing.url }
    var isWorld: Bool { backing.isWorld }
    var structureVersion: Int? { backing.structureVersion }
    func source(_ address: ColumnAddress) throws -> DocumentSource? { try backing.source(address) }
    func growthInfo() throws -> DocumentGrowthInfo { try backing.growthInfo() }
    func editingHeight() throws -> WorldHeight? { try backing.editingHeight() }
    func checkSources(_ expected: [ColumnAddress: Data]) throws { try backing.checkSources(expected) }
    func prepare(view: DocumentView, sources: [ColumnAddress: Data], progress: @Sendable (LoadingStep) -> Void) throws -> any PreparedDocumentSave {
        let prepared = try XCTUnwrap(backing.prepare(view: view, sources: sources, progress: progress) as? DocumentWrite)
        fault.prepared(prepared.writes)
        return DocumentWrite(
            backing: backing, writes: prepared.writes, lease: prepared.lease, plan: prepared.plan, savedBacking: prepared.savedBacking,
            installFile: fault.install, exchangeDirectory: fault.exchange)
    }
}
