import Foundation
import WorldModel

package struct StructureEnvelope: Sendable {
    package static let envelopeRadius = 1.5
    package static let auraRadius = 1.0
    package static let cellLimit = 8_388_608
    package static let groundMarkers: Set<String> = [
        "minecraft:grass_block", "minecraft:dirt_path", "minecraft:coarse_dirt", "minecraft:farmland", "minecraft:podzol",
        "minecraft:mycelium", "minecraft:sand", "minecraft:red_sand", "minecraft:gravel", "minecraft:snow_block",
    ]

    package let size: SIMD3<Int>
    package let offset: SIMD3<Int>
    package let envelope: [Bool]
    package let aura: [Bool]
    package let cavern: [Bool]
    package let groundY: Int
    package let cavernRadius: Double

    package static func groundLevel(_ clipboard: BlockClipboard, check: @Sendable () throws -> Void = {}) throws -> Int? {
        try check()
        try clipboard.validate()
        let solid = try VoxelGrid(clipboard, check: check).solid
        guard solid.contains(true) else { return nil }
        return try baseLevel(clipboard, solid: solid, size: clipboard.size, margin: 0, check: check)
    }

    package static func compute(_ clipboard: BlockClipboard, check: @Sendable () throws -> Void = {}) throws -> StructureEnvelope? {
        try check()
        try clipboard.validate()
        let solid = try VoxelGrid(clipboard, check: check).solid
        guard solid.contains(true) else { return nil }
        let cavernRadius = max(auraRadius, try adaptiveCavernRadius(solid, size: clipboard.size, check: check))
        let margin = Int((envelopeRadius + cavernRadius).rounded(.up)) + 1
        let paddedSize = clipboard.size &+ margin * 2
        guard paddedSize.x <= cellLimit / paddedSize.z / paddedSize.y else {
            throw WorldError.invalid("Diagnostic volume layers exceed the memory limit; turn off Envelope, Aura and Cavern or select a smaller area")
        }
        let layerCellCount = paddedSize.x * paddedSize.z
        var paddedSolid = [Bool](repeating: false, count: paddedSize.x * paddedSize.y * paddedSize.z)
        for sourceIndex in solid.indices {
            if sourceIndex & 4095 == 0 { try check() }
            guard solid[sourceIndex] else { continue }
            let paddedPosition =
                SIMD3(sourceIndex % clipboard.size.x, sourceIndex / (clipboard.size.x * clipboard.size.z), sourceIndex / clipboard.size.x % clipboard.size.z)
                &+ margin
            paddedSolid[paddedPosition.x + paddedPosition.z * paddedSize.x + paddedPosition.y * layerCellCount] = true
        }
        let baseY = try baseLevel(clipboard, solid: paddedSolid, size: paddedSize, margin: margin, check: check)
        let groundHeights = try heightField(clipboard, size: paddedSize, margin: margin, check: check)
        let closed = zip(try VoxelMorphology.closed(paddedSolid, size: paddedSize, radius: envelopeRadius, check: check), paddedSolid).map { $0 || $1 }
        let envelope = zip(
            try VoxelMorphology.filledHoles(closed, size: paddedSize, check: check), try layeredHull(paddedSolid, size: paddedSize, check: check)
        ).map { $0 || $1 }
        let layers = try expandedLayers(envelope, size: paddedSize, cavernRadius: cavernRadius, check: check)
        let croppedSize = SIMD3(paddedSize.x, paddedSize.y - margin, paddedSize.z)
        let croppedLayerCellCount = croppedSize.x * croppedSize.z
        var cropped = (
            envelope: [Bool](repeating: false, count: croppedLayerCellCount * croppedSize.y),
            aura: [Bool](repeating: false, count: croppedLayerCellCount * croppedSize.y),
            cavern: [Bool](repeating: false, count: croppedLayerCellCount * croppedSize.y)
        )
        let groundCutoffs = (0..<layerCellCount).map { column in groundHeights.map { Int(Double($0[column]).rounded(.toNearestOrEven)) } ?? baseY }
        for y in margin..<paddedSize.y {
            for z in 0..<paddedSize.z {
                for x in 0..<paddedSize.x {
                    if x & 4095 == 0 { try check() }
                    let sourceIndex = x + z * paddedSize.x + y * layerCellCount
                    let croppedIndex = x + z * croppedSize.x + (y - margin) * croppedLayerCellCount
                    cropped.envelope[croppedIndex] = envelope[sourceIndex]
                    guard y >= groundCutoffs[x + z * paddedSize.x] else { continue }
                    cropped.aura[croppedIndex] = layers.aura[sourceIndex] && !envelope[sourceIndex]
                    cropped.cavern[croppedIndex] = layers.cavern[sourceIndex] && !layers.aura[sourceIndex]
                }
            }
        }
        return StructureEnvelope(
            size: croppedSize, offset: SIMD3(margin, 0, margin), envelope: cropped.envelope, aura: cropped.aura, cavern: cropped.cavern,
            groundY: baseY - margin, cavernRadius: cavernRadius)
    }

    private static func expandedLayers(
        _ envelope: [Bool], size: SIMD3<Int>, cavernRadius: Double,
        check: @Sendable () throws -> Void
    ) rethrows -> (aura: [Bool], cavern: [Bool]) {
        let distances = try VoxelMorphology.squaredDistances(to: envelope, size: size, check: check)
        let squaredAuraRadius = auraRadius * auraRadius
        let squaredCavernRadius = cavernRadius * cavernRadius
        return (distances.map { Double($0) <= squaredAuraRadius }, distances.map { Double($0) <= squaredCavernRadius })
    }

    package static func adaptiveCavernRadius(
        _ solid: [Bool], size: SIMD3<Int>, minimum: Double = 3, maximum: Double = 6.5, check: @Sendable () throws -> Void = {}
    ) rethrows -> Double {
        try check()
        let layerCellCount = size.x * size.z
        var heightCounts = [Int](repeating: 0, count: size.y)
        var occupiedColumns = [Bool](repeating: false, count: layerCellCount)
        var occupiedCount = 0
        var columnCount = 0
        for index in solid.indices {
            if index & 4095 == 0 { try check() }
            guard solid[index] else { continue }
            occupiedCount += 1
            heightCounts[index / layerCellCount] += 1
            let column = index % layerCellCount
            if !occupiedColumns[column] {
                occupiedColumns[column] = true
                columnCount += 1
            }
        }
        let trimmedHeight = max(1, quantile(heightCounts, total: occupiedCount, 0.95) - quantile(heightCounts, total: occupiedCount, 0.05) + 1)
        let equivalentRadius = (Double(columnCount) / Double.pi).squareRoot()
        let radius = 2.5 + 1.2 * log1p((equivalentRadius * trimmedHeight).squareRoot() / 6)
        return (min(maximum, max(minimum, radius)) * 2).rounded(.toNearestOrEven) / 2
    }

    package static func layeredHull(_ solid: [Bool], size: SIMD3<Int>, check: @Sendable () throws -> Void = {}) rethrows -> [Bool] {
        let layerCellCount = size.x * size.z
        let layerDimensions = SIMD3(size.x, 1, size.z)
        var result = [Bool](repeating: false, count: solid.count)
        for y in 0..<size.y {
            try check()
            let layerSolid = Array(solid[(y * layerCellCount)..<((y + 1) * layerCellCount)])
            guard layerSolid.contains(true) else { continue }
            let closed = zip(try VoxelMorphology.closed(layerSolid, size: layerDimensions, radius: envelopeRadius, check: check), layerSolid).map { $0 || $1 }
            for (layerIndex, filled) in try VoxelMorphology.filledHoles(closed, size: layerDimensions, axes: [0, 2], check: check).enumerated() {
                result[y * layerCellCount + layerIndex] = filled
            }
        }
        return result
    }

    package static func baseLevel(_ clipboard: BlockClipboard, solid: [Bool], size: SIMD3<Int>, margin: Int, check: @Sendable () throws -> Void = {}) rethrows
        -> Int
    {
        let groundLevels = try columnLevels(clipboard, top: true, check: check) { groundMarkers.contains($0.name) }
        let initialGroundY: Int
        if !groundLevels.isEmpty {
            initialGroundY = Int(median(groundLevels.values.map(Double.init)).rounded(.toNearestOrEven)) + margin
        } else {
            initialGroundY =
                Int(median(try columnLevels(clipboard, top: false, check: check) { !$0.isAir }.values.map(Double.init)).rounded(.toNearestOrEven)) - 1 + margin
        }
        let layerCellCount = size.x * size.z
        var footprint = Set<Int>()
        for index in solid.indices {
            if index & 4095 == 0 { try check() }
            guard solid[index] else { continue }
            footprint.insert(index % layerCellCount)
        }
        var adjustedGroundY = initialGroundY
        var hasGap = initialGroundY < 0
        for y in max(0, initialGroundY)..<min(size.y, initialGroundY + 16) {
            let coverage = Double((0..<layerCellCount).filter { solid[y * layerCellCount + $0] }.count) / Double(footprint.count)
            if coverage < 0.5 { hasGap = true } else if coverage >= 0.85 && hasGap { adjustedGroundY = y }
        }
        return adjustedGroundY
    }

    package static func heightField(
        _ clipboard: BlockClipboard, size: SIMD3<Int>, margin: Int, sigma: Double = 5, confidence: Double = 0.1, check: @Sendable () throws -> Void = {}
    ) rethrows -> [Float]? {
        let groundLevels = try columnLevels(clipboard, top: true, check: check) { groundMarkers.contains($0.name) }
        guard !groundLevels.isEmpty else { return nil }
        let width = size.x
        let depth = size.z
        var sampleWeights = [Float](repeating: 0, count: width * depth)
        var sampleHeights = sampleWeights
        for (column, y) in groundLevels {
            let columnIndex = column % clipboard.size.x + margin + (column / clipboard.size.x + margin) * width
            sampleWeights[columnIndex] = 1
            sampleHeights[columnIndex] = Float(y)
        }
        let smoothedWeights = try gaussian(sampleWeights, width: width, depth: depth, sigma: sigma, check: check)
        let weightedHeights = try gaussian(zip(sampleHeights, sampleWeights).map { $0 * $1 }, width: width, depth: depth, sigma: sigma, check: check)
        let nearestMarkers = try VoxelMorphology.nearestFeatures(sampleWeights.map { $0 > 0 }, size: SIMD3(width, 1, depth), check: check)
        return sampleWeights.indices.map { columnIndex in
            let smoothedHeight = weightedHeights[columnIndex] / max(smoothedWeights[columnIndex], Float(1e-6))
            let confidenceBlend = min(1, max(0, smoothedWeights[columnIndex] / Float(confidence)))
            return confidenceBlend * smoothedHeight + (1 - confidenceBlend) * sampleHeights[Int(nearestMarkers[columnIndex])] + Float(margin)
        }
    }

    private static func columnLevels(_ clipboard: BlockClipboard, top: Bool, check: @Sendable () throws -> Void, where accept: (BlockState) -> Bool) rethrows
        -> [Int: Int]
    {
        let layerCellCount = clipboard.size.x * clipboard.size.z
        var levels: [Int: Int] = [:]
        for (cellIndex, paletteIndex) in clipboard.indices.enumerated() {
            if cellIndex & 4095 == 0 { try check() }
            guard paletteIndex != BlockClipboard.omitted && accept(clipboard.palette[Int(paletteIndex)]) else { continue }
            let column = cellIndex % layerCellCount
            let y = cellIndex / layerCellCount
            if let currentHeight = levels[column], top ? currentHeight >= y : currentHeight <= y { continue }
            levels[column] = y
        }
        return levels
    }

    private static func gaussian(_ values: [Float], width: Int, depth: Int, sigma: Double, check: @Sendable () throws -> Void) rethrows -> [Float] {
        let radius = Int(4 * sigma + 0.5)
        var kernel = (-radius...radius).map { exp(-0.5 / (sigma * sigma) * Double($0 * $0)) }
        let kernelSum = kernel.reduce(0, +)
        kernel = kernel.map { $0 / kernelSum }
        func reflect(_ index: Int, _ length: Int) -> Int {
            let period = 2 * length
            let reflectedIndex = (index % period + period) % period
            return reflectedIndex < length ? reflectedIndex : period - 1 - reflectedIndex
        }
        func pass(_ input: [Float], _ sample: (Int, Int, Int) -> Int) throws -> [Float] {
            var output = input
            for z in 0..<depth {
                for x in 0..<width {
                    if x & 255 == 0 { try check() }
                    var weightedSum = kernel[radius] * Double(input[sample(x, z, 0)])
                    for offset in 1...radius {
                        weightedSum += (Double(input[sample(x, z, offset)]) + Double(input[sample(x, z, -offset)])) * kernel[radius + offset]
                    }
                    output[x + z * width] = Float(weightedSum)
                }
            }
            return output
        }
        let horizontalPass = try pass(values) { x, z, offset in reflect(x + offset, width) + z * width }
        return try pass(horizontalPass) { x, z, offset in x + reflect(z + offset, depth) * width }
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    private static func quantile(_ counts: [Int], total: Int, _ probability: Double) -> Double {
        let rank = probability * Double(max(0, total - 1))
        let lowerRank = Int(rank.rounded(.down))
        let fraction = rank - Double(lowerRank)
        var cumulativeCount = 0
        var lowerHeight: Int?
        for (height, heightCount) in counts.enumerated() where heightCount > 0 {
            cumulativeCount += heightCount
            if lowerHeight == nil, cumulativeCount > lowerRank { lowerHeight = height }
            if cumulativeCount > lowerRank + 1 {
                let lowerValue = Double(lowerHeight!)
                let upperValue = Double(height)
                return fraction >= 0.5 ? upperValue - (upperValue - lowerValue) * (1 - fraction) : lowerValue + (upperValue - lowerValue) * fraction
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
