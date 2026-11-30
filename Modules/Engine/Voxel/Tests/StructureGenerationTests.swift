import CryptoKit
import Darwin
import Formats
import Foundation
import TestSupport
import Voxel
import WorldModel
import XCTest

final class StructureGenerationTests: XCTestCase {
    func testGenerationUsesTheSameEnvelopeProtectionAsSpace() throws {
        let size = SIMD3(8, 6, 8)
        let indices = (0..<(size.x * size.y * size.z)).map { index -> UInt32 in
            let point = StructureGeneration.position(index, size: size)
            if point.y == 0, point.z == 0 { return 2 }
            guard (2...5).contains(point.x), (2...5).contains(point.z), (1...5).contains(point.y) else { return 0 }
            return point.y == 1 || point.y == 5 || point.x == 2 || point.x == 5 || point.z == 2 || point.z == 5 ? 1 : 0
        }
        let source = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, try BlockCatalog.resolve("stone"), try BlockCatalog.resolve("grass_block")],
            indices: indices, objects: [])
        var before = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &before), 0)
        let layout = try StructureGeneration.prepare(source)
        var after = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &after), 0)
        let protection = SHA256.hash(data: Data(layout.protected.map { $0 ? 1 : 0 }))
        print("GEO07 8×6×8 prepare peak bytes before=\(before.ru_maxrss) after=\(after.ru_maxrss) protection=\(protection)")
        for generator in StructureGenerator.allCases {
            let result = try layout.build(generator, seed: 17)
            let digest = SHA256.hash(data: try NBTWriter.encode(StructureFormat.root(result.patch, spongeVersion: nil)))
            print("GEO07 8×6×8 \(generator.rawValue) offset=\(result.offset) patch=\(digest)")
        }
        let volumes = try XCTUnwrap(StructureEnvelope.compute(source))
        let maskOffset = BlockPosition.zero + volumes.offset
        let space = Set(
            volumes.envelope.indices.lazy.filter { volumes.envelope[$0] }.map {
                StructureGeneration.position($0, size: volumes.size) - maskOffset
            })
        let authored = source.indices.indices.lazy.filter { source.indices[$0] != 0 }.map { StructureGeneration.position($0, size: size) }
        let protected = Set(
            layout.protected.indices.lazy.filter { layout.protected[$0] }.map {
                StructureGeneration.position($0, size: layout.size) - layout.sourceOffset
            })
        XCTAssertEqual(protected, space.union(authored))
        XCTAssertTrue(protected.contains(.init(x: 3, y: 2, z: 3)))
    }

    func testSeventyTwoPlacementsPreserveProtectedCellsClearanceConnectivityAndClosedSeams() throws {
        var cases = 0
        var largestContext = 0
        var largestPatch = 0
        let started = ContinuousClock.now
        for shape in 0..<4 {
            let source = try structure(shape)
            let layout = try StructureGeneration.prepare(source)
            largestContext = max(largestContext, layout.protected.count)
            let protectedDistances = try VoxelMorphology.squaredDistances(to: layout.protected, size: layout.size)
            for condition in 0..<6 {
                let (environment, heights) = context(layout, condition: condition)
                for seed in [0, 17, -9] {
                    let label = "shape=\(shape) condition=\(condition) seed=\(seed)"
                    for generator in StructureGenerator.allCases {
                        let result = try layout.build(generator, seed: seed, environment: environment, heightField: heights)
                        largestPatch = max(largestPatch, result.patch.indices.count)
                        let grid = materialize(result, layout: layout, environment: environment)
                        for i in layout.protected.indices where layout.protected[i] {
                            let p = StructureGeneration.position(i, size: layout.size) - layout.sourceOffset - result.offset
                            if let index = BlockVolumeIndex.index(p, size: result.patch.size) {
                                XCTAssertEqual(result.patch.indices[index], BlockClipboard.omitted, label)
                            }
                        }
                        XCTAssertGreaterThan(result.groundCells, 0, label)
                        if generator == .ground {
                            let footing = try XCTUnwrap(
                                layout.source.indices.indices.first { index in
                                    let state = layout.source.indices[index]
                                    guard state != BlockClipboard.omitted else { return false }
                                    let block = layout.source.palette[Int(state)]
                                    return !block.isAir && block.name != "minecraft:water" && block.name != "minecraft:lava"
                                })
                            let p = StructureGeneration.position(footing, size: source.size) + layout.sourceOffset
                            let start = try XCTUnwrap(BlockVolumeIndex.index(p, size: layout.size))
                            let attached = floodComponent(grid.solid, start: start, size: layout.size)
                            XCTAssertEqual(grid.generatedSolid.indices.filter { grid.generatedSolid[$0] && !attached[$0] }.count, 0, label)
                        } else {
                            XCTAssertGreaterThan(result.glassCells, 0, label)
                            let exterior = floodExterior(grid.solid, size: layout.size)
                            for i in layout.protected.indices where layout.protected[i] && !grid.solid[i] {
                                XCTAssertFalse(exterior[i], label)
                            }
                            for i in grid.glass.indices where grid.glass[i] {
                                XCTAssertGreaterThan(protectedDistances[i], Int64(layout.profile.clearance * layout.profile.clearance), label)
                            }
                            let leaks = result.patch.indices.indices.filter { index in
                                let state = result.patch.indices[index]
                                guard state != BlockClipboard.omitted, result.patch.palette[Int(state)].isAir else { return false }
                                let p = StructureGeneration.position(index, size: result.patch.size) + result.offset + layout.sourceOffset
                                return exterior[p.x + p.z * layout.size.x + p.y * layout.size.x * layout.size.z]
                            }.count
                            XCTAssertEqual(leaks, 0, label)
                            let origin = layout.sourceOffset
                            let above = origin + SIMD3(0, 1, 0)
                            let aboveIndex = try XCTUnwrap(BlockVolumeIndex.index(above, size: layout.size))
                            XCTAssertFalse(exterior[aboveIndex], label)
                        }
                    }
                    cases += 1
                }
            }
        }
        XCTAssertEqual(cases, 72)
        var usage = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &usage), 0)
        print(
            "GEO07 matrix: \(cases) placements, 144 generations, \(started.duration(to: .now)), max context \(largestContext) cells, max patch \(largestPatch) cells, process peak \(usage.ru_maxrss) bytes"
        )
    }

    func testSeedsRepeatAndChangeCoherentShapesWithTightBounds() throws {
        let layout = try StructureGeneration.prepare(structure(1))
        for generator in StructureGenerator.allCases {
            let first = try layout.build(generator, seed: 17)
            let repeatValue = try layout.build(generator, seed: 17)
            let variation = try layout.build(generator, seed: 18)
            XCTAssertEqual(first.offset, repeatValue.offset)
            XCTAssertEqual(first.patch.indices, repeatValue.patch.indices)
            XCTAssertEqual(first.patch.palette, repeatValue.patch.palette)
            XCTAssertTrue(first.offset != variation.offset || first.patch.indices != variation.patch.indices)
            let points = first.patch.indices.indices.filter { first.patch.indices[$0] != BlockClipboard.omitted }.map {
                StructureGeneration.position($0, size: first.patch.size)
            }
            for axis in 0..<3 {
                let values = points.map { $0[BlockAxis.allCases[axis]] }
                XCTAssertEqual(values.min(), 0)
                XCTAssertEqual(values.max(), first.patch.size[axis] - 1)
            }
        }
    }

    func testDomeIgnoresGroundOnlySettingsAndValidatesInputs() throws {
        let source = try structure(1)
        let profile = GenerationProfile()
        let first = try StructureGeneration.prepare(source, profile: profile.applicable(to: .dome)).build(.dome, seed: 17)
        var changed = profile
        changed.bulge = 12
        changed.soil = 8
        let next = try StructureGeneration.prepare(source, profile: changed.applicable(to: .dome)).build(.dome, seed: 17)
        XCTAssertEqual(first.offset, next.offset)
        XCTAssertEqual(first.patch.size, next.patch.size)
        XCTAssertEqual(first.patch.palette, next.patch.palette)
        XCTAssertEqual(first.patch.indices, next.patch.indices)
        changed.soil = 0
        XCTAssertEqual(try changed.applicable(to: .dome), try profile.applicable(to: .dome))
        XCTAssertThrowsError(try changed.applicable(to: .ground))
        changed.depth = 0
        XCTAssertThrowsError(try changed.applicable(to: .dome))
    }

    func testSeparateGlassLayersHaveAnAirGapAndNoGlassFloor() throws {
        var profile = GenerationProfile()
        profile.glassLayers = 2
        profile.glassGap = 2
        let source = try structure(1)
        let layout = try StructureGeneration.prepare(source, profile: profile)
        let result = try layout.build(.dome, seed: 7)
        let grid = materialize(result, layout: layout, environment: .air)
        XCTAssertEqual(componentCount(grid.glass, size: layout.size), 2)
        let sourceTop = layout.sourceOffset + SIMD3(7, 0, 7)
        for y in 0..<sourceTop.y {
            let p = BlockPosition(x: sourceTop.x, y: y, z: sourceTop.z)
            XCTAssertFalse(grid.glass[try XCTUnwrap(BlockVolumeIndex.index(p, size: layout.size))])
        }
        XCTAssertEqual(floodExterior(grid.solid, size: layout.size).filter { $0 }.count > 0, true)
    }

    func testGroundExposesRockAndContractsBothTailAxes() throws {
        for shape in [1, 2, 3] {
            let source = try structure(shape)
            let layout = try StructureGeneration.prepare(source)
            for seed in [0, 17, -9] {
                let result = try layout.build(.ground, seed: seed)
                let grid = materialize(result, layout: layout, environment: .air)
                var tail: [BlockPosition] = []
                var sections: [Int: Int] = [:]
                var exposed = 0
                var rock = 0
                var grass = 0
                for i in result.patch.indices.indices {
                    let value = result.patch.indices[i]
                    guard value != BlockClipboard.omitted else { continue }
                    let block = result.patch.palette[Int(value)]
                    guard !block.isAir else { continue }
                    let p = StructureGeneration.position(i, size: result.patch.size) + result.offset
                    sections[p.y, default: 0] += 1
                    if block.name == "minecraft:grass_block" { grass += 1 }
                    if p.y <= -layout.profile.depth * 4 / 5 { tail.append(p) }
                    guard p.y <= -layout.profile.depth / 2 else { continue }
                    let index = try XCTUnwrap(BlockVolumeIndex.index(p + layout.sourceOffset, size: layout.size))
                    if neighbors(index, size: layout.size).contains(where: { !grid.solid[$0] }) {
                        exposed += 1
                        if block.name == "minecraft:stone" || block.name == "minecraft:andesite" { rock += 1 }
                    }
                }
                XCTAssertGreaterThan(grass, 0)
                XCTAssertGreaterThan(exposed, 0)
                XCTAssertGreaterThanOrEqual(Double(rock) / Double(max(1, exposed)), 0.8)
                XCTAssertFalse(tail.isEmpty)
                let lowest = try XCTUnwrap(sections.keys.min())
                XCTAssertGreaterThanOrEqual(sections[lowest + 1] ?? 0, 3, "The tip must join a wider root after one layer")
                let width = (tail.map(\.x).max() ?? 0) - (tail.map(\.x).min() ?? 0) + 1
                let length = (tail.map(\.z).max() ?? 0) - (tail.map(\.z).min() ?? 0) + 1
                XCTAssertLessThanOrEqual(width, max(3, source.size.x / 2), "shape=\(shape) seed=\(seed)")
                XCTAssertLessThanOrEqual(length, max(3, source.size.z / 2), "shape=\(shape) seed=\(seed)")
                print("GEO07 appearance ground: shape \(shape), seed \(seed), tail \(width)x\(length), exposed rock \(rock)/\(exposed), grass \(grass)")
            }
        }
    }

    func testFittedVaultRoundsTheRoofWithoutFlatteningItsCenter() throws {
        let layout = try StructureGeneration.prepare(structure(1))
        for seed in [0, 17, -9] {
            let result = try layout.build(.dome, seed: seed)
            let grid = materialize(result, layout: layout, environment: .air)
            func roof(_ x: Int, _ z: Int) throws -> Int {
                let column = x + layout.sourceOffset.x + (z + layout.sourceOffset.z) * layout.size.x
                return try XCTUnwrap((0..<layout.size.y).last { grid.glass[column + $0 * layout.size.x * layout.size.z] })
            }
            let center = try roof(8, 8)
            let edge = try roof(0, 8)
            XCTAssertGreaterThanOrEqual(center - edge, 2)
            print("GEO07 appearance dome: seed \(seed), central roof \(center), edge roof \(edge), rise \(center - edge)")
        }
    }

    func testUnknownContextCancellationInvalidProfilesAndOversizedDomainsFailExplicitly() throws {
        let layout = try StructureGeneration.prepare(structure(0))
        let unknown = BlockClipboard(
            dataVersion: 3955, size: layout.size, palette: [.air], indices: Array(repeating: BlockClipboard.omitted, count: layout.protected.count), objects: []
        )
        for generator in StructureGenerator.allCases {
            XCTAssertThrowsError(try layout.build(generator, seed: 0, environment: .sampled(unknown))) {
                XCTAssertTrue($0.localizedDescription.contains("unknown"))
            }
            XCTAssertThrowsError(try layout.build(generator, seed: 0, check: { throw CancellationError() })) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertThrowsError(try layout.build(generator, seed: 0, heightField: [.nan]))
        }
        var invalid = GenerationProfile()
        invalid.depth = Int.max
        XCTAssertThrowsError(try StructureGeneration.prepare(structure(0), profile: invalid))
        let huge = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 1, 70_000), palette: [try BlockCatalog.resolve("stone")], indices: Array(repeating: 0, count: 70_000), objects: []
        )
        XCTAssertThrowsError(try StructureGeneration.prepare(huge))
        XCTAssertThrowsError(try StructureGeneration.prepare(structure(0), check: { throw CancellationError() })) { XCTAssertTrue($0 is CancellationError) }
    }

    func testAuthoredWaterBlockEntitiesEntitiesAndTypedForeignFieldsSurviveOverlayAndRoundTrip() throws {
        let source = try structure(1)
        let original = source.indices
        let layout = try StructureGeneration.prepare(source)
        let environment = context(layout, condition: 4).0
        for generator in StructureGenerator.allCases {
            let result = try layout.build(generator, seed: 91, environment: environment)
            let merged = try result.overlay(on: source)
            let restored = try StructureFormat.read(StructureFormat.root(merged.value, spongeVersion: nil))
            let shift = BlockPosition.zero - merged.offset
            XCTAssertEqual(restored.state(BlockPosition(x: 2, y: 1, z: 2) + shift)?.name, "minecraft:water")
            XCTAssertEqual(restored.objects.first?.data["Foreign"], source.objects.first?.data["Foreign"])
            XCTAssertEqual(restored.entities?.first?["Foreign"], source.entities?.first?["Foreign"])
            XCTAssertEqual(try EntityTree.position(restored.entities!.first!), try EntityTree.position(source.entities!.first!) + shift.vector)
        }
        XCTAssertEqual(source.indices, original)
    }

    func testFittedDomeKeepsTheLRecessAndBeatsTheHistoricalSuperellipsoidVolume() throws {
        for shape in [1, 2, 3] {
            let source = try structure(shape)
            let layout = try StructureGeneration.prepare(source)
            let result = try layout.build(.dome, seed: 0)
            let legacy = historicalVolume(source, clearance: Double(layout.profile.clearance) + 1)
            XCTAssertLessThan(Double(result.interiorCells), Double(legacy) * 1.1)
            print("GEO07 compactness shape \(shape): envelope \(layout.protected.filter { $0 }.count), fitted \(result.interiorCells), historical \(legacy)")
            if shape == 3 {
                let p = BlockPosition(x: 26, y: 10, z: 26) - result.offset
                if let index = BlockVolumeIndex.index(p, size: result.patch.size) { XCTAssertEqual(result.patch.indices[index], BlockClipboard.omitted) }
            }
        }
    }

    func testExistingBoatAndInnRemainIntactWithBothGenerators() throws {
        for relative in [
            "fixtures/schematics-structpro/Water/[AManofKent]Fishingboat.nbt",
            "fixtures/schematics-structpro/Village/MedivalTown/Stone/[Jdog18]BlueWolfInn.nbt",
        ] {
            let source = try StructureFormat.read(TestResources.repositoryURL(relative))
            let layout = try StructureGeneration.prepare(source)
            for generator in StructureGenerator.allCases {
                let result = try layout.build(generator, seed: 17)
                let merged = try result.overlay(on: source)
                let shift = BlockPosition.zero - merged.offset
                for i in source.indices.indices {
                    let state = source.indices[i]
                    guard state != BlockClipboard.omitted, !source.palette[Int(state)].isAir else { continue }
                    let p = StructureGeneration.position(i, size: source.size) + shift
                    XCTAssertEqual(merged.value.state(p), source.palette[Int(state)])
                }
                XCTAssertEqual(merged.value.objects.count, source.objects.count)
                XCTAssertEqual(merged.value.entities?.count, source.entities?.count)
            }
        }
    }

    private func structure(_ shape: Int) throws -> BlockClipboard {
        let sizes = [SIMD3(1, 1, 1), SIMD3(16, 12, 16), SIMD3(64, 16, 8), SIMD3(32, 20, 32)]
        let size = sizes[shape]
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        func footprint(_ x: Int, _ z: Int) -> Bool {
            x >= 0 && z >= 0 && x < size.x && z < size.z && (shape != 3 || x < 10 || z < 10)
        }
        for y in 0..<size.y {
            for z in 0..<size.z {
                for x in 0..<size.x where footprint(x, z) {
                    if y == 0 || y == size.y - 1 || !footprint(x - 1, z) || !footprint(x + 1, z) || !footprint(x, z - 1) || !footprint(x, z + 1) {
                        indices[x + z * size.x + y * size.x * size.z] = 1
                    }
                }
            }
        }
        let palette = [BlockState.air, try BlockCatalog.resolve("stone"), try BlockCatalog.resolve("water"), try BlockCatalog.resolve("chest")]
        let foreign = NBT.compound(["exact": .long(9_007_199_254_740_993), "empty": .list(type: 4, [])])
        var objects: [BlockEntity] = []
        var entities: [NBT] = []
        if shape != 0 {
            indices[2 + 2 * size.x + size.x * size.z] = 2
            indices[3 + 2 * size.x + size.x * size.z] = 3
            objects = [.init(position: .init(x: 3, y: 1, z: 2), data: .compound(["id": .string("minecraft:chest"), "Foreign": foreign]))]
            entities = [.compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(4.5), .double(1), .double(3.5)]), "Foreign": foreign])]
        }
        return BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: indices, objects: objects, entities: entities)
    }

    private func context(_ layout: StructureGeneration, condition: Int) -> (GenerationEnvironment, [Float]) {
        let size = layout.size
        let plane = size.x * size.z
        var indices = [UInt32](repeating: 0, count: layout.protected.count)
        var heights = [Float](repeating: -1, count: plane)
        for i in indices.indices {
            let p = StructureGeneration.position(i, size: size) + layout.bounds.lower
            let surface = condition == 1 ? min(3, max(-6, p.x / 4 - 3)) : condition == 2 ? (p.x < layout.source.size.x / 2 ? -7 : -1) : -1
            heights[i % plane] = Float(surface)
            if condition != 3, p.y <= surface || condition == 5 && p.y >= layout.source.size.y + 2 {
                indices[i] = 1
            } else if condition == 4 && p.y < layout.source.size.y / 2 {
                indices[i] = 2
            }
        }
        let basePalette = [BlockState.air, BlockState(name: "minecraft:stone", properties: [:]), BlockState(name: "minecraft:water", properties: [:])]
        let value = BlockClipboard(dataVersion: 3955, size: size, palette: basePalette, indices: indices, objects: [])
        return (.sampled(value), heights)
    }

    private func materialize(_ result: GeneratedStructure, layout: StructureGeneration, environment: GenerationEnvironment) -> (
        solid: [Bool], generatedSolid: [Bool], glass: [Bool]
    ) {
        func barrier(_ state: BlockState) -> Bool {
            !state.isAir && state.name != "minecraft:water" && state.name != "minecraft:lava"
        }
        var solid = [Bool](repeating: false, count: layout.protected.count)
        if case .sampled(let value) = environment {
            solid = value.indices.map { $0 != BlockClipboard.omitted && barrier(value.palette[Int($0)]) }
        }
        for i in layout.source.indices.indices {
            let state = layout.source.indices[i]
            guard state != BlockClipboard.omitted else { continue }
            let p = StructureGeneration.position(i, size: layout.source.size) + layout.sourceOffset
            solid[p.x + p.z * layout.size.x + p.y * layout.size.x * layout.size.z] = barrier(layout.source.palette[Int(state)])
        }
        var generated = [Bool](repeating: false, count: solid.count)
        var glass = generated
        for i in result.patch.indices.indices {
            let state = result.patch.indices[i]
            guard state != BlockClipboard.omitted else { continue }
            let p = StructureGeneration.position(i, size: result.patch.size) + result.offset + layout.sourceOffset
            let index = p.x + p.z * layout.size.x + p.y * layout.size.x * layout.size.z
            solid[index] = barrier(result.patch.palette[Int(state)])
            generated[index] = solid[index]
            glass[index] = result.patch.palette[Int(state)].name == "minecraft:glass"
        }
        return (solid, generated, glass)
    }

    private func floodComponent(_ mask: [Bool], start: Int, size: SIMD3<Int>) -> [Bool] {
        var visited = [Bool](repeating: false, count: mask.count)
        guard mask[start] else { return visited }
        var queue = [start]
        visited[start] = true
        var cursor = 0
        while cursor < queue.count {
            let i = queue[cursor]
            cursor += 1
            for neighbor in neighbors(i, size: size) where mask[neighbor] && !visited[neighbor] {
                visited[neighbor] = true
                queue.append(neighbor)
            }
        }
        return visited
    }

    private func componentCount(_ mask: [Bool], size: SIMD3<Int>) -> Int {
        var visited = [Bool](repeating: false, count: mask.count)
        var count = 0
        for start in mask.indices where mask[start] && !visited[start] {
            count += 1
            var queue = [start]
            visited[start] = true
            var cursor = 0
            while cursor < queue.count {
                let index = queue[cursor]
                cursor += 1
                for neighbor in neighbors(index, size: size) where mask[neighbor] && !visited[neighbor] {
                    visited[neighbor] = true
                    queue.append(neighbor)
                }
            }
        }
        return count
    }

    private func floodExterior(_ solid: [Bool], size: SIMD3<Int>) -> [Bool] {
        var exterior = [Bool](repeating: false, count: solid.count)
        var queue: [Int] = []
        for i in solid.indices where !solid[i] {
            let p = StructureGeneration.position(i, size: size)
            if p.x == 0 || p.z == 0 || p.y == 0 || p.x == size.x - 1 || p.z == size.z - 1 || p.y == size.y - 1 {
                exterior[i] = true
                queue.append(i)
            }
        }
        var cursor = 0
        while cursor < queue.count {
            let i = queue[cursor]
            cursor += 1
            for neighbor in neighbors(i, size: size) where !solid[neighbor] && !exterior[neighbor] {
                exterior[neighbor] = true
                queue.append(neighbor)
            }
        }
        return exterior
    }

    private func neighbors(_ i: Int, size: SIMD3<Int>) -> [Int] {
        let p = StructureGeneration.position(i, size: size)
        let plane = size.x * size.z
        return [
            p.x > 0 ? i - 1 : nil, p.x + 1 < size.x ? i + 1 : nil, p.z > 0 ? i - size.x : nil, p.z + 1 < size.z ? i + size.x : nil,
            p.y > 0 ? i - plane : nil, p.y + 1 < size.y ? i + plane : nil,
        ].compactMap { $0 }
    }

    private func historicalVolume(_ source: BlockClipboard, clearance: Double) -> Int {
        let center = SIMD3(Double(source.size.x - 1), Double(source.size.y - 1), Double(source.size.z - 1)) / 2
        let radii = SIMD3(max(0.5, center.x), max(0.5, center.y), max(0.5, center.z)) * pow(3, 0.25) + SIMD3(repeating: clearance)
        var cells = 0
        for y in 0...Int(ceil(center.y + radii.y)) {
            for z in Int(floor(center.z - radii.z))...Int(ceil(center.z + radii.z)) {
                for x in Int(floor(center.x - radii.x))...Int(ceil(center.x + radii.x)) {
                    let offset = (SIMD3(Double(x), Double(y), Double(z)) - center) / radii
                    if pow(abs(offset.x), 4) + pow(abs(offset.y), 4) + pow(abs(offset.z), 4) <= 1 { cells += 1 }
                }
            }
        }
        return cells
    }
}
