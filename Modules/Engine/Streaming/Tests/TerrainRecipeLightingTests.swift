import Assets
import CryptoKit
import Document
import Formats
import Foundation
import Meshing
import RenderStyle
import Streaming
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class TerrainRecipeLightingTests: XCTestCase {
    func testPreviousWeatherRecipeCannotSupplyTheCurrentDiskPacket() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("terrain-recipe-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let address = ColumnAddress(x: -1, z: 0)
        let source = ChunkSource(compression: 3, payload: Data([1, 2]))
        let neighbor = address.offset(1, 0)
        let inputs = TerrainInputs(address: address, source: source, neighbors: [neighbor: ChunkSource(compression: 3, payload: Data([3]))])
        let world = Data([4])
        let materials = Data([5])
        let previous = oldKey(inputs, world: world, materials: materials)
        let current = inputs.key(world: world, materials: materials)
        XCTAssertNotEqual(previous, current)
        let quad = TerrainQuad(position: RenderPackPosition(0, 0, 0), surface: 0, tint: 0xffff_ffff, shape: 0)
        let packet = TerrainPacket(
            address: address, opaque: [quad], translucent: [], minimumY: 0, maximumY: 1, sourceFingerprint: 0, approximateStates: [],
            issues: ["Some block models use approximate lighting because native state properties or axis-aligned geometry are unavailable."])
        let first = TerrainCache(directory: directory, memoryLimit: 0, diskLimit: 1 << 20)
        await first.offer(packet, key: previous)
        await first.flush()
        let old = try await first.read(previous, address: address, layerCount: 1)
        XCTAssertEqual(old?.opaque.count, 1)
        XCTAssertEqual(old?.issues, packet.issues)
        XCTAssertEqual(old?.weather.count, 0)
        let stale = try await first.read(current, address: address, layerCount: 1)
        XCTAssertNil(stale)
        let reopened = TerrainCache(directory: directory, memoryLimit: 0, diskLimit: 1 << 20)
        let persisted = try await reopened.read(previous, address: address, layerCount: 1)
        XCTAssertEqual(persisted?.opaque.count, 1)
        let absent = try await reopened.read(current, address: address, layerCount: 1)
        XCTAssertNil(absent)
        var corrected = packet
        corrected.issues = [TerrainPacket.approximateModelLightingIssue(for: "minecraft:pointed_dripstone")]
        corrected.weather = (0..<256).map { WeatherColumn(x: $0 % 16, z: $0 / 16, height: -64, temperature: 0.8) }
        await reopened.offer(corrected, key: current)
        await reopened.flush()
        let fresh = try await reopened.read(current, address: address, layerCount: 1)
        XCTAssertEqual(fresh?.opaque.count, 1)
        XCTAssertEqual(fresh?.issues, corrected.issues)
        XCTAssertEqual(fresh?.weather, corrected.weather)
        let changed = TerrainInputs(address: address, source: source, neighbors: [neighbor: ChunkSource(compression: 3, payload: Data([6]))])
        XCTAssertNotEqual(changed.key(world: world, materials: materials), current)
        let changedMiss = try await reopened.read(changed.key(world: world, materials: materials), address: address, layerCount: 1)
        XCTAssertNil(changedMiss)
        await first.flush()
        await reopened.flush()
    }

    func testNeighborSavedLightInvalidatesEntityPacketsInMemoryAndOnDisk() async throws {
        let materials = try TestResources.java1211Materials()
        for memoryLimit in [0, 1 << 20] {
            var fixture = try EntityLightFixture(owner: .init(x: 31, z: 0), ownerLight: 0x20, neighborLight: 0xb7)
            let world = try fixture.makeWorld()
            defer { try? FileManager.default.removeItem(at: world) }
            let directory = world.appendingPathComponent("mesh-cache")
            let cache = TerrainCache(directory: directory, memoryLimit: memoryLimit, diskLimit: 2 << 20)
            let store = WorldStore(world: world)
            let products = TerrainProducts(world: world, materials: materials, cache: cache, store: store)
            let firstResult = try await products.prepare(fixture.owner)
            let first = try XCTUnwrap(firstResult)
            XCTAssertFalse(first.reused)
            try verifyLights(first.packet, root: 0x20, passenger: 0xb7)
            await products.finish()
            let warm = try await products.prepare(fixture.owner)
            XCTAssertTrue(try XCTUnwrap(warm).reused)
            let warmed = await cache.statistics()
            XCTAssertGreaterThan(memoryLimit == 0 ? warmed.diskHits : warmed.memoryHits, 0)
            let disk = TerrainCache(directory: directory, memoryLimit: 0, diskLimit: 2 << 20)
            let reopened = TerrainProducts(world: world, materials: materials, cache: disk)
            let persistedResult = try await reopened.prepare(fixture.owner)
            let persisted = try XCTUnwrap(persistedResult)
            XCTAssertTrue(persisted.reused)
            try verifyLights(persisted.packet, root: 0x20, passenger: 0xb7)
            var changed = try XCTUnwrap(fixture.columns[fixture.target])
            changed.light = changed.light?.mapValues { section in
                SavedLightSection(
                    sky: section.sky.map { _ in Data(repeating: 0x55, count: 2048) },
                    block: section.block.map { _ in Data(repeating: 0xdd, count: 2048) })
            }
            fixture.columns[fixture.target] = changed
            try AnvilWriter.write([fixture.target: NBTWriter.encode(EntityLightFixture.terrain(changed))], to: world.appendingPathComponent("region"))
            await store.refresh(DocumentPersistence.world(world), affected: [fixture.target])
            let refreshedResult = try await products.prepare(fixture.owner)
            let refreshed = try XCTUnwrap(refreshedResult)
            XCTAssertFalse(refreshed.reused)
            try verifyLights(refreshed.packet, root: 0x20, passenger: 0x5d)
            await products.finish()
            let freshDisk = TerrainCache(directory: directory, memoryLimit: 0, diskLimit: 2 << 20)
            let latest = TerrainProducts(world: world, materials: materials, cache: freshDisk)
            let latestResult = try await latest.prepare(fixture.owner)
            let latestPacket = try XCTUnwrap(latestResult)
            XCTAssertTrue(latestPacket.reused)
            try verifyLights(latestPacket.packet, root: 0x20, passenger: 0x5d)
            await latest.finish()
            await reopened.finish()
        }
    }

    func testOrderedCoincidentFacesRetainTheirLightAndMultiplicityThroughTheCodec() throws {
        let address = ColumnAddress(x: -1, z: 0)
        let input: [TerrainQuad] = [0xf0f0_f0f0, 0x0303_0303, 0x8888_8888].map { light in
            TerrainQuad(position: RenderPackPosition(8, 15, 8), surface: 1 | 3 << RenderTerrainFaceShift, tint: .max, shape: 0, light: light)
        }
        let ordered = QuadMerge.merge(input)
        XCTAssertEqual(ordered.count, 3)
        XCTAssertEqual(ordered.map(\.light), [0x0303_0303, 0x8888_8888, 0xf0f0_f0f0])
        let packet = TerrainPacket(
            address: address, opaque: ordered, translucent: [], minimumY: 15, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        let encoded = try XCTUnwrap(TerrainPacketCodec.encode(packet))
        let decoded = try TerrainPacketCodec.decode(encoded, address: address, layerCount: 2)
        XCTAssertEqual(decoded.opaque.map(\.light), ordered.map(\.light))
        XCTAssertEqual(decoded.opaque.map(\.position), ordered.map(\.position))
        XCTAssertEqual(decoded.opaque.map(\.surface), ordered.map(\.surface))
        XCTAssertEqual(MemoryLayout<TerrainQuad>.stride, 20)
    }

    private func verifyLights(_ packet: TerrainPacket, root: UInt8, passenger: UInt8) throws {
        XCTAssertEqual(packet.entityRanges.count, 2)
        for (index, range) in packet.entityRanges.enumerated() {
            XCTAssertEqual(Set(packet.objects[range.quads].map { UInt8($0.material.x >> 24) }), [index == 0 ? root : passenger])
        }
    }

    private func oldKey(_ inputs: TerrainInputs, world: Data, materials: Data) -> Data {
        var hash = SHA256()
        hash.update(data: Data("Structura terrain recipe 35 model lighting diagnostics\0".utf8))
        hash.update(data: world)
        hash.update(data: materials)
        for address in [inputs.address] + inputs.address.neighbors {
            hash.update(data: Data("\(address.x),\(address.z):".utf8))
            let value = address == inputs.address ? inputs.source : inputs.neighbors[address]
            hash.update(data: Data([value == nil ? 0 : 1]))
            if let value { hash.update(data: value.digest) }
        }
        hash.update(data: Data([inputs.entities == nil ? 0 : 1]))
        if let entities = inputs.entities { hash.update(data: entities.digest) }
        return Data(hash.finalize())
    }
}
