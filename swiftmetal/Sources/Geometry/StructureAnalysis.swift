import Foundation
import zlib

struct StructureAnalysisReport: Encodable, Sendable {
    struct Door: Encodable, Equatable, Sendable {
        let pos: [Int]
        let block: String
        let facing: String
    }

    struct TerrainProfile: Encodable, Equatable, Sendable {
        let minY: Int
        let maxY: Int
        let span: Int
        let blockCount: Int
        let densityProfile: String
        enum CodingKeys: String, CodingKey { case minY = "min_y",maxY = "max_y",span,blockCount = "block_count",densityProfile = "density_profile" }
    }

    struct EnvironmentFit: Encodable, Equatable, Sendable {
        let waterMaterialFraction: Double
        let netherMaterialFraction: Double
        let glassFraction: Double
        let stoneFamilyFraction: Double
        let hasOwnGround: Bool
        let caveFriendlyGuess: Bool
        enum CodingKeys: String, CodingKey {
            case waterMaterialFraction = "water_material_fraction",netherMaterialFraction = "nether_material_fraction",glassFraction = "glass_fraction"
            case stoneFamilyFraction = "stone_family_fraction",hasOwnGround = "has_own_ground",caveFriendlyGuess = "cave_friendly_guess"
        }
    }

    struct Shares: Encodable, Equatable, Sendable {
        let entries: [(name: String,percent: Double)]
        static func == (a: Self,b: Self) -> Bool { a.entries.map(\.name) == b.entries.map(\.name) && a.entries.map(\.percent) == b.entries.map(\.percent) }
        func encode(to encoder: Encoder) throws {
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
    }

    let summary: String
    let path: String
    let size: [Int]
    let blockCount: Int
    let paletteSize: Int
    let density: Double
    let components: Int
    let mainComponentSize: Int
    let debrisFraction: Double
    let floatingFraction: Double
    let paletteEntropyBits: Double
    let compressionRatio: Double
    let mirrorSymmetryX: Double
    let mirrorSymmetryZ: Double
    let naturalTerrainFraction: Double
    let bedrockFraction: Double
    let roomCount: Int
    let roomSizes: [Int]
    let footprintElongation: Double
    let footprintAxisDeg: Double
    let floorCount: Int
    let verticalProfile: String
    let terrainProfile: TerrainProfile?
    let environmentFit: EnvironmentFit
    let materialFamilies: Shares
    let doorCount: Int
    let doors: [Door]
    let lightSourceCount: Int
    let lightCoverage: Double
    let warnings: [String]

    enum CodingKeys: String, CodingKey {
        case summary,path,size,blockCount = "block_count",paletteSize = "palette_size",density,components,mainComponentSize = "main_component_size"
        case debrisFraction = "debris_fraction",floatingFraction = "floating_fraction",paletteEntropyBits = "palette_entropy_bits",compressionRatio = "compression_ratio"
        case mirrorSymmetryX = "mirror_symmetry_x",mirrorSymmetryZ = "mirror_symmetry_z",naturalTerrainFraction = "natural_terrain_fraction",bedrockFraction = "bedrock_fraction"
        case roomCount = "room_count",roomSizes = "room_sizes",footprintElongation = "footprint_elongation",footprintAxisDeg = "footprint_axis_deg",floorCount = "floor_count"
        case verticalProfile = "vertical_profile",terrainProfile = "terrain_profile",environmentFit = "environment_fit",materialFamilies = "material_families"
        case doorCount = "door_count",doors,lightSourceCount = "light_source_count",lightCoverage = "light_coverage",warnings
    }
}

enum StructureAnalysis {
    static let lightRadius = 7

    static func report(_ value: BlockClipboard,path: String) throws -> StructureAnalysisReport {
        try value.validate()
        let size = value.size,count = value.indices.count,names = value.palette.map(\.name)
        var solid = [Bool](repeating: false,count: count),air = [Bool](repeating: false,count: count)
        var perState = [Int](repeating: 0,count: value.palette.count),blockCount = 0,airCount = 0,ys: [Int: Int] = [:]
        for i in 0..<count where value.indices[i] != BlockClipboard.omitted {
            let state = Int(value.indices[i])
            if value.palette[state].isAir { air[i] = true; airCount += 1; continue }
            solid[i] = true; blockCount += 1; perState[state] += 1
            ys[i/(size.x*size.z),default: 0] += 1
        }
        var histogram: [String: Int] = [:]
        for (state,n) in perState.enumerated() where n > 0 { histogram[names[state],default: 0] += n }
        let total = Double(max(blockCount,1)),volume = Double(size.x*size.y*size.z)
        func share(_ accept: (String) -> Bool) -> Double { Double(histogram.filter { accept($0.key) }.values.reduce(0,+))/total }

        let solidLabels = label(solid,size: size,connectivity: 26)
        let components = solidLabels.sizes.sorted(by: >),main = components.first ?? 0
        let debris = components.isEmpty ? 0 : 1-Double(main)/Double(components.reduce(0,+))
        var floating = 0.0
        if let bottom = ys.keys.min() {
            var touching = Set<Int32>()
            for z in 0..<size.z { for x in 0..<size.x {
                let i = x+z*size.x+bottom*size.x*size.z
                if solid[i] { touching.insert(solidLabels.labels[i]) }
            } }
            floating = 1-Double(touching.reduce(0) { $0+solidLabels.sizes[Int($1)-1] })/Double(blockCount)
        }
        let entropy = histogram.keys.sorted().reduce(0.0) { sum,name in
            let p = Double(histogram[name]!)/total
            return sum-p*log2(p)
        }
        let rooms = label(air,size: size,connectivity: 6).sizes.sorted(by: >)
        let natural = share { MaterialCategories.natural.contains($0) }
        let bedrock = Double(histogram["minecraft:bedrock"] ?? 0)/total
        let footprint = footprintElongation(solid,size: size,count: blockCount)
        let stone = share { $0.contains("stone") || $0.contains("cobble") || $0.contains("brick") },glass = share { $0.contains("glass") }
        let environment = StructureAnalysisReport.EnvironmentFit(
            waterMaterialFraction: rounded(share { MaterialCategories.water.contains($0) },4),netherMaterialFraction: rounded(share { MaterialCategories.nether.contains($0) },4),
            glassFraction: rounded(glass,4),stoneFamilyFraction: rounded(stone,4),hasOwnGround: natural > 0.15,caveFriendlyGuess: stone > 0.5 && glass < 0.05)
        var families: [String: Int] = [:],firstSeen: [String: Int] = [:]
        for (state,n) in perState.enumerated() where n > 0 {
            let family = MaterialCategories.family(names[state])
            families[family,default: 0] += n
            if firstSeen[family] == nil { firstSeen[family] = state }
        }
        let shares = families.sorted { $0.value != $1.value ? $0.value > $1.value : firstSeen[$0.key]! < firstSeen[$1.key]! }
            .map { (name: $0.key,percent: rounded(100*Double($0.value)/total,1)) }
        let doors = doorList(value,solid: solid)
        let lights = lightCoverage(value,solid: solid,air: air,airCount: airCount)
        let density = Double(blockCount)/volume
        var warnings: [String] = []
        if debris > 0.005 { warnings.append("debris: \(components.count-1) disconnected component(s), \(String(format: "%.1f",debris*100))% of blocks -- consider dropping") }
        if floating > 0.02 { warnings.append("floating: \(String(format: "%.1f",floating*100))% of blocks have no support chain to the floor plane -- check for a detached wing") }
        if density < 0.02 { warnings.append("very low density (\(String(format: "%.2f",density*100))%) -- bounding box likely still has untrimmed padding") }
        if natural > 0.15 { warnings.append("likely captured terrain: \(String(format: "%.1f",natural*100))% of blocks are natural material (dirt/grass/stone/...) -- check for an attached hill/tree") }
        if bedrock > 0.001 { warnings.append("bedrock: \(String(format: "%.1f",bedrock*100))% of blocks -- almost never a deliberate material choice, near-certain sign the selection reached the world floor") }
        let floors = floorCount(ys)
        var summaryParts = ["\(size.x)x\(size.y)x\(size.z)","\(floors) floor(s)","\(rooms.count) room(s)",
                            shares.prefix(2).map { "\($0.name) \($0.percent)%" }.joined(separator: ", "),
                            footprint.angle < 5 || footprint.angle > 85 ? "grid-aligned" : "rotated \(footprint.angle) deg",
                            "\(doors.count) door(s)","light coverage \(String(format: "%.0f",lights.coverage*100))%"]
        if !warnings.isEmpty { summaryParts.append("\(warnings.count) warning(s)") }
        return StructureAnalysisReport(
            summary: summaryParts.joined(separator: " | "),path: path,size: [size.x,size.y,size.z],blockCount: blockCount,paletteSize: value.palette.count,
            density: rounded(density,4),components: components.count,mainComponentSize: main,debrisFraction: rounded(debris,4),floatingFraction: rounded(floating,4),
            paletteEntropyBits: rounded(entropy,3),compressionRatio: rounded(compressionRatio(value,solid: solid),4),
            mirrorSymmetryX: rounded(mirror(value,solid: solid,axis: 0,count: blockCount),3),mirrorSymmetryZ: rounded(mirror(value,solid: solid,axis: 2,count: blockCount),3),
            naturalTerrainFraction: rounded(natural,4),bedrockFraction: rounded(bedrock,4),roomCount: rooms.count,roomSizes: Array(rooms.prefix(8)),
            footprintElongation: rounded(footprint.elongation,2),footprintAxisDeg: footprint.angle,floorCount: floors,
            verticalProfile: ys.isEmpty ? "" : sparkline(ys,from: ys.keys.min()!,to: ys.keys.max()!),
            terrainProfile: terrainProfile(value,solid: solid),environmentFit: environment,materialFamilies: .init(entries: shares),
            doorCount: doors.count,doors: doors,lightSourceCount: lights.count,lightCoverage: lights.coverage,warnings: warnings)
    }

    static func rounded(_ value: Double,_ digits: Int) -> Double { Double(String(format: "%.\(digits)f",value)) ?? value }

    static func label(_ mask: [Bool],size: SIMD3<Int>,connectivity: Int) -> (labels: [Int32],sizes: [Int]) {
        var labels = [Int32](repeating: 0,count: mask.count),sizes: [Int] = [],queue: [Int] = []
        var offsets: [SIMD3<Int>] = []
        for dy in -1...1 { for dz in -1...1 { for dx in -1...1 {
            let distance = abs(dx)+abs(dy)+abs(dz)
            if distance > 0 && (connectivity == 26 || distance == 1) { offsets.append(SIMD3(dx,dy,dz)) }
        } } }
        let plane = size.x*size.z
        for start in mask.indices where mask[start] && labels[start] == 0 {
            let label = Int32(sizes.count+1)
            labels[start] = label; queue = [start]
            var cursor = 0
            while cursor < queue.count {
                let i = queue[cursor]; cursor += 1
                let x = i%size.x,z = i/size.x%size.z,y = i/plane
                for offset in offsets {
                    let nx = x+offset.x,ny = y+offset.y,nz = z+offset.z
                    guard nx >= 0,ny >= 0,nz >= 0,nx < size.x,ny < size.y,nz < size.z else { continue }
                    let n = nx+nz*size.x+ny*plane
                    if mask[n] && labels[n] == 0 { labels[n] = label; queue.append(n) }
                }
            }
            sizes.append(queue.count)
        }
        return (labels,sizes)
    }

    static func sparkline(_ counts: [Int: Int],from low: Int,to high: Int,width: Int = 40) -> String {
        guard !counts.isEmpty else { return "" }
        let span = high-low+1,ramp = Array(" ▁▂▃▄▅▆▇█")
        var buckets = [Int](repeating: 0,count: min(width,span))
        for (y,n) in counts { buckets[min(buckets.count-1,(y-low)*buckets.count/span)] += n }
        let peak = Double(buckets.max() ?? 0) == 0 ? 1 : Double(buckets.max()!)
        return String(buckets.map { ramp[Int((Double($0)/peak*Double(ramp.count-1)).rounded(.toNearestOrEven))] })
    }

    static func floorCount(_ ys: [Int: Int]) -> Int {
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

    static func peaks(_ x: [Int]) -> [Int] {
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

    static func prominence(_ x: [Int],peak: Int) -> Int {
        var left = x[peak],right = x[peak],i = peak
        while i >= 0 && x[i] <= x[peak] { left = min(left,x[i]); i -= 1 }
        i = peak
        while i < x.count && x[i] <= x[peak] { right = min(right,x[i]); i += 1 }
        return x[peak]-max(left,right)
    }

    private static func footprintElongation(_ solid: [Bool],size: SIMD3<Int>,count: Int) -> (elongation: Double,angle: Double) {
        guard count >= 2 else { return (1,0) }
        var sumX = 0.0,sumZ = 0.0
        for i in solid.indices where solid[i] { sumX += Double(i%size.x); sumZ += Double(i/size.x%size.z) }
        let meanX = sumX/Double(count),meanZ = sumZ/Double(count)
        var xx = 0.0,zz = 0.0,xz = 0.0
        for i in solid.indices where solid[i] {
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

    private static func compressionRatio(_ value: BlockClipboard,solid: [Bool]) -> Double {
        let size = value.size
        var raw = Data()
        raw.reserveCapacity(solid.reduce(0) { $0+($1 ? 16 : 0) })
        for x in 0..<size.x { for y in 0..<size.y { for z in 0..<size.z {
            let i = x+z*size.x+y*size.x*size.z
            guard solid[i] else { continue }
            for n in [UInt32(x),UInt32(y),UInt32(z),value.indices[i]] { withUnsafeBytes(of: n.bigEndian) { raw.append(contentsOf: $0) } }
        } } }
        guard !raw.isEmpty else { return 0 }
        var length = compressBound(uLong(raw.count))
        var output = Data(count: Int(length))
        let status = output.withUnsafeMutableBytes { target in
            raw.withUnsafeBytes { source in
                compress2(target.bindMemory(to: Bytef.self).baseAddress,&length,source.bindMemory(to: Bytef.self).baseAddress,uLong(raw.count),9)
            }
        }
        return status == Z_OK ? Double(length)/Double(raw.count) : 0
    }

    private static func mirror(_ value: BlockClipboard,solid: [Bool],axis: Int,count: Int) -> Double {
        guard count > 0 else { return 0 }
        let size = value.size
        var matches = 0
        for i in solid.indices where solid[i] {
            var p = SIMD3(i%size.x,i/(size.x*size.z),i/size.x%size.z)
            let extent = axis == 0 ? size.x : size.z,component = axis == 0 ? 0 : 2
            p[component] = extent-1-p[component]
            let j = p.x+p.z*size.x+p.y*size.x*size.z
            if solid[j] && value.indices[j] == value.indices[i] { matches += 1 }
        }
        return Double(matches)/Double(count)
    }

    private static func terrainProfile(_ value: BlockClipboard,solid: [Bool]) -> StructureAnalysisReport.TerrainProfile? {
        let size = value.size
        var ys: [Int: Int] = [:],count = 0
        for i in solid.indices where solid[i] && MaterialCategories.natural.contains(value.palette[Int(value.indices[i])].name) {
            ys[i/(size.x*size.z),default: 0] += 1; count += 1
        }
        guard let low = ys.keys.min(),let high = ys.keys.max() else { return nil }
        return .init(minY: low,maxY: high,span: high-low+1,blockCount: count,densityProfile: sparkline(ys,from: low,to: high))
    }

    private static func doorList(_ value: BlockClipboard,solid: [Bool]) -> [StructureAnalysisReport.Door] {
        let size = value.size
        var doors: [StructureAnalysisReport.Door] = []
        for i in solid.indices where solid[i] {
            let state = value.palette[Int(value.indices[i])]
            guard state.name.hasSuffix("_door"),state.properties["half"] == "lower",let facing = state.properties["facing"],["north","south","east","west"].contains(facing) else { continue }
            doors.append(.init(pos: [i%size.x,i/(size.x*size.z),i/size.x%size.z],block: state.name,facing: facing))
        }
        return doors.sorted { $0.pos.lexicographicallyPrecedes($1.pos) }
    }

    private static func lightCoverage(_ value: BlockClipboard,solid: [Bool],air: [Bool],airCount: Int) -> (count: Int,coverage: Double) {
        let size = value.size,plane = size.x*size.z
        let lights = solid.indices.filter { solid[$0] && MaterialCategories.lights.contains(value.palette[Int(value.indices[$0])].name) }
        guard !lights.isEmpty,airCount > 0 else { return (lights.count,0) }
        var offsets: [SIMD3<Int>] = []
        for dy in -lightRadius...lightRadius { for dz in -lightRadius...lightRadius { for dx in -lightRadius...lightRadius where dx*dx+dy*dy+dz*dz <= lightRadius*lightRadius {
            offsets.append(SIMD3(dx,dy,dz))
        } } }
        var covered = [Bool](repeating: false,count: air.count),coveredCount = 0
        for light in lights {
            let x = light%size.x,z = light/size.x%size.z,y = light/plane
            for offset in offsets {
                let nx = x+offset.x,ny = y+offset.y,nz = z+offset.z
                guard nx >= 0,ny >= 0,nz >= 0,nx < size.x,ny < size.y,nz < size.z else { continue }
                let n = nx+nz*size.x+ny*plane
                if air[n] && !covered[n] { covered[n] = true; coveredCount += 1 }
            }
        }
        return (lights.count,rounded(Double(coveredCount)/Double(airCount),4))
    }
}

extension StructureAnalysisReport {
    var text: String {
        func python(_ value: Double) -> String { "\(value)" }
        func python(_ values: [Int]) -> String { "["+values.map(String.init).joined(separator: ", ")+"]" }
        func python(_ flag: Bool) -> String { flag ? "True" : "False" }
        let terrain = terrainProfile.map { "{'min_y': \($0.minY), 'max_y': \($0.maxY), 'span': \($0.span), 'block_count': \($0.blockCount), 'density_profile': '\($0.densityProfile)'}" } ?? "None"
        let environment = "{'water_material_fraction': \(python(environmentFit.waterMaterialFraction)), 'nether_material_fraction': \(python(environmentFit.netherMaterialFraction)), 'glass_fraction': \(python(environmentFit.glassFraction)), 'stone_family_fraction': \(python(environmentFit.stoneFamilyFraction)), 'has_own_ground': \(python(environmentFit.hasOwnGround)), 'cave_friendly_guess': \(python(environmentFit.caveFriendlyGuess))}"
        let families = "{"+materialFamilies.entries.map { "'\($0.name)': \(python($0.percent))" }.joined(separator: ", ")+"}"
        let doorText = "["+doors.map { "{'pos': \(python($0.pos)), 'block': '\($0.block)', 'facing': '\($0.facing)'}" }.joined(separator: ", ")+"]"
        let rows: [(String,String)] = [
            ("path",path),("size","(\(size.map(String.init).joined(separator: ", ")))"),("block_count","\(blockCount)"),("palette_size","\(paletteSize)"),
            ("density",python(density)),("components","\(components)"),("main_component_size","\(mainComponentSize)"),("debris_fraction",python(debrisFraction)),
            ("floating_fraction",python(floatingFraction)),("palette_entropy_bits",python(paletteEntropyBits)),("compression_ratio",python(compressionRatio)),
            ("mirror_symmetry_x",python(mirrorSymmetryX)),("mirror_symmetry_z",python(mirrorSymmetryZ)),("natural_terrain_fraction",python(naturalTerrainFraction)),
            ("bedrock_fraction",python(bedrockFraction)),("room_count","\(roomCount)"),("room_sizes",python(roomSizes)),("footprint_elongation",python(footprintElongation)),
            ("footprint_axis_deg",python(footprintAxisDeg)),("floor_count","\(floorCount)"),("vertical_profile",verticalProfile),("terrain_profile",terrain),
            ("environment_fit",environment),("material_families",families),("door_count","\(doorCount)"),("doors",doorText),
            ("light_source_count","\(lightSourceCount)"),("light_coverage",python(lightCoverage))
        ]
        var lines = ["summary               : \(summary)"]
        lines += rows.map { key,value in key.padding(toLength: max(22,key.count),withPad: " ",startingAt: 0)+": "+value }
        lines += warnings.isEmpty ? ["warnings: none"] : ["warnings:"]+warnings.map { "  - "+$0 }
        return lines.joined(separator: "\n")+"\n"
    }
}
