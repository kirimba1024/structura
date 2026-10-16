import WorldModel
import Foundation

package struct StructureEnvelope: Sendable {
    package static let envelopeRadius = 1.5
    package static let auraRadius = 1.0
    package static let cellLimit = 8_388_608
    package static let groundMarkers: Set<String> = ["minecraft:grass_block","minecraft:dirt_path","minecraft:coarse_dirt","minecraft:farmland","minecraft:podzol",
                                             "minecraft:mycelium","minecraft:sand","minecraft:red_sand","minecraft:gravel","minecraft:snow_block"]

    package let size: SIMD3<Int>
    package let offset: SIMD3<Int>
    package let envelope: [Bool]
    package let aura: [Bool]
    package let cavern: [Bool]
    package let groundY: Int
    package let cavernRadius: Double

    package static func groundLevel(_ value: BlockClipboard,check: @Sendable () throws -> Void = {}) throws -> Int? {
        try check()
        try value.validate()
        let solid = try VoxelGrid(value,check: check).solid
        guard solid.contains(true) else { return nil }
        return try baseLevel(value,solid: solid,size: value.size,margin: 0,check: check)
    }

    package static func compute(_ value: BlockClipboard,check: @Sendable () throws -> Void = {}) throws -> StructureEnvelope? {
        try check()
        try value.validate()
        let solid = try VoxelGrid(value,check: check).solid
        guard solid.contains(true) else { return nil }
        let cavernRadius = max(auraRadius,try adaptiveCavernRadius(solid,size: value.size,check: check))
        let margin = Int((envelopeRadius+cavernRadius).rounded(.up))+1
        let padded = value.size &+ margin*2
        guard padded.x <= cellLimit/padded.z/padded.y else {
            throw WorldError.invalid("Diagnostic volume layers exceed the memory limit; turn off Envelope, Aura and Cavern or select a smaller area")
        }
        let plane = padded.x*padded.z
        var grid = [Bool](repeating: false,count: padded.x*padded.y*padded.z)
        for i in solid.indices {
            if i & 4095 == 0 { try check() }
            guard solid[i] else { continue }
            let p = SIMD3(i%value.size.x,i/(value.size.x*value.size.z),i/value.size.x%value.size.z) &+ margin
            grid[p.x+p.z*padded.x+p.y*plane] = true
        }
        let baseY = try baseLevel(value,solid: grid,size: padded,margin: margin,check: check)
        let ground = try heightField(value,size: padded,margin: margin,check: check)
        let closed = zip(try VoxelMorphology.closed(grid,size: padded,radius: envelopeRadius,check: check),grid).map { $0 || $1 }
        let envelope = zip(try VoxelMorphology.filledHoles(closed,size: padded,check: check),try layeredHull(grid,size: padded,check: check)).map { $0 || $1 }
        let layers = try expandedLayers(envelope,size: padded,cavernRadius: cavernRadius,check: check)
        let top = SIMD3(padded.x,padded.y-margin,padded.z),topPlane = top.x*top.z
        var cropped = (envelope: [Bool](repeating: false,count: topPlane*top.y),aura: [Bool](repeating: false,count: topPlane*top.y),cavern: [Bool](repeating: false,count: topPlane*top.y))
        let cutoffs = (0..<plane).map { column in ground.map { Int(Double($0[column]).rounded(.toNearestOrEven)) } ?? baseY }
        for y in margin..<padded.y { for z in 0..<padded.z { for x in 0..<padded.x {
            if x & 4095 == 0 { try check() }
            let i = x+z*padded.x+y*plane,o = x+z*top.x+(y-margin)*topPlane
            cropped.envelope[o] = envelope[i]
            guard y >= cutoffs[x+z*padded.x] else { continue }
            cropped.aura[o] = layers.aura[i] && !envelope[i]
            cropped.cavern[o] = layers.cavern[i] && !layers.aura[i]
        } } }
        return StructureEnvelope(size: top,offset: SIMD3(margin,0,margin),envelope: cropped.envelope,aura: cropped.aura,cavern: cropped.cavern,
                                 groundY: baseY-margin,cavernRadius: cavernRadius)
    }

    private static func expandedLayers(_ envelope: [Bool],size: SIMD3<Int>,cavernRadius: Double,
                                      check: @Sendable () throws -> Void) rethrows -> (aura: [Bool],cavern: [Bool]) {
        let distances = try VoxelMorphology.squaredDistances(to: envelope,size: size,check: check)
        let inner = auraRadius*auraRadius,outer = cavernRadius*cavernRadius
        return (distances.map { Double($0) <= inner },distances.map { Double($0) <= outer })
    }

    package static func adaptiveCavernRadius(_ solid: [Bool],size: SIMD3<Int>,minimum: Double = 3,maximum: Double = 6.5,check: @Sendable () throws -> Void = {}) rethrows -> Double {
        try check()
        let plane = size.x*size.z
        var heights = [Int](repeating: 0,count: size.y),footprint = [Bool](repeating: false,count: plane),occupied = 0,columns = 0
        for i in solid.indices {
            if i & 4095 == 0 { try check() }
            guard solid[i] else { continue }
            occupied += 1; heights[i/plane] += 1
            let column = i%plane
            if !footprint[column] { footprint[column] = true; columns += 1 }
        }
        let height = max(1,quantile(heights,total: occupied,0.95)-quantile(heights,total: occupied,0.05)+1)
        let equivalentRadius = (Double(columns)/Double.pi).squareRoot()
        let radius = 2.5+1.2*log1p((equivalentRadius*height).squareRoot()/6)
        return (min(maximum,max(minimum,radius))*2).rounded(.toNearestOrEven)/2
    }

    package static func layeredHull(_ solid: [Bool],size: SIMD3<Int>,check: @Sendable () throws -> Void = {}) rethrows -> [Bool] {
        let plane = size.x*size.z,layerSize = SIMD3(size.x,1,size.z)
        var result = [Bool](repeating: false,count: solid.count)
        for y in 0..<size.y {
            try check()
            let layer = Array(solid[(y*plane)..<((y+1)*plane)])
            guard layer.contains(true) else { continue }
            let closed = zip(try VoxelMorphology.closed(layer,size: layerSize,radius: envelopeRadius,check: check),layer).map { $0 || $1 }
            for (i,filled) in try VoxelMorphology.filledHoles(closed,size: layerSize,axes: [0,2],check: check).enumerated() { result[y*plane+i] = filled }
        }
        return result
    }

    package static func baseLevel(_ value: BlockClipboard,solid: [Bool],size: SIMD3<Int>,margin: Int,check: @Sendable () throws -> Void = {}) rethrows -> Int {
        let markers = try columnLevels(value,top: true,check: check) { groundMarkers.contains($0.name) }
        let base: Int
        if !markers.isEmpty { base = Int(median(markers.values.map(Double.init)).rounded(.toNearestOrEven))+margin }
        else { base = Int(median(try columnLevels(value,top: false,check: check) { !$0.isAir }.values.map(Double.init)).rounded(.toNearestOrEven))-1+margin }
        let plane = size.x*size.z
        var footprint = Set<Int>()
        for i in solid.indices {
            if i & 4095 == 0 { try check() }
            guard solid[i] else { continue }
            footprint.insert(i%plane)
        }
        var extended = base,dipped = base < 0
        for y in max(0,base)..<min(size.y,base+16) {
            let coverage = Double((0..<plane).filter { solid[y*plane+$0] }.count)/Double(footprint.count)
            if coverage < 0.5 { dipped = true } else if coverage >= 0.85 && dipped { extended = y }
        }
        return extended
    }

    package static func heightField(_ value: BlockClipboard,size: SIMD3<Int>,margin: Int,sigma: Double = 5,confidence: Double = 0.1,check: @Sendable () throws -> Void = {}) rethrows -> [Float]? {
        let markers = try columnLevels(value,top: true,check: check) { groundMarkers.contains($0.name) }
        guard !markers.isEmpty else { return nil }
        let width = size.x,depth = size.z
        var known = [Float](repeating: 0,count: width*depth),height = known
        for (column,y) in markers {
            let i = column%value.size.x+margin+(column/value.size.x+margin)*width
            known[i] = 1; height[i] = Float(y)
        }
        let weight = try gaussian(known,width: width,depth: depth,sigma: sigma,check: check)
        let weighted = try gaussian(zip(height,known).map { $0*$1 },width: width,depth: depth,sigma: sigma,check: check)
        let nearest = try VoxelMorphology.nearestFeatures(known.map { $0 > 0 },size: SIMD3(width,1,depth),check: check)
        return known.indices.map { i in
            let smoothed = weighted[i]/max(weight[i],Float(1e-6)),blend = min(1,max(0,weight[i]/Float(confidence)))
            return blend*smoothed+(1-blend)*height[Int(nearest[i])]+Float(margin)
        }
    }

    private static func columnLevels(_ value: BlockClipboard,top: Bool,check: @Sendable () throws -> Void,where accept: (BlockState) -> Bool) rethrows -> [Int: Int] {
        let plane = value.size.x*value.size.z
        var levels: [Int: Int] = [:]
        for (i,index) in value.indices.enumerated() {
            if i & 4095 == 0 { try check() }
            guard index != BlockClipboard.omitted && accept(value.palette[Int(index)]) else { continue }
            let column = i%plane,y = i/plane
            if let current = levels[column],top ? current >= y : current <= y { continue }
            levels[column] = y
        }
        return levels
    }

    private static func gaussian(_ values: [Float],width: Int,depth: Int,sigma: Double,check: @Sendable () throws -> Void) rethrows -> [Float] {
        let radius = Int(4*sigma+0.5)
        var kernel = (-radius...radius).map { exp(-0.5/(sigma*sigma)*Double($0*$0)) }
        let total = kernel.reduce(0,+); kernel = kernel.map { $0/total }
        func reflect(_ i: Int,_ n: Int) -> Int {
            let period = 2*n,j = (i%period+period)%period
            return j < n ? j : period-1-j
        }
        func pass(_ input: [Float],_ sample: (Int,Int,Int) -> Int) throws -> [Float] {
            var output = input
            for z in 0..<depth { for x in 0..<width {
                if x & 255 == 0 { try check() }
                var sum = kernel[radius]*Double(input[sample(x,z,0)])
                for offset in 1...radius { sum += (Double(input[sample(x,z,offset)])+Double(input[sample(x,z,-offset)]))*kernel[radius+offset] }
                output[x+z*width] = Float(sum)
            } }
            return output
        }
        let rows = try pass(values) { x,z,offset in reflect(x+offset,width)+z*width }
        return try pass(rows) { x,z,offset in x+reflect(z+offset,depth)*width }
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted(),middle = sorted.count/2
        return sorted.count%2 == 1 ? sorted[middle] : (sorted[middle-1]+sorted[middle])/2
    }

    private static func quantile(_ counts: [Int],total: Int,_ q: Double) -> Double {
        let position = q*Double(max(0,total-1)),lower = Int(position.rounded(.down)),fraction = position-Double(lower)
        var cumulative = 0,lowerHeight: Int?
        for (height,count) in counts.enumerated() where count > 0 {
            cumulative += count
            if lowerHeight == nil,cumulative > lower { lowerHeight = height }
            if cumulative > lower+1 {
                let a = Double(lowerHeight!),b = Double(height)
                return fraction >= 0.5 ? b-(b-a)*(1-fraction) : a+(b-a)*fraction
            }
        }
        return Double(lowerHeight ?? 0)
    }
    package init(size: SIMD3<Int>, offset: SIMD3<Int>, envelope: [Bool], aura: [Bool], cavern: [Bool], groundY: Int, cavernRadius: Double) {
        self.size = size
        self.offset = offset
        self.envelope = envelope
        self.aura = aura
        self.cavern = cavern
        self.groundY = groundY
        self.cavernRadius = cavernRadius
    }
}
