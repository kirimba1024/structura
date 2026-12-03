import Darwin
import Foundation
import Meshing
import Metal
import RenderStyle
import WorldModel
import simd

struct BlendDraw {
    let buffer: any MTLBuffer
    let count: Int
    let cpuMilliseconds: Double
    let depths: [Float]
    let batches: [(column: ColumnAddress, range: Range<Int>)]
}

final class BlendOrderCache: @unchecked Sendable {
    var eye: SIMD3<Float>?
    var movementRadius: Double = 0
    var count = 0
    var version = 0
    var latest = 0
    var slots: [Int] = []
    var depths: [Float] = []
}

struct BlendOrder: @unchecked Sendable {
    enum Reuse: Equatable { case none, terrain, stationary }

    let cache = BlendOrderCache()
    let centers: [SIMD4<Float>]
    let sources: [UInt32]
    let geometry: any MTLBuffer
    let stride: Int
    let buffers: [any MTLBuffer]
    let stableOrder: [UInt32]
    let partitioned: Bool
    var faceOrigins: [SIMD4<Int32>] = []
    var sequentialSources = false
    private static let radixThreshold = 128
    var byteCount: Int {
        centers.capacity * MemoryLayout<SIMD4<Float>>.stride + sources.capacity * 8 + stableOrder.capacity * 4
            + buffers.reduce(0) { $0 + max($1.length, $1.allocatedSize) }
            + faceOrigins.capacity * MemoryLayout<SIMD4<Int32>>.stride
    }

    static func bytes(count: Int, slots: Int, device: any MTLDevice, partitioned: Bool = false) -> Int {
        guard count > 0 else { return 0 }
        return count * ((count >= radixThreshold ? 28 : 24) + (partitioned ? 32 : 0))
            + slots * device.heapBufferSizeAndAlign(length: count * 4, options: .storageModeShared).size
    }

    static func prepare(
        centers: [SIMD4<Float>], sources: [UInt32], geometry: any MTLBuffer, stride: Int, slots: Int, device: any MTLDevice,
        billboards: [EntityBillboard] = [], partitioned: Bool = false, faceOrigins: [SIMD4<Int32>] = [], check: @Sendable () throws -> Void = {}
    ) throws -> Self? {
        guard !sources.isEmpty else { return nil }
        guard centers.count == sources.count, faceOrigins.isEmpty || faceOrigins.count == centers.count,
            sources.count <= Int(UInt32.max), stride > 0, slots > 0,
            sources.allSatisfy({ Int($0) < geometry.length / stride })
        else { throw WorldError.invalid("Invalid transparent geometry indices") }
        for (index, p) in centers.enumerated() {
            if index & 4095 == 0 { try check() }
            guard p.x.isFinite, p.y.isFinite, p.z.isFinite, Int(p.w.bitPattern >> 8) <= billboards.count else {
                throw WorldError.invalid("Invalid transparent geometry centers")
            }
        }
        let buffers = try (0..<slots).map { _ -> any MTLBuffer in
            try check()
            guard let buffer = device.makeBuffer(length: sources.count * 4, options: .storageModeShared) else {
                throw WorldError.invalid("Unable to allocate transparency order")
            }
            return buffer
        }
        let words = geometry.contents().assumingMemoryBound(to: UInt32.self)
        let width = stride / 4
        let stableOrder: [UInt32]
        if sources.count >= radixThreshold {
            var comparisons = 0
            stableOrder = try sources.indices.map(UInt32.init).sorted {
                if comparisons & 4095 == 0 { try check() }
                comparisons += 1
                return precedes(Int($0), Int($1), centers: centers, sources: sources, words: words, width: width)
            }
        } else {
            stableOrder = []
        }
        try check()
        return Self(
            centers: centers, sources: sources, geometry: geometry, stride: stride, buffers: buffers, stableOrder: stableOrder, partitioned: partitioned,
            faceOrigins: faceOrigins, sequentialSources: billboards.isEmpty && sources.indices.allSatisfy { Int(sources[$0]) == $0 }
        )
    }

    static func preview(
        _ vertices: [PreviewVertex], buffer: any MTLBuffer, slots: Int, device: any MTLDevice,
        billboards: [EntityBillboard] = [], partitioned: Bool = false, faceOrigins: [SIMD4<Int32>] = [], check: @Sendable () throws -> Void = {}
    ) throws -> Self? {
        guard vertices.count % 6 == 0 else { throw WorldError.invalid("Invalid transparent preview faces") }
        var centers: [SIMD4<Float>] = []
        centers.reserveCapacity(vertices.count / 6)
        for index in Swift.stride(from: 0, to: vertices.count, by: 6) {
            if index & 4095 == 0 { try check() }
            let mean = (vertices[index].position + vertices[index + 1].position + vertices[index + 2].position + vertices[index + 5].position) / 4
            guard let flags = UInt32(exactly: vertices[index].position.w), let reference = UInt32(exactly: vertices[index].texture.w) else {
                throw WorldError.invalid("Invalid transparent preview metadata")
            }
            let layer = flags >> RenderPreviewLayerShift & 255
            let billboard = RenderPreviewBillboard(reference)
            centers.append(SIMD4(mean.x, mean.y, mean.z, Float(bitPattern: layer | billboard << 8)))
        }
        return try prepare(
            centers: centers, sources: centers.indices.map { UInt32($0) }, geometry: buffer, stride: 6 * MemoryLayout<PreviewVertex>.stride,
            slots: slots, device: device, billboards: billboards, partitioned: partitioned, faceOrigins: faceOrigins, check: check)
    }

    func ordered(
        slot: Int, origin: SIMD3<Float>, camera: CameraFrame, visible: ((Int) -> Bool)? = nil,
        transforms: UnsafeBufferPointer<EntityPartTransform>? = nil, reuse: Reuse = .none,
        column: ColumnAddress = .init(x: 0, z: 0), columns: BlendColumnOrder? = nil, space: RenderPreviewSpace? = nil
    ) -> BlendDraw? {
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let parallel = camera.flags & RenderOrthographicProjection != 0
        let reusable =
            reuse != .none && !parallel && visible == nil && transforms == nil && space == nil && faceOrigins.isEmpty
            && camera.previewRotation.z == 1 && camera.previewRotation.w == 0
        if reusable, let eye = cache.eye, cache.slots.count == buffers.count,
            eye == origin || (reuse == .terrain && Self.movement(from: eye, to: origin) < cache.movementRadius)
        {
            let buffer = buffers[slot]
            if cache.slots[slot] != cache.version {
                memcpy(buffer.contents(), buffers[cache.latest].contents(), cache.count * 4)
                cache.slots[slot] = cache.version
            }
            return BlendDraw(
                buffer: buffer, count: cache.count,
                cpuMilliseconds: Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000,
                depths: cache.depths, batches: [(column, 0..<cache.count)])
        }
        var selected =
            stableOrder.isEmpty
            ? sources.indices.compactMap { visible?(Int(sources[$0])) == false ? nil : UInt32($0) }
            : visible.map { visible in stableOrder.filter { visible(Int(sources[Int($0)])) } } ?? stableOrder
        guard !selected.isEmpty else { return nil }
        var depths = [Float](repeating: 0, count: centers.count)
        var addresses: [ColumnAddress] = []
        if partitioned, columns != nil { addresses = Array(repeating: column, count: centers.count) }
        let simple = reusable && sequentialSources && !partitioned
        if simple {
            for index in centers.indices {
                let point = centers[index]
                depths[index] = simd_length_squared(SIMD3(point.x, point.y, point.z) + origin)
            }
        } else {
            for entry in selected {
                let index = Int(entry)
                let center = centers[index]
                let billboard = Int(center.w.bitPattern >> 8)
                var point = SIMD3(center.x, center.y, center.z)
                if billboard > 0 {
                    guard let transforms, transforms.indices.contains(billboard - 1) else { return nil }
                    point = transforms[billboard - 1].point(point)
                }
                let translation = space.map { RenderPreviewTranslation($0, faceOrigins.isEmpty ? .zero : faceOrigins[index]) }
                var relative = point + (translation.map { SIMD3($0.x, $0.y, $0.z) } ?? origin)
                if camera.previewRotation.z != 1 || camera.previewRotation.w != 0 {
                    let x = relative.x - camera.previewRotation.x
                    let z = relative.z - camera.previewRotation.y
                    relative.x = camera.previewRotation.x + x * camera.previewRotation.z + z * camera.previewRotation.w
                    relative.z = camera.previewRotation.y - x * camera.previewRotation.w + z * camera.previewRotation.z
                }
                depths[index] = parallel ? simd_dot(relative, SIMD3(camera.forward.x, camera.forward.y, camera.forward.z)) : simd_length_squared(relative)
                if let columns, !addresses.isEmpty {
                    addresses[index] = ColumnAddress(
                        x: Int(floor((Double(relative.x) + columns.eye.x) / 16)), z: Int(floor((Double(relative.z) + columns.eye.z) / 16)))
                }
            }
        }
        let words = geometry.contents().assumingMemoryBound(to: UInt32.self)
        let width = stride / 4
        func precedes(_ a: UInt32, _ b: UInt32) -> Bool {
            let i = Int(a)
            let j = Int(b)
            if depths[i] != depths[j] { return depths[i] > depths[j] }
            return Self.precedes(i, j, centers: centers, sources: sources, words: words, width: width)
        }
        let canRepair = simple && reuse == .terrain && cache.eye != nil && cache.count == selected.count
        let finite = (canRepair || !stableOrder.isEmpty) && depths.allSatisfy(\.isFinite)
        if finite, canRepair,
            let adjusted = repairTerrainOrder(precedes: precedes)
        {
            selected = adjusted
        } else if finite, !stableOrder.isEmpty {
            radix(&selected, depths: depths)
        } else {
            if !stableOrder.isEmpty { selected.sort() }
            selected.sort(by: precedes)
        }
        var batches: [(column: ColumnAddress, range: Range<Int>)] = []
        if let columns, !addresses.isEmpty {
            var grouped: [ColumnAddress: [UInt32]] = [:]
            for entry in selected { grouped[addresses[Int(entry)], default: []].append(entry) }
            selected.removeAll(keepingCapacity: true)
            for address in grouped.keys.sorted(by: columns.precedes) {
                let first = selected.count
                selected.append(contentsOf: grouped[address]!)
                batches.append((address, first..<selected.count))
            }
        } else {
            batches = [(column, 0..<selected.count)]
        }
        if !reusable { cache.eye = nil }
        let buffer = buffers[slot]
        let output = buffer.contents().assumingMemoryBound(to: UInt32.self)
        var sortedDepths: [Float] = []
        sortedDepths.reserveCapacity(selected.count)
        for (index, entry) in selected.enumerated() {
            let source = sources[Int(entry)]
            output[index] = source
            sortedDepths.append(depths[Int(entry)])
        }
        if reusable {
            if cache.slots.count != buffers.count { cache.slots = Array(repeating: -1, count: buffers.count) }
            cache.version &+= 1
            cache.slots[slot] = cache.version
            cache.latest = slot
            cache.eye = origin
            cache.count = selected.count
            cache.depths = sortedDepths
            cache.movementRadius = reuse == .terrain && !partitioned ? movementRadius(selected, sortedDepths) : 0
        }
        return BlendDraw(
            buffer: buffer, count: selected.count,
            cpuMilliseconds: Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000,
            depths: sortedDepths, batches: batches)
    }

    private func repairTerrainOrder(precedes: (UInt32, UInt32) -> Bool) -> [UInt32]? {
        let source = buffers[cache.latest].contents().assumingMemoryBound(to: UInt32.self)
        var indices = Array(UnsafeBufferPointer(start: source, count: cache.count))
        var remaining = indices.count
        for i in 1..<indices.count {
            let entry = indices[i]
            var j = i
            while j > 0, precedes(entry, indices[j - 1]) {
                guard remaining > 0 else { return nil }
                remaining -= 1
                indices[j] = indices[j - 1]
                j -= 1
            }
            indices[j] = entry
        }
        return indices
    }

    private static func movement(from eye: SIMD3<Float>, to origin: SIMD3<Float>) -> Double {
        simd_reduce_max(simd_abs(SIMD3<Double>(eye) - SIMD3<Double>(origin)))
    }

    private func movementRadius(_ order: [UInt32], _ depths: [Float]) -> Double {
        guard let maximum = depths.first, maximum.isFinite, maximum >= 0 else { return 0 }
        let limit = 4.0
        let extent = sqrt(2 * Double(maximum)) + limit
        let rounding = 64 * Double(Float.ulpOfOne) * extent * extent
        var radius = limit
        for index in 1..<order.count {
            let a = centers[Int(order[index - 1])]
            let b = centers[Int(order[index])]
            if a.x == b.x && a.y == b.y && a.z == b.z { continue }
            let gap = Double(depths[index - 1]) - Double(depths[index]) - rounding
            guard gap > 0 else { return 0 }
            let separation = abs(Double(a.x) - Double(b.x)) + abs(Double(a.y) - Double(b.y)) + abs(Double(a.z) - Double(b.z))
            radius = min(radius, gap / (4 * separation))
        }
        return radius
    }

    @inline(__always) private static func precedes(
        _ i: Int, _ j: Int, centers: [SIMD4<Float>], sources: [UInt32], words: UnsafePointer<UInt32>, width: Int
    ) -> Bool {
        let p = centers[i]
        let q = centers[j]
        let firstLayer = p.w.bitPattern & 255
        let secondLayer = q.w.bitPattern & 255
        if firstLayer != secondLayer { return firstLayer < secondLayer }
        for axis in 0..<3 where p[axis] != q[axis] { return p[axis] < q[axis] }
        for word in 0..<width {
            let first = words[Int(sources[i]) * width + word]
            let second = words[Int(sources[j]) * width + word]
            if first != second { return first < second }
        }
        return sources[i] < sources[j]
    }

    private func radix(_ selected: inout [UInt32], depths: [Float]) {
        func key(_ depth: Float) -> UInt32 {
            let bits = depth == 0 ? UInt32(0) : depth.bitPattern
            let signMask: UInt32 = 0x8000_0000
            return ~(bits & signMask == 0 ? bits ^ signMask : ~bits)
        }
        let first = key(depths[Int(selected[0])])
        var variation: UInt32 = 0
        var keyed = selected.map { entry -> UInt64 in
            let descendingDepthKey = key(depths[Int(entry)])
            variation |= descendingDepthKey ^ first
            return UInt64(descendingDepthKey) << 32 | UInt64(entry)
        }
        guard variation != 0 else { return }
        var scratch = [UInt64](repeating: 0, count: keyed.count)
        let bitsPerPass = selected.count < 4096 ? 8 : 11
        let bucketCount = 1 << bitsPerPass
        let mask = UInt64(bucketCount - 1)
        for bits in Swift.stride(from: 0, to: 32, by: bitsPerPass) where UInt64(variation >> bits) & mask != 0 {
            let shift = 32 + bits
            var offsets = [Int](repeating: 0, count: bucketCount)
            for entry in keyed { offsets[Int(entry >> shift & mask)] += 1 }
            var total = 0
            for index in offsets.indices {
                let count = offsets[index]
                offsets[index] = total
                total += count
            }
            for entry in keyed {
                let bucket = Int(entry >> shift & mask)
                scratch[offsets[bucket]] = entry
                offsets[bucket] += 1
            }
            swap(&keyed, &scratch)
        }
        for index in selected.indices { selected[index] = UInt32(truncatingIfNeeded: keyed[index]) }
    }
}
