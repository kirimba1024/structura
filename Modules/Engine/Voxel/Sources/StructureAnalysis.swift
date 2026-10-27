import Assets
import WorldModel
import Foundation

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
        package enum CodingKeys: String, CodingKey { case minY = "min_y",maxY = "max_y",span,blockCount = "block_count",densityProfile = "density_profile" }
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
            case waterMaterialFraction = "water_material_fraction",netherMaterialFraction = "nether_material_fraction",glassFraction = "glass_fraction"
            case stoneFamilyFraction = "stone_family_fraction",hasOwnGround = "has_own_ground",caveFriendlyGuess = "cave_friendly_guess"
        }
        package init(waterMaterialFraction: Double, netherMaterialFraction: Double, glassFraction: Double, stoneFamilyFraction: Double, hasOwnGround: Bool, caveFriendlyGuess: Bool) {
            self.waterMaterialFraction = waterMaterialFraction
            self.netherMaterialFraction = netherMaterialFraction
            self.glassFraction = glassFraction
            self.stoneFamilyFraction = stoneFamilyFraction
            self.hasOwnGround = hasOwnGround
            self.caveFriendlyGuess = caveFriendlyGuess
        }
    }

    package struct Shares: Encodable, Equatable, Sendable {
        package let entries: [(name: String,percent: Double)]
        package static func == (a: Self,b: Self) -> Bool { a.entries.map(\.name) == b.entries.map(\.name) && a.entries.map(\.percent) == b.entries.map(\.percent) }
        package func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: Key.self)
            for entry in entries { try container.encode(entry.percent,forKey: Key(entry.name)) }
        }
        private struct Key: CodingKey {
            let stringValue: String
            init(_ value: String) { stringValue = value }
            init?(stringValue: String) { self.stringValue = stringValue }
            var intValue: Int? { nil }
            init?(intValue: Int) { nil }
        }
        package init(entries: [(name: String,percent: Double)]) {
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
    package let lightCoverageMetric = "Known active vanilla sources within Euclidean radius \(StructureAnalysis.lightRadius) blocks; ignores occlusion and Minecraft light propagation"

    package enum CodingKeys: String, CodingKey {
        case summary,path,size,blockCount = "block_count",paletteSize = "palette_size",density,components,mainComponentSize = "main_component_size"
        case debrisFraction = "debris_fraction",floatingFraction = "floating_fraction",paletteEntropyBits = "palette_entropy_bits",compressionRatio = "compression_ratio"
        case mirrorSymmetryX = "mirror_symmetry_x",mirrorSymmetryZ = "mirror_symmetry_z",naturalTerrainFraction = "natural_terrain_fraction",bedrockFraction = "bedrock_fraction"
        case roomCount = "room_count",roomSizes = "room_sizes",footprintElongation = "footprint_elongation",footprintAxisDeg = "footprint_axis_deg",floorCount = "floor_count"
        case verticalProfile = "vertical_profile",terrainProfile = "terrain_profile",environmentFit = "environment_fit",materialFamilies = "material_families"
        case doorCount = "door_count",doors,lightSourceCount = "light_source_count",lightCoverage = "light_coverage",warnings
        case connectivity,lightCoverageMetric = "light_coverage_metric"
    }
    package init(summary: String, path: String, size: [Int], blockCount: Int, paletteSize: Int, density: Double, components: Int, mainComponentSize: Int, debrisFraction: Double, floatingFraction: Double, paletteEntropyBits: Double, compressionRatio: Double, mirrorSymmetryX: Double, mirrorSymmetryZ: Double, naturalTerrainFraction: Double, bedrockFraction: Double, roomCount: Int, roomSizes: [Int], footprintElongation: Double, footprintAxisDeg: Double, floorCount: Int, verticalProfile: String, terrainProfile: TerrainSummary?, environmentFit: EnvironmentFit, materialFamilies: Shares, doorCount: Int, doors: [Door], lightSourceCount: Int, lightCoverage: Double, warnings: [String]) {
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
    case disconnected(parts: Int,fraction: Double),floating(Double),sparse(Double),terrain(Double),bedrock(Double)

    package var description: String {
        switch self {
        case .disconnected(let parts,let fraction): "debris: \(parts) disconnected component(s), \(String(format: "%.1f",fraction*100))% of blocks -- consider dropping"
        case .floating(let fraction): "floating: \(String(format: "%.1f",fraction*100))% of blocks have no support chain to the floor plane -- check for a detached wing"
        case .sparse(let density): "very low density (\(String(format: "%.2f",density*100))%) -- bounding box likely still has untrimmed padding"
        case .terrain(let fraction): "possible captured terrain: \(String(format: "%.1f",fraction*100))% of blocks are ground material -- check the selection"
        case .bedrock(let fraction): "bedrock: \(String(format: "%.1f",fraction*100))% of blocks -- almost never a deliberate material choice, near-certain sign the selection reached the world floor"
        }
    }
}

package enum StructureAnalysis {
    package static let lightRadius = 7

    private struct Facts {
        let overview: StructureSummary
        let ys: [Int: Int]
        let density: Double
        let components: [Int]
        let main: Int
        let debris: Double
        let floating: Double
        let natural: Double
        let bedrock: Double
        let footprint: (elongation: Double,angle: Double)
        let floors: Int
        let shares: [(name: String,percent: Double)]
        let doors: [StructureAnalysisReport.Door]
        let lights: (count: Int,coverage: Double)
    }

    package static func report(_ value: BlockClipboard,path: String,guide: ResourceGuide? = nil,check: @Sendable () throws -> Void = {}) throws -> StructureAnalysisReport {
        try check()
        try value.validate()
        let grid = try VoxelGrid(value,check: check),air = try grid.air(check: check)
        let rooms = try VoxelComponents.label(air,size: value.size,connectivity: 6,known: grid.known,check: check).enclosedSizes
        return try report(value,path: path,grid: grid,air: air,rooms: rooms,traits: value.palette.map { BlockTraits($0,guide: guide) },guide: guide,check: check)
    }

    package static func report(_ value: BlockClipboard,path: String,grid: VoxelGrid,air: [Bool],rooms: [Int],traits: [BlockTraits],guide: ResourceGuide?,check: @Sendable () throws -> Void) throws -> StructureAnalysisReport {
        let facts = try facts(value,grid: grid,air: air,rooms: rooms,traits: traits,guide: guide,check: check)
        let overview = facts.overview,size = value.size,blockCount = overview.occupiedCells,total = Double(max(blockCount,1))
        let histogram = overview.materials,solid = grid.solid
        func share(_ accept: (String) -> Bool) -> Double { Double(histogram.filter { accept($0.key) }.values.reduce(0,+))/total }
        let entropy = histogram.keys.sorted().reduce(0.0) { sum,name in
            let p = Double(histogram[name]!)/total
            return sum-p*log2(p)
        }
        let stone = share { $0.contains("stone") || $0.contains("cobble") || $0.contains("brick") },glass = share { $0.contains("glass") }
        let environment = StructureAnalysisReport.EnvironmentFit(
            waterMaterialFraction: rounded(share { MaterialCategories.water.contains($0) },4),netherMaterialFraction: rounded(share { MaterialCategories.nether.contains($0) },4),
            glassFraction: rounded(glass,4),stoneFamilyFraction: rounded(stone,4),hasOwnGround: facts.natural > 0.15,caveFriendlyGuess: stone > 0.5 && glass < 0.05)
        return StructureAnalysisReport(
            summary: overview.summary,path: path,size: [size.x,size.y,size.z],blockCount: blockCount,paletteSize: value.palette.count,
            density: rounded(facts.density,4),components: facts.components.count,mainComponentSize: facts.main,debrisFraction: rounded(facts.debris,4),floatingFraction: rounded(facts.floating,4),
            paletteEntropyBits: rounded(entropy,3),compressionRatio: rounded(try StructureCompression.ratio(value,solid: solid,check: check),4),
            mirrorSymmetryX: rounded(try mirror(value,solid: solid,axis: 0,count: blockCount,check: check),3),mirrorSymmetryZ: rounded(try mirror(value,solid: solid,axis: 2,count: blockCount,check: check),3),
            naturalTerrainFraction: rounded(facts.natural,4),bedrockFraction: rounded(facts.bedrock,4),roomCount: rooms.count,roomSizes: Array(rooms.sorted(by: >).prefix(8)),
            footprintElongation: rounded(facts.footprint.elongation,2),footprintAxisDeg: facts.footprint.angle,floorCount: facts.floors,
            verticalProfile: facts.ys.isEmpty ? "" : sparkline(facts.ys,from: facts.ys.keys.min()!,to: facts.ys.keys.max()!),
            terrainProfile: try terrainProfile(value,ground: traits.map(\.ground),solid: solid,check: check),environmentFit: environment,materialFamilies: .init(entries: facts.shares),
            doorCount: facts.doors.count,doors: facts.doors,lightSourceCount: facts.lights.count,lightCoverage: facts.lights.coverage,warnings: overview.warnings)
    }

    fileprivate static func summary(_ value: BlockClipboard,grid: VoxelGrid,air: [Bool],rooms: [Int],traits: [BlockTraits],guide: ResourceGuide?,check: @Sendable () throws -> Void) throws -> StructureSummary {
        try facts(value,grid: grid,air: air,rooms: rooms,traits: traits,guide: guide,check: check).overview
    }

    private static func facts(_ value: BlockClipboard,grid: VoxelGrid,air: [Bool],rooms: [Int],traits: [BlockTraits],guide: ResourceGuide?,check: @Sendable () throws -> Void) throws -> Facts {
        let size = value.size,count = value.indices.count,names = value.palette.map(\.name),solid = grid.solid
        var perState = [Int](repeating: 0,count: value.palette.count),blockCount = 0,airCount = 0,ys: [Int: Int] = [:]
        for i in 0..<count {
            if i & 4095 == 0 { try check() }
            guard value.indices[i] != BlockClipboard.omitted else { continue }
            let state = Int(value.indices[i])
            if value.palette[state].isAir { airCount += 1; continue }
            blockCount += 1; perState[state] += 1
            ys[i/(size.x*size.z),default: 0] += 1
        }
        var histogram: [String: Int] = [:]
        for (state,n) in perState.enumerated() where n > 0 { histogram[names[state],default: 0] += n }
        let total = Double(max(blockCount,1)),volume = Double(size.x*size.y*size.z)

        let solidLabels = try VoxelComponents.label(solid,size: size,connectivity: VoxelSupport.connectivity,check: check)
        let components = solidLabels.sizes.sorted(by: >),main = components.first ?? 0
        let debris = components.isEmpty ? 0 : 1-Double(main)/Double(components.reduce(0,+))
        let floating = try VoxelSupport.measure(solid,size: size,components: solidLabels,check: check).floatingShare
        let natural = Double(perState.indices.reduce(0) { $0+(traits[$1].ground ? perState[$1] : 0) })/total
        let bedrock = Double(histogram["minecraft:bedrock"] ?? 0)/total
        let footprint = try footprintElongation(solid,size: size,count: blockCount,check: check)
        var families: [String: Int] = [:],firstSeen: [String: Int] = [:]
        for (state,n) in perState.enumerated() where n > 0 {
            let family = MaterialCategories.family(names[state],guide: guide)
            families[family,default: 0] += n
            if firstSeen[family] == nil { firstSeen[family] = state }
        }
        let shares = families.sorted { $0.value != $1.value ? $0.value > $1.value : firstSeen[$0.key]! < firstSeen[$1.key]! }
            .map { (name: $0.key,percent: rounded(100*Double($0.value)/total,1)) }
        let doors = try doorList(value,solid: solid,check: check)
        let lights = try lightCoverage(value,states: traits.map(\.emitsLight),solid: solid,air: air,airCount: airCount,check: check)
        let density = Double(blockCount)/volume
        var findings: [StructureFinding] = []
        if debris > 0.005 { findings.append(.disconnected(parts: components.count-1,fraction: debris)) }
        if floating > 0.02 { findings.append(.floating(floating)) }
        if density < 0.02 { findings.append(.sparse(density)) }
        if natural > 0.15 { findings.append(.terrain(natural)) }
        if bedrock > 0.001 { findings.append(.bedrock(bedrock)) }
        let floors = floorCount(ys)
        var summaryParts = ["\(size.x)x\(size.y)x\(size.z)","\(floors) floor(s)","\(rooms.count) enclosed air space(s)",
                            shares.prefix(2).map { "\($0.name) \($0.percent)%" }.joined(separator: ", "),
                            footprint.angle < 5 || footprint.angle > 85 ? "grid-aligned" : "rotated \(footprint.angle) deg",
                            "\(doors.count) door(s)","light proximity \(String(format: "%.0f",lights.coverage*100))%"]
        if !findings.isEmpty { summaryParts.append("\(findings.count) warning(s)") }
        return Facts(overview: StructureSummary(summary: summaryParts.joined(separator: " | "),findings: findings,occupiedCells: blockCount,materials: histogram,
            floorCount: floors,doorCount: doors.count,lightCoverage: lights.coverage,orientation: footprint.angle,families: .init(entries: shares)),
            ys: ys,density: density,components: components,main: main,debris: debris,floating: floating,natural: natural,bedrock: bedrock,
            footprint: footprint,floors: floors,shares: shares,doors: doors,lights: lights)
    }

    package static func rounded(_ value: Double,_ digits: Int) -> Double { Double(String(format: "%.\(digits)f",value)) ?? value }

    package static func sparkline(_ counts: [Int: Int],from low: Int,to high: Int,width: Int = 40) -> String {
        guard !counts.isEmpty else { return "" }
        let span = high-low+1,ramp = Array(" ▁▂▃▄▅▆▇█")
        var buckets = [Int](repeating: 0,count: min(width,span))
        for (y,n) in counts { buckets[min(buckets.count-1,(y-low)*buckets.count/span)] += n }
        let peak = Double(buckets.max() ?? 0) == 0 ? 1 : Double(buckets.max()!)
        return String(buckets.map { ramp[Int((Double($0)/peak*Double(ramp.count-1)).rounded(.toNearestOrEven))] })
    }

    package static func floorCount(_ ys: [Int: Int]) -> Int {
        guard let low = ys.keys.min(),let high = ys.keys.max() else { return 0 }
        if low == high { return 1 }
        var counts: [Int] = [],previous = low-1
        for y in ys.keys.sorted() {
            counts += [Int](repeating: 0,count: min(y-previous-1,2))
            counts.append(ys[y]!); previous = y
        }
        let threshold = Double(counts.max()!)*0.15
        return max(1,peaks(counts).filter { Double(prominence(counts,peak: $0)) >= threshold }.count)
    }

    package static func peaks(_ x: [Int]) -> [Int] {
        var result: [Int] = [],i = 1
        let last = x.count-1
        while i < last {
            if x[i-1] < x[i] {
                var ahead = i+1
                while ahead < last && x[ahead] == x[i] { ahead += 1 }
                if x[ahead] < x[i] { result.append((i+ahead-1)/2); i = ahead }
            }
            i += 1
        }
        return result
    }

    package static func prominence(_ x: [Int],peak: Int) -> Int {
        var left = x[peak],right = x[peak],i = peak
        while i >= 0 && x[i] <= x[peak] { left = min(left,x[i]); i -= 1 }
        i = peak
        while i < x.count && x[i] <= x[peak] { right = min(right,x[i]); i += 1 }
        return x[peak]-max(left,right)
    }

    private static func footprintElongation(_ solid: [Bool],size: SIMD3<Int>,count: Int,check: @Sendable () throws -> Void) throws -> (elongation: Double,angle: Double) {
        guard count >= 2 else { return (1,0) }
        var sumX = 0.0,sumZ = 0.0
        for i in solid.indices {
            if i & 4095 == 0 { try check() }
            if solid[i] { sumX += Double(i%size.x); sumZ += Double(i/size.x%size.z) }
        }
        let meanX = sumX/Double(count),meanZ = sumZ/Double(count)
        var xx = 0.0,zz = 0.0,xz = 0.0
        for i in solid.indices {
            if i & 4095 == 0 { try check() }
            guard solid[i] else { continue }
            let dx = Double(i%size.x)-meanX,dz = Double(i/size.x%size.z)-meanZ
            xx += dx*dx; zz += dz*dz; xz += dx*dz
        }
        let a = xx/Double(count-1),d = zz/Double(count-1),b = xz/Double(count-1)
        let half = (a+d)/2,spread = ((a-d)*(a-d)/4+b*b).squareRoot()
        let major = max(half+spread,1e-9),minor = max(half-spread,1e-9)
        let vector: SIMD2<Double> = b == 0 ? (a > d ? SIMD2(1,0) : SIMD2(0,1)) : (abs(half+spread-a) > abs(half+spread-d) ? SIMD2(b,half+spread-a) : SIMD2(half+spread-d,b))
        var angle = atan2(vector.y,vector.x)*180 / .pi
        angle = angle.truncatingRemainder(dividingBy: 90)
        if angle < 0 { angle += 90 }
        let axis = rounded(angle,1)
        return ((major/minor).squareRoot(),axis == 90 ? 0 : axis)
    }

    private static func mirror(_ value: BlockClipboard,solid: [Bool],axis: Int,count: Int,check: @Sendable () throws -> Void) throws -> Double {
        guard count > 0 else { return 0 }
        let size = value.size
        var matches = 0
        for i in solid.indices {
            if i & 4095 == 0 { try check() }
            guard solid[i] else { continue }
            var p = SIMD3(i%size.x,i/(size.x*size.z),i/size.x%size.z)
            let extent = axis == 0 ? size.x : size.z,component = axis == 0 ? 0 : 2
            p[component] = extent-1-p[component]
            let j = p.x+p.z*size.x+p.y*size.x*size.z
            if solid[j] && value.indices[j] == value.indices[i] { matches += 1 }
        }
        return Double(matches)/Double(count)
    }

    private static func terrainProfile(_ value: BlockClipboard,ground: [Bool],solid: [Bool],check: @Sendable () throws -> Void) throws -> StructureAnalysisReport.TerrainSummary? {
        let size = value.size
        var ys: [Int: Int] = [:],count = 0
        for i in solid.indices {
            if i & 4095 == 0 { try check() }
            guard solid[i] && ground[Int(value.indices[i])] else { continue }
            ys[i/(size.x*size.z),default: 0] += 1; count += 1
        }
        guard let low = ys.keys.min(),let high = ys.keys.max() else { return nil }
        return .init(minY: low,maxY: high,span: high-low+1,blockCount: count,densityProfile: sparkline(ys,from: low,to: high))
    }

    private static func doorList(_ value: BlockClipboard,solid: [Bool],check: @Sendable () throws -> Void) throws -> [StructureAnalysisReport.Door] {
        var scan = DoorwayScan(value,occupied: solid)
        var doors: [StructureAnalysisReport.Door] = []
        while let door = try scan.next(check: check) {
            doors.append(.init(pos: [door.position.x,door.position.y,door.position.z],block: value.palette[Int(door.paletteIndex)].name,facing: door.facing.rawValue))
        }
        return doors.sorted { $0.pos.lexicographicallyPrecedes($1.pos) }
    }

    private static func lightCoverage(_ value: BlockClipboard,states: [Bool],solid: [Bool],air: [Bool],airCount: Int,check: @Sendable () throws -> Void) throws -> (count: Int,coverage: Double) {
        let features = try solid.indices.map { i in
            if i & 4095 == 0 { try check() }
            return solid[i] && states[Int(value.indices[i])]
        }
        let result = try LightCoverage.measure(features,air: air,size: value.size,radius: lightRadius,check: check)
        return (result.lights,airCount > 0 ? rounded(Double(result.covered)/Double(airCount),4) : 0)
    }
}

private struct SelectionAnalysisInput {
    let grid: VoxelGrid
    let air: [Bool]
    let traits: [BlockTraits]
    let components: [Int]
    let rooms: [Int]

    init(_ value: BlockClipboard,guide: ResourceGuide?,check: @Sendable () throws -> Void) throws {
        try check()
        try value.validate()
        grid = try VoxelGrid(value,check: check); air = try grid.air(check: check)
        traits = value.palette.map { BlockTraits($0,guide: guide) }
        components = try VoxelComponents.label(grid.solid,size: value.size,connectivity: 6,check: check).sizes
        rooms = try VoxelComponents.label(air,size: value.size,connectivity: 6,known: grid.known,check: check).enclosedSizes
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

    package static func report(_ value: BlockClipboard,colors: [String: SIMD3<Double>] = [:],path: String = "selection",guide: ResourceGuide? = nil,check: @Sendable () throws -> Void = {}) throws -> SelectionAnalysis {
        let input = try SelectionAnalysisInput(value,guide: guide,check: check)
        return SelectionAnalysis(
            spatial: try SpatialAnalysis.report(value,grid: input.grid,components: input.components,rooms: input.rooms,traits: input.traits,colors: colors,guide: guide,check: check),
            structure: try StructureAnalysis.report(value,path: path,grid: input.grid,air: input.air,rooms: input.rooms,traits: input.traits,guide: guide,check: check))
    }

    package static func summary(_ value: BlockClipboard,guide: ResourceGuide? = nil,check: @Sendable () throws -> Void = {}) throws -> SelectionAnalysisSummary {
        let input = try SelectionAnalysisInput(value,guide: guide,check: check)
        return SelectionAnalysisSummary(
            structure: try StructureAnalysis.summary(value,grid: input.grid,air: input.air,rooms: input.rooms,traits: input.traits,guide: guide,check: check),
            connectedComponents: input.components.count,enclosedAirSpaces: input.rooms.count,entityRoots: value.entities?.count ?? 0,
            placement: try PlacementAnalysis.report(value,grid: input.grid,check: check))
    }
    package init(spatial: SpatialReport, structure: StructureAnalysisReport) {
        self.spatial = spatial
        self.structure = structure
    }
}
