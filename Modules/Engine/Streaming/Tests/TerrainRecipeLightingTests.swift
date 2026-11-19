import CryptoKit
import Foundation
import Meshing
import RenderStyle
import Streaming
import WorldFiles
import WorldModel
import XCTest

final class TerrainRecipeLightingTests: XCTestCase {
    func testPreviousFluidAndLightingRecipeCannotSupplyTheCurrentDiskPacket() async throws {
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
        let packet = TerrainPacket(address: address, opaque: [quad], translucent: [], minimumY: 0, maximumY: 1, sourceFingerprint: 0, approximateStates: [])
        let first = TerrainCache(directory: directory, memoryLimit: 0, diskLimit: 1 << 20)
        await first.offer(packet, key: previous)
        await first.flush()
        let old = try await first.read(previous, address: address, layerCount: 1)
        XCTAssertEqual(old?.opaque.count, 1)
        let stale = try await first.read(current, address: address, layerCount: 1)
        XCTAssertNil(stale)
        let reopened = TerrainCache(directory: directory, memoryLimit: 0, diskLimit: 1 << 20)
        let persisted = try await reopened.read(previous, address: address, layerCount: 1)
        XCTAssertEqual(persisted?.opaque.count, 1)
        let absent = try await reopened.read(current, address: address, layerCount: 1)
        XCTAssertNil(absent)
        await reopened.offer(packet, key: current)
        await reopened.flush()
        let fresh = try await reopened.read(current, address: address, layerCount: 1)
        XCTAssertEqual(fresh?.opaque.count, 1)
        let changed = TerrainInputs(address: address, source: source, neighbors: [neighbor: ChunkSource(compression: 3, payload: Data([6]))])
        XCTAssertNotEqual(changed.key(world: world, materials: materials), current)
        let changedMiss = try await reopened.read(changed.key(world: world, materials: materials), address: address, layerCount: 1)
        XCTAssertNil(changedMiss)
        await first.flush()
        await reopened.flush()
    }

    private func oldKey(_ inputs: TerrainInputs, world: Data, materials: Data) -> Data {
        var hash = SHA256()
        hash.update(data: Data("Structura terrain recipe 31 independently sorted blend faces\0".utf8))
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
