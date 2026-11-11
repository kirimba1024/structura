import Assets
import Formats
import Foundation
import WorldModel

package struct StructureAnalysisReport: Encodable, Sendable {
    package struct Door: Encodable, Equatable, Sendable {
        package let pos: [Int]
        package let block: String
        package let facing: String
        package init(pos: [Int], block: String, facing: String) {
            self.pos = pos
            self.block = block
            self.facing = facing
        }
    }

    package struct TerrainSummary: Encodable, Equatable, Sendable {
        package let minY: Int
        package let maxY: Int
        package let span: Int
        package let blockCount: Int
        package let densityProfile: String
        package enum CodingKeys: String, CodingKey {
            case minY = "min_y"
            case maxY = "max_y"
            case span
            case blockCount = "block_count"
            case densityProfile = "density_profile"
        }
        package init(minY: Int, maxY: Int, span: Int, blockCount: Int, densityProfile: String) {
            self.minY = minY
            self.maxY = maxY
            self.span = span
            self.blockCount = blockCount
            self.densityProfile = densityProfile
        }
    }

    package struct EnvironmentFit: Encodable, Equatable, Sendable {
        package let waterMaterialFraction: Double
        package let netherMaterialFraction: Double
        package let glassFraction: Double
        package let stoneFamilyFraction: Double
        package let hasOwnGround: Bool
        package let caveFriendlyGuess: Bool
        package enum CodingKeys: String, CodingKey {
            case waterMaterialFraction = "water_material_fraction"
            case netherMaterialFraction = "nether_material_fraction"
            case glassFraction = "glass_fraction"
            case stoneFamilyFraction = "stone_family_fraction"
            case hasOwnGround = "has_own_ground"
            case caveFriendlyGuess = "cave_friendly_guess"
        }
        package init(
            waterMaterialFraction: Double, netherMaterialFraction: Double, glassFraction: Double, stoneFamilyFraction: Double, hasOwnGround: Bool,
            caveFriendlyGuess: Bool
        ) {
            self.waterMaterialFraction = waterMaterialFraction
            self.netherMaterialFraction = netherMaterialFraction
            self.glassFraction = glassFraction
            self.stoneFamilyFraction = stoneFamilyFraction
            self.hasOwnGround = hasOwnGround
            self.caveFriendlyGuess = caveFriendlyGuess
        }
    }

    package struct Shares: Encodable, Equatable, Sendable {
        package let entries: [(name: String, percent: Double)]
        package static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.entries.map(\.name) == rhs.entries.map(\.name) && lhs.entries.map(\.percent) == rhs.entries.map(\.percent)
        }
        package func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: Key.self)
            for entry in entries { try container.encode(entry.percent, forKey: Key(entry.name)) }
        }
        private struct Key: CodingKey {
            let stringValue: String
            init(_ value: String) { stringValue = value }
            init?(stringValue: String) { self.stringValue = stringValue }
            var intValue: Int? { nil }
            init?(intValue: Int) { nil }
        }
        package init(entries: [(name: String, percent: Double)]) {
            self.entries = entries
        }
    }

    package let summary: String
    package let path: String
    package let size: [Int]
    package let blockCount: Int
    package let paletteSize: Int
    package let density: Double
    package let components: Int
    package let mainComponentSize: Int
    package let debrisFraction: Double
    package let floatingFraction: Double
    package let paletteEntropyBits: Double
    package let compressionRatio: Double
    package let mirrorSymmetryX: Double
    package let mirrorSymmetryZ: Double
    package let naturalTerrainFraction: Double
    package let bedrockFraction: Double
    package let roomCount: Int
    package let roomSizes: [Int]
    package let footprintElongation: Double
    package let footprintAxisDeg: Double
    package let floorCount: Int
    package let verticalProfile: String
    package let terrainProfile: TerrainSummary?
    package let environmentFit: EnvironmentFit
    package let materialFamilies: Shares
    package let doorCount: Int
    package let doors: [Door]
    package let lightSourceCount: Int
    package let lightCoverage: Double
    package let warnings: [String]
    package let connectivity = "\(VoxelSupport.definition); six face neighbors for enclosed air; selection edges and omitted neighbors open air"
    package let lightCoverageMetric =
        "Known active vanilla sources within Euclidean radius \(StructureAnalysis.lightRadius) blocks; ignores occlusion and Minecraft light propagation"

    package enum CodingKeys: String, CodingKey {
        case summary, path, size
        case blockCount = "block_count"
        case paletteSize = "palette_size"
        case density, components
        case mainComponentSize = "main_component_size"
        case debrisFraction = "debris_fraction"
        case floatingFraction = "floating_fraction"
        case paletteEntropyBits = "palette_entropy_bits"
        case compressionRatio = "compression_ratio"
        case mirrorSymmetryX = "mirror_symmetry_x"
        case mirrorSymmetryZ = "mirror_symmetry_z"
        case naturalTerrainFraction = "natural_terrain_fraction"
        case bedrockFraction = "bedrock_fraction"
        case roomCount = "room_count"
        case roomSizes = "room_sizes"
        case footprintElongation = "footprint_elongation"
        case footprintAxisDeg = "footprint_axis_deg"
        case floorCount = "floor_count"
        case verticalProfile = "vertical_profile"
        case terrainProfile = "terrain_profile"
        case environmentFit = "environment_fit"
        case materialFamilies = "material_families"
        case doorCount = "door_count"
        case doors
        case lightSourceCount = "light_source_count"
        case lightCoverage = "light_coverage"
        case warnings
        case connectivity
        case lightCoverageMetric = "light_coverage_metric"
    }
    package init(
        summary: String, path: String, size: [Int], blockCount: Int, paletteSize: Int, density: Double, components: Int, mainComponentSize: Int,
        debrisFraction: Double, floatingFraction: Double, paletteEntropyBits: Double, compressionRatio: Double, mirrorSymmetryX: Double,
        mirrorSymmetryZ: Double, naturalTerrainFraction: Double, bedrockFraction: Double, roomCount: Int, roomSizes: [Int], footprintElongation: Double,
        footprintAxisDeg: Double, floorCount: Int, verticalProfile: String, terrainProfile: TerrainSummary?, environmentFit: EnvironmentFit,
        materialFamilies: Shares, doorCount: Int, doors: [Door], lightSourceCount: Int, lightCoverage: Double, warnings: [String]
    ) {
        self.summary = summary
        self.path = path
        self.size = size
        self.blockCount = blockCount
        self.paletteSize = paletteSize
        self.density = density
        self.components = components
        self.mainComponentSize = mainComponentSize
        self.debrisFraction = debrisFraction
        self.floatingFraction = floatingFraction
        self.paletteEntropyBits = paletteEntropyBits
        self.compressionRatio = compressionRatio
        self.mirrorSymmetryX = mirrorSymmetryX
        self.mirrorSymmetryZ = mirrorSymmetryZ
        self.naturalTerrainFraction = naturalTerrainFraction
        self.bedrockFraction = bedrockFraction
        self.roomCount = roomCount
        self.roomSizes = roomSizes
        self.footprintElongation = footprintElongation
        self.footprintAxisDeg = footprintAxisDeg
        self.floorCount = floorCount
        self.verticalProfile = verticalProfile
        self.terrainProfile = terrainProfile
        self.environmentFit = environmentFit
        self.materialFamilies = materialFamilies
        self.doorCount = doorCount
        self.doors = doors
        self.lightSourceCount = lightSourceCount
        self.lightCoverage = lightCoverage
        self.warnings = warnings
    }
}

package struct StructureSummary: Sendable {
    package let summary: String
    package let findings: [StructureFinding]
    package var warnings: [String] { findings.map(\.description) }
    package let occupiedCells: Int
    package let materials: [String: Int]
    package let floorCount: Int
    package let doorCount: Int
    package let lightCoverage: Double
    package let orientation: Double
    package let families: StructureAnalysisReport.Shares
}

package enum StructureFinding: Sendable {
    case disconnected(parts: Int, fraction: Double)
    case floating(Double)
    case sparse(Double)
    case terrain(Double)
    case bedrock(Double)

    package var title: String {
        switch self {
        case .disconnected: "Disconnected parts"
        case .floating: "Geometric support"
        case .sparse: "Bounds occupancy"
        case .terrain: "Ground material"
        case .bedrock: "Bedrock"
        }
    }

    package var amount: String {
        switch self {
        case .disconnected(let parts, _): "\(parts)"
        case .floating(let fraction): Self.percent(fraction) + " unconnected"
        case .sparse(let density): Self.percent(density) + " occupied"
        case .terrain(let fraction), .bedrock(let fraction): Self.percent(fraction)
        }
    }

    package var detail: String {
        switch self {
        case .disconnected(_, let fraction):
            "\(Self.percent(fraction)) of blocks lie outside the largest connected part. Face, edge and corner contacts connect blocks; separate parts may be intentional."
        case .floating:
            "Rule: \(VoxelSupport.definition). This geometric test does not simulate Minecraft physics."
        case .sparse:
            "Air and omitted cells may be intentional. Review the bounds before trimming."
        case .terrain:
            "These materials can be part of the build. Review them before removing terrain."
        case .bedrock:
            "This material may be intentional. Review it before choosing a replacement."
        }
    }

    package var description: String { title + ": " + amount + ". " + detail }

    private static func percent(_ value: Double) -> String { String(format: "%.1f%%", value * 100) }
}

package enum StructureAnalysis {
    package static let lightRadius = 7

    private struct Facts {
        let overview: StructureSummary
        let blocksByHeight: [Int: Int]
        let density: Double
        let components: [Int]
        let mainComponentSize: Int
        let debrisFraction: Double
        let floatingFraction: Double
        let naturalTerrainFraction: Double
        let bedrockFraction: Double
        let footprint: (elongation: Double, angle: Double)
        let floors: Int
        let shares: [(name: String, percent: Double)]
        let doors: [StructureAnalysisReport.Door]
        let lights: (count: Int, coverage: Double)
    }

    package static func report(
        _ clipboard: BlockClipboard, path: String, guide: ResourceGuide? = nil, catalog: Result<BlockCatalog, Error> = BlockCatalog.shared,
        check: @Sendable () throws -> Void = {}
    ) throws
        -> StructureAnalysisReport
    {
        try check()
        try clipboard.validate()
        let catalog = try catalog.get()
        let grid = try VoxelGrid(clipboard, check: check)
        let air = try grid.air(check: check)
        let rooms = try VoxelComponents.label(air, size: clipboard.size, connectivity: 6, known: grid.known, check: check).enclosedSizes
        return try report(
            clipboard, path: path, grid: grid, air: air, rooms: rooms, traits: clipboard.palette.map { BlockTraits($0, guide: guide) }, guide: guide,
            catalog: catalog,
            check: check)
    }

    package static func report(
        _ clipboard: BlockClipboard, path: String, grid: VoxelGrid, air: [Bool], rooms: [Int], traits: [BlockTraits], guide: ResourceGuide?,
        catalog: BlockCatalog,
        check: @Sendable () throws -> Void
    ) throws -> StructureAnalysisReport {
        let facts = try facts(clipboard, grid: grid, air: air, rooms: rooms, traits: traits, guide: guide, catalog: catalog, check: check)
        let overview = facts.overview
        let size = clipboard.size
        let blockCount = overview.occupiedCells
        let blockTotal = Double(max(blockCount, 1))
        let materialCounts = overview.materials
        let solid = grid.solid
        func share(_ accept: (String) -> Bool) -> Double { Double(materialCounts.filter { accept($0.key) }.values.reduce(0, +)) / blockTotal }
        let entropy = materialCounts.keys.sorted().reduce(0.0) { sum, name in
            let probability = Double(materialCounts[name]!) / blockTotal
            return sum - probability * log2(probability)
        }
        let stone = share { $0.contains("stone") || $0.contains("cobble") || $0.contains("brick") }
        let glass = share { $0.contains("glass") }
        let environment = StructureAnalysisReport.EnvironmentFit(
            waterMaterialFraction: rounded(share { MaterialCategories.water.contains($0) }, 4),
            netherMaterialFraction: rounded(share { MaterialCategories.nether.contains($0) }, 4),
            glassFraction: rounded(glass, 4), stoneFamilyFraction: rounded(stone, 4), hasOwnGround: facts.naturalTerrainFraction > 0.15,
            caveFriendlyGuess: stone > 0.5 && glass < 0.05)
        return StructureAnalysisReport(
            summary: overview.summary, path: path, size: [size.x, size.y, size.z], blockCount: blockCount, paletteSize: clipboard.palette.count,
            density: rounded(facts.density, 4), components: facts.components.count, mainComponentSize: facts.mainComponentSize,
            debrisFraction: rounded(facts.debrisFraction, 4), floatingFraction: rounded(facts.floatingFraction, 4),
            paletteEntropyBits: rounded(entropy, 3), compressionRatio: rounded(try StructureCompression.ratio(clipboard, solid: solid, check: check), 4),
            mirrorSymmetryX: rounded(try mirror(clipboard, solid: solid, axis: 0, count: blockCount, check: check), 3),
            mirrorSymmetryZ: rounded(try mirror(clipboard, solid: solid, axis: 2, count: blockCount, check: check), 3),
            naturalTerrainFraction: rounded(facts.naturalTerrainFraction, 4), bedrockFraction: rounded(facts.bedrockFraction, 4), roomCount: rooms.count,
            roomSizes: Array(rooms.sorted(by: >).prefix(8)),
            footprintElongation: rounded(facts.footprint.elongation, 2), footprintAxisDeg: facts.footprint.angle, floorCount: facts.floors,
            verticalProfile: facts.blocksByHeight.isEmpty
                ? "" : sparkline(facts.blocksByHeight, from: facts.blocksByHeight.keys.min()!, to: facts.blocksByHeight.keys.max()!),
            terrainProfile: try terrainProfile(clipboard, ground: traits.map(\.ground), solid: solid, check: check), environmentFit: environment,
            materialFamilies: .init(entries: facts.shares),
            doorCount: facts.doors.count, doors: facts.doors, lightSourceCount: facts.lights.count, lightCoverage: facts.lights.coverage,
            warnings: overview.warnings)
    }

    fileprivate static func summary(
        _ clipboard: BlockClipboard, grid: VoxelGrid, air: [Bool], rooms: [Int], traits: [BlockTraits], guide: ResourceGuide?, catalog: BlockCatalog,
        check: @Sendable () throws -> Void
    ) throws -> StructureSummary {
        try facts(clipboard, grid: grid, air: air, rooms: rooms, traits: traits, guide: guide, catalog: catalog, check: check).overview
    }

    private static func facts(
        _ clipboard: BlockClipboard, grid: VoxelGrid, air: [Bool], rooms: [Int], traits: [BlockTraits], guide: ResourceGuide?, catalog: BlockCatalog,
        check: @Sendable () throws -> Void
    ) throws -> Facts {
        let size = clipboard.size
        let cellCount = clipboard.indices.count
        let names = clipboard.palette.map(\.name)
        let solid = grid.solid
        var stateCounts = [Int](repeating: 0, count: clipboard.palette.count)
        var blockCount = 0
        var airCount = 0
        var blocksByHeight: [Int: Int] = [:]
        for index in 0..<cellCount {
            if index & 4095 == 0 { try check() }
            guard clipboard.indices[index] != BlockClipboard.omitted else { continue }
            let state = Int(clipboard.indices[index])
            if clipboard.palette[state].isAir {
                airCount += 1
                continue
            }
            blockCount += 1
            stateCounts[state] += 1
            blocksByHeight[index / (size.x * size.z), default: 0] += 1
        }
        var materialCounts: [String: Int] = [:]
        for (state, stateCount) in stateCounts.enumerated() where stateCount > 0 { materialCounts[names[state], default: 0] += stateCount }
        let blockTotal = Double(max(blockCount, 1))
        let volume = Double(size.x * size.y * size.z)

        let solidLabels = try VoxelComponents.label(solid, size: size, connectivity: VoxelSupport.connectivity, check: check)
        let components = solidLabels.sizes.sorted(by: >)
        let mainComponentSize = components.first ?? 0
        let debrisFraction = components.isEmpty ? 0 : 1 - Double(mainComponentSize) / Double(components.reduce(0, +))
        let floatingFraction = try VoxelSupport.measure(solid, size: size, components: solidLabels, check: check).floatingShare
        let naturalTerrainFraction = Double(stateCounts.indices.reduce(0) { $0 + (traits[$1].ground ? stateCounts[$1] : 0) }) / blockTotal
        let bedrockFraction = Double(materialCounts["minecraft:bedrock"] ?? 0) / blockTotal
        let footprint = try footprintElongation(solid, size: size, count: blockCount, check: check)
        var families: [String: Int] = [:]
        var firstStateByFamily: [String: Int] = [:]
        for (state, stateCount) in stateCounts.enumerated() where stateCount > 0 {
            let family = MaterialCategories.family(names[state], guide: guide)
            families[family, default: 0] += stateCount
            if firstStateByFamily[family] == nil { firstStateByFamily[family] = state }
        }
        let shares = families.sorted { $0.value != $1.value ? $0.value > $1.value : firstStateByFamily[$0.key]! < firstStateByFamily[$1.key]! }
            .map { (name: $0.key, percent: rounded(100 * Double($0.value) / blockTotal, 1)) }
        let doors = try doorList(clipboard, solid: solid, check: check)
        let lightStates = try clipboard.palette.enumerated().map { index, state in
            stateCounts[index] > 0 ? try BlockTraits.emitsLight(state, catalog: catalog) : false
        }
        let lights = try lightCoverage(clipboard, states: lightStates, solid: solid, air: air, airCount: airCount, check: check)
        let density = Double(blockCount) / volume
        var findings: [StructureFinding] = []
        if debrisFraction > 0.005 { findings.append(.disconnected(parts: components.count - 1, fraction: debrisFraction)) }
        if floatingFraction > 0.02 { findings.append(.floating(floatingFraction)) }
        if density < 0.02 { findings.append(.sparse(density)) }
        if naturalTerrainFraction > 0.15 { findings.append(.terrain(naturalTerrainFraction)) }
        if bedrockFraction > 0.001 { findings.append(.bedrock(bedrockFraction)) }
        let floors = floorCount(blocksByHeight)
        var summaryParts = [
            "\(size.x)x\(size.y)x\(size.z)", "\(floors) floor(s)", "\(rooms.count) enclosed air space(s)",
            shares.prefix(2).map { "\($0.name) \($0.percent)%" }.joined(separator: ", "),
            footprint.angle < 5 || footprint.angle > 85 ? "grid-aligned" : "rotated \(footprint.angle) deg",
            "\(doors.count) door(s)", "light proximity \(String(format: "%.0f",lights.coverage*100))%",
        ]
        if !findings.isEmpty { summaryParts.append("\(findings.count) warning(s)") }
        return Facts(
            overview: StructureSummary(
                summary: summaryParts.joined(separator: " | "), findings: findings, occupiedCells: blockCount, materials: materialCounts,
                floorCount: floors, doorCount: doors.count, lightCoverage: lights.coverage, orientation: footprint.angle, families: .init(entries: shares)),
            blocksByHeight: blocksByHeight, density: density, components: components, mainComponentSize: mainComponentSize, debrisFraction: debrisFraction,
            floatingFraction: floatingFraction, naturalTerrainFraction: naturalTerrainFraction, bedrockFraction: bedrockFraction,
            footprint: footprint, floors: floors, shares: shares, doors: doors, lights: lights)
    }

    package static func rounded(_ value: Double, _ digits: Int) -> Double { Double(String(format: "%.\(digits)f", value)) ?? value }

    package static func sparkline(_ counts: [Int: Int], from low: Int, to high: Int, width: Int = 40) -> String {
        guard !counts.isEmpty else { return "" }
        let span = high - low + 1
        let levels = Array(" ▁▂▃▄▅▆▇█")
        var buckets = [Int](repeating: 0, count: min(width, span))
        for (y, blockCount) in counts { buckets[min(buckets.count - 1, (y - low) * buckets.count / span)] += blockCount }
        let peakCount = Double(buckets.max() ?? 0) == 0 ? 1 : Double(buckets.max()!)
        return String(buckets.map { levels[Int((Double($0) / peakCount * Double(levels.count - 1)).rounded(.toNearestOrEven))] })
    }

    package static func floorCount(_ blocksByHeight: [Int: Int]) -> Int {
        guard let low = blocksByHeight.keys.min(), let high = blocksByHeight.keys.max() else { return 0 }
        if low == high { return 1 }
        var counts: [Int] = []
        var previousHeight = low - 1
        for y in blocksByHeight.keys.sorted() {
            counts += [Int](repeating: 0, count: min(y - previousHeight - 1, 2))
            counts.append(blocksByHeight[y]!)
            previousHeight = y
        }
        let threshold = Double(counts.max()!) * 0.15
        return max(1, peaks(counts).filter { Double(prominence(counts, peak: $0)) >= threshold }.count)
    }

    package static func peaks(_ counts: [Int]) -> [Int] {
        var result: [Int] = []
        var index = 1
        let last = counts.count - 1
        while index < last {
            if counts[index - 1] < counts[index] {
                var plateauEnd = index + 1
                while plateauEnd < last && counts[plateauEnd] == counts[index] { plateauEnd += 1 }
                if counts[plateauEnd] < counts[index] {
                    result.append((index + plateauEnd - 1) / 2)
                    index = plateauEnd
                }
            }
            index += 1
        }
        return result
    }

    package static func prominence(_ counts: [Int], peak: Int) -> Int {
        var leftMinimum = counts[peak]
        var rightMinimum = counts[peak]
        var index = peak
        while index >= 0 && counts[index] <= counts[peak] {
            leftMinimum = min(leftMinimum, counts[index])
            index -= 1
        }
        index = peak
        while index < counts.count && counts[index] <= counts[peak] {
            rightMinimum = min(rightMinimum, counts[index])
            index += 1
        }
        return counts[peak] - max(leftMinimum, rightMinimum)
    }

    private static func footprintElongation(_ solid: [Bool], size: SIMD3<Int>, count: Int, check: @Sendable () throws -> Void) throws -> (
        elongation: Double, angle: Double
    ) {
        guard count >= 2 else { return (1, 0) }
        var sumX = 0.0
        var sumZ = 0.0
        for index in solid.indices {
            if index & 4095 == 0 { try check() }
            if solid[index] {
                sumX += Double(index % size.x)
                sumZ += Double(index / size.x % size.z)
            }
        }
        let meanX = sumX / Double(count)
        let meanZ = sumZ / Double(count)
        var sumSquaredX = 0.0
        var sumSquaredZ = 0.0
        var sumProductsXZ = 0.0
        for index in solid.indices {
            if index & 4095 == 0 { try check() }
            guard solid[index] else { continue }
            let dx = Double(index % size.x) - meanX
            let dz = Double(index / size.x % size.z) - meanZ
            sumSquaredX += dx * dx
            sumSquaredZ += dz * dz
            sumProductsXZ += dx * dz
        }
        let varianceX = sumSquaredX / Double(count - 1)
        let varianceZ = sumSquaredZ / Double(count - 1)
        let covarianceXZ = sumProductsXZ / Double(count - 1)
        let meanVariance = (varianceX + varianceZ) / 2
        let eigenvalueSpread = ((varianceX - varianceZ) * (varianceX - varianceZ) / 4 + covarianceXZ * covarianceXZ).squareRoot()
        let majorVariance = max(meanVariance + eigenvalueSpread, 1e-9)
        let minorVariance = max(meanVariance - eigenvalueSpread, 1e-9)
        let principalAxis: SIMD2<Double> =
            covarianceXZ == 0
            ? (varianceX > varianceZ ? SIMD2(1, 0) : SIMD2(0, 1))
            : (abs(meanVariance + eigenvalueSpread - varianceX) > abs(meanVariance + eigenvalueSpread - varianceZ)
                ? SIMD2(covarianceXZ, meanVariance + eigenvalueSpread - varianceX) : SIMD2(meanVariance + eigenvalueSpread - varianceZ, covarianceXZ))
        var angle = atan2(principalAxis.y, principalAxis.x) * 180 / .pi
        angle = angle.truncatingRemainder(dividingBy: 90)
        if angle < 0 { angle += 90 }
        let roundedAngle = rounded(angle, 1)
        return ((majorVariance / minorVariance).squareRoot(), roundedAngle == 90 ? 0 : roundedAngle)
    }

    private static func mirror(_ clipboard: BlockClipboard, solid: [Bool], axis: Int, count: Int, check: @Sendable () throws -> Void) throws -> Double {
        guard count > 0 else { return 0 }
        let size = clipboard.size
        var matches = 0
        for index in solid.indices {
            if index & 4095 == 0 { try check() }
            guard solid[index] else { continue }
            var mirroredPosition = SIMD3(index % size.x, index / (size.x * size.z), index / size.x % size.z)
            let extent = axis == 0 ? size.x : size.z
            let component = axis == 0 ? 0 : 2
            mirroredPosition[component] = extent - 1 - mirroredPosition[component]
            let mirroredIndex = mirroredPosition.x + mirroredPosition.z * size.x + mirroredPosition.y * size.x * size.z
            if solid[mirroredIndex] && clipboard.indices[mirroredIndex] == clipboard.indices[index] { matches += 1 }
        }
        return Double(matches) / Double(count)
    }

    private static func terrainProfile(_ clipboard: BlockClipboard, ground: [Bool], solid: [Bool], check: @Sendable () throws -> Void) throws
        -> StructureAnalysisReport.TerrainSummary?
    {
        let size = clipboard.size
        var blocksByHeight: [Int: Int] = [:]
        var count = 0
        for index in solid.indices {
            if index & 4095 == 0 { try check() }
            guard solid[index] && ground[Int(clipboard.indices[index])] else { continue }
            blocksByHeight[index / (size.x * size.z), default: 0] += 1
            count += 1
        }
        guard let low = blocksByHeight.keys.min(), let high = blocksByHeight.keys.max() else { return nil }
        return .init(minY: low, maxY: high, span: high - low + 1, blockCount: count, densityProfile: sparkline(blocksByHeight, from: low, to: high))
    }

    private static func doorList(_ clipboard: BlockClipboard, solid: [Bool], check: @Sendable () throws -> Void) throws -> [StructureAnalysisReport.Door] {
        var scan = DoorwayScan(clipboard, occupied: solid)
        var doors: [StructureAnalysisReport.Door] = []
        while let door = try scan.next(check: check) {
            doors.append(
                .init(
                    pos: [door.position.x, door.position.y, door.position.z], block: clipboard.palette[Int(door.paletteIndex)].name,
                    facing: door.facing.rawValue))
        }
        return doors.sorted { $0.pos.lexicographicallyPrecedes($1.pos) }
    }

    private static func lightCoverage(
        _ clipboard: BlockClipboard, states: [Bool], solid: [Bool], air: [Bool], airCount: Int, check: @Sendable () throws -> Void
    ) throws -> (count: Int, coverage: Double) {
        let lightSources = try solid.indices.map { index in
            if index & 4095 == 0 { try check() }
            return solid[index] && states[Int(clipboard.indices[index])]
        }
        let result = try LightCoverage.measure(lightSources, air: air, size: clipboard.size, radius: lightRadius, check: check)
        return (result.lights, airCount > 0 ? rounded(Double(result.covered) / Double(airCount), 4) : 0)
    }
}

private struct SelectionAnalysisInput {
    let catalog: BlockCatalog
    let grid: VoxelGrid
    let air: [Bool]
    let traits: [BlockTraits]
    let components: [Int]
    let rooms: [Int]

    init(_ clipboard: BlockClipboard, guide: ResourceGuide?, catalog: Result<BlockCatalog, Error>, check: @Sendable () throws -> Void) throws {
        try check()
        try clipboard.validate()
        self.catalog = try catalog.get()
        grid = try VoxelGrid(clipboard, check: check)
        air = try grid.air(check: check)
        traits = clipboard.palette.map { BlockTraits($0, guide: guide) }
        components = try VoxelComponents.label(grid.solid, size: clipboard.size, connectivity: 6, check: check).sizes
        rooms = try VoxelComponents.label(air, size: clipboard.size, connectivity: 6, known: grid.known, check: check).enclosedSizes
    }
}

package struct SelectionAnalysisSummary: Sendable {
    package let structure: StructureSummary
    package let connectedComponents: Int
    package let enclosedAirSpaces: Int
    package let entityRoots: Int
    package let placement: PlacementReport
}

package struct SelectionAnalysis: Encodable, Sendable {
    package let spatial: SpatialReport
    package let structure: StructureAnalysisReport

    package static func report(
        _ clipboard: BlockClipboard, colors: [String: SIMD3<Double>] = [:], path: String = "selection", guide: ResourceGuide? = nil,
        catalog: Result<BlockCatalog, Error> = BlockCatalog.shared,
        check: @Sendable () throws -> Void = {}
    ) throws -> SelectionAnalysis {
        let input = try SelectionAnalysisInput(clipboard, guide: guide, catalog: catalog, check: check)
        return SelectionAnalysis(
            spatial: try SpatialAnalysis.report(
                clipboard, grid: input.grid, components: input.components, rooms: input.rooms, traits: input.traits, colors: colors, guide: guide, check: check),
            structure: try StructureAnalysis.report(
                clipboard, path: path, grid: input.grid, air: input.air, rooms: input.rooms, traits: input.traits, guide: guide, catalog: input.catalog,
                check: check))
    }

    package static func summary(
        _ clipboard: BlockClipboard, guide: ResourceGuide? = nil, catalog: Result<BlockCatalog, Error> = BlockCatalog.shared,
        check: @Sendable () throws -> Void = {}
    ) throws
        -> SelectionAnalysisSummary
    {
        let input = try SelectionAnalysisInput(clipboard, guide: guide, catalog: catalog, check: check)
        return SelectionAnalysisSummary(
            structure: try StructureAnalysis.summary(
                clipboard, grid: input.grid, air: input.air, rooms: input.rooms, traits: input.traits, guide: guide, catalog: input.catalog, check: check),
            connectedComponents: input.components.count, enclosedAirSpaces: input.rooms.count, entityRoots: clipboard.entities?.count ?? 0,
            placement: try PlacementAnalysis.report(clipboard, grid: input.grid, check: check))
    }
    package init(spatial: SpatialReport, structure: StructureAnalysisReport) {
        self.spatial = spatial
        self.structure = structure
    }
}
