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
    let runs: [(range: Range<Int>, hurt: Bool)]
    let depths: [Float]
    let batches: [(column: ColumnAddress, range: Range<Int>)]
}

final class BlendOrderCache: @unchecked Sendable {
    var eye: SIMD3<Float>?
    var count = 0
    var version = 0
    var latest = 0
    var slots: [Int] = []
    var depths: [Float] = []
}

struct BlendOrder: @unchecked Sendable {
    let cache = BlendOrderCache()
    let centers: [SIMD4<Float>]
    let sources: [UInt32]
    let geometry: any MTLBuffer
    let stride: Int
    let buffers: [any MTLBuffer]
    let motionCount: Int
    let stableOrder: [UInt32]
    let partitioned: Bool
    private static let radixThreshold = 128
    var byteCount: Int {
        centers.capacity * MemoryLayout<SIMD4<Float>>.stride + sources.capacity * 8 + stableOrder.capacity * 4
            + buffers.reduce(0) { $0 + max($1.length, $1.allocatedSize) }
    }

    static func bytes(count: Int, slots: Int, device: any MTLDevice, partitioned: Bool = false) -> Int {
        guard count > 0 else { return 0 }
        return count * ((count >= radixThreshold ? 28 : 24) + (partitioned ? 32 : 0))
            + slots * device.heapBufferSizeAndAlign(length: count * 4, options: .storageModeShared).size
    }

    static func prepare(
        centers: [SIMD4<Float>], sources: [UInt32], geometry: any MTLBuffer, stride: Int, slots: Int, device: any MTLDevice,
        motions: [EntityPartMotion] = [], partitioned: Bool = false, check: @Sendable () throws -> Void = {}
    ) throws -> Self? {
        guard !sources.isEmpty else { return nil }
        guard centers.count == sources.count, sources.count <= Int(UInt32.max), stride > 0, slots > 0,
            sources.allSatisfy({ Int($0) < geometry.length / stride })
        else { throw WorldError.invalid("Invalid transparent geometry indices") }
        let animated = centers.contains { $0.w.bitPattern >> 8 > 0 }
        for (index, p) in centers.enumerated() {
            if index & 4095 == 0 { try check() }
            guard p.x.isFinite, p.y.isFinite, p.z.isFinite, Int(p.w.bitPattern >> 8) <= motions.count else {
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
                return precedes(Int($0), Int($1), centers: centers, sources: sources, words: words, width: width, hurt: nil)
            }
        } else {
            stableOrder = []
        }
        try check()
        return Self(
            centers: centers, sources: sources, geometry: geometry, stride: stride, buffers: buffers, motionCount: animated ? motions.count : 0,
            stableOrder: stableOrder, partitioned: partitioned
        )
    }

    static func preview(
        _ vertices: [PreviewVertex], buffer: any MTLBuffer, slots: Int, device: any MTLDevice,
        motions: [EntityPartMotion] = [], partitioned: Bool = false, check: @Sendable () throws -> Void = {}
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
            let motion = RenderPreviewMotion(reference)
            centers.append(SIMD4(mean.x, mean.y, mean.z, Float(bitPattern: layer | motion << 8)))
        }
        return try prepare(
            centers: centers, sources: centers.indices.map { UInt32($0) }, geometry: buffer, stride: 6 * MemoryLayout<PreviewVertex>.stride,
            slots: slots, device: device, motions: motions, partitioned: partitioned, check: check)
    }

    func ordered(
        slot: Int, origin: SIMD3<Float>, camera: CameraFrame, visible: ((Int) -> Bool)? = nil, hurt: Range<Int>? = nil,
        transforms: UnsafeBufferPointer<EntityPartTransform>? = nil, reuse: Bool = false,
        column: ColumnAddress = .init(x: 0, z: 0), columns: BlendColumnOrder? = nil
    ) -> BlendDraw? {
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let parallel = camera.flags & RenderOrthographicProjection != 0
        let reusable =
            reuse && !parallel && visible == nil && hurt == nil && transforms == nil && motionCount == 0
            && camera.previewRotation.z == 1 && camera.previewRotation.w == 0
        if reusable, let eye = cache.eye, cache.slots.count == buffers.count,
            simd_distance(eye, origin) <= max(1, simd_length(SIMD2(origin.x + 8, origin.z + 8)) / 16)
        {
            let buffer = buffers[slot]
            if cache.slots[slot] != cache.version {
                memcpy(buffer.contents(), buffers[cache.latest].contents(), cache.count * 4)
                cache.slots[slot] = cache.version
            }
            return BlendDraw(
                buffer: buffer, count: cache.count,
                cpuMilliseconds: Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000, runs: [(0..<cache.count, false)],
                depths: cache.depths, batches: [(column, 0..<cache.count)])
        }
        var selected =
            stableOrder.isEmpty
            ? sources.indices.compactMap { visible?(Int(sources[$0])) == false ? nil : UInt32($0) }
            : stableOrder.filter { visible?(Int(sources[Int($0)])) != false }
        guard !selected.isEmpty else { return nil }
        var depths = [Float](repeating: 0, count: centers.count)
        var addresses: [ColumnAddress] = []
        if partitioned, columns != nil { addresses = Array(repeating: column, count: centers.count) }
        for entry in selected {
            let index = Int(entry)
            let center = centers[index]
            let motion = Int(center.w.bitPattern >> 8)
            var point = SIMD4(center.x, center.y, center.z, 0)
            if motion > 0, camera.flags & RenderEntityAnimation != 0 {
                guard let transforms, transforms.indices.contains(motion - 1) else { return nil }
                point = SIMD4(transforms[motion - 1].point(SIMD3(point.x, point.y, point.z)), 1)
            }
            var relative = SIMD3(point.x, point.y, point.z) + origin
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
        let words = geometry.contents().assumingMemoryBound(to: UInt32.self)
        let width = stride / 4
        if !stableOrder.isEmpty, depths.allSatisfy(\.isFinite) {
            radix(&selected, depths: depths, hurt: hurt)
        } else {
            if !stableOrder.isEmpty { selected.sort() }
            selected.sort { a, b in
                let i = Int(a)
                let j = Int(b)
                if depths[i] != depths[j] { return depths[i] > depths[j] }
                return Self.precedes(i, j, centers: centers, sources: sources, words: words, width: width, hurt: hurt)
            }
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
        let buffer = buffers[slot]
        let output = buffer.contents().assumingMemoryBound(to: UInt32.self)
        var runs: [(range: Range<Int>, hurt: Bool)] = []
        var first = 0
        var wasHurt = hurt?.contains(Int(sources[Int(selected[0])])) == true
        var sortedDepths: [Float] = []
        sortedDepths.reserveCapacity(selected.count)
        for (index, entry) in selected.enumerated() {
            let source = sources[Int(entry)]
            let isHurt = hurt?.contains(Int(source)) == true
            output[index] = source
            sortedDepths.append(depths[Int(entry)])
            if isHurt != wasHurt {
                runs.append((first..<index, wasHurt))
                first = index
                wasHurt = isHurt
            }
        }
        runs.append((first..<selected.count, wasHurt))
        if reusable {
            if cache.slots.count != buffers.count { cache.slots = Array(repeating: -1, count: buffers.count) }
            cache.version &+= 1
            cache.slots[slot] = cache.version
            cache.latest = slot
            cache.eye = origin
            cache.count = selected.count
            cache.depths = sortedDepths
        }
        return BlendDraw(
            buffer: buffer, count: selected.count,
            cpuMilliseconds: Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000, runs: runs,
            depths: sortedDepths, batches: batches)
    }

    @inline(__always) private static func precedes(
        _ i: Int, _ j: Int, centers: [SIMD4<Float>], sources: [UInt32], words: UnsafePointer<UInt32>, width: Int, hurt: Range<Int>?
    ) -> Bool {
        let p = centers[i]
        let q = centers[j]
        let firstLayer = p.w.bitPattern & 255
        let secondLayer = q.w.bitPattern & 255
        if firstLayer != secondLayer { return firstLayer < secondLayer }
        let firstHurt = hurt?.contains(Int(sources[i])) == true
        let secondHurt = hurt?.contains(Int(sources[j])) == true
        if firstHurt != secondHurt { return !firstHurt }
        for axis in 0..<3 where p[axis] != q[axis] { return p[axis] < q[axis] }
        for word in 0..<width {
            let first = words[Int(sources[i]) * width + word]
            let second = words[Int(sources[j]) * width + word]
            if first != second { return first < second }
        }
        return sources[i] < sources[j]
    }

    private func radix(_ selected: inout [UInt32], depths: [Float], hurt: Range<Int>?) {
        var keyed = selected.map { entry -> UInt64 in
            let depth = depths[Int(entry)]
            let bits = depth == 0 ? UInt32(0) : depth.bitPattern
            let signMask: UInt32 = 0x8000_0000
            let ascendingDepthKey = bits & signMask == 0 ? bits ^ signMask : ~bits
            let descendingDepthKey = ~ascendingDepthKey
            return UInt64(descendingDepthKey) << 32 | UInt64(entry)
        }
        var scratch = [UInt64](repeating: 0, count: keyed.count)
        if let hurt {
            var first = 0
            func source(_ entry: UInt64) -> Int { Int(sources[Int(UInt32(truncatingIfNeeded: entry))]) }
            while first < keyed.count {
                let layer = centers[Int(UInt32(truncatingIfNeeded: keyed[first]))].w.bitPattern & 255
                var end = first + 1
                var destination = first
                while end < keyed.count, centers[Int(UInt32(truncatingIfNeeded: keyed[end]))].w.bitPattern & 255 == layer { end += 1 }
                for index in first..<end where !hurt.contains(source(keyed[index])) {
                    scratch[destination] = keyed[index]
                    destination += 1
                }
                for index in first..<end where hurt.contains(source(keyed[index])) {
                    scratch[destination] = keyed[index]
                    destination += 1
                }
                first = end
            }
            swap(&keyed, &scratch)
        }
        let bitsPerPass = selected.count < 4096 ? 8 : 11
        let bucketCount = 1 << bitsPerPass
        let mask = UInt64(bucketCount - 1)
        for shift in Swift.stride(from: 32, to: 64, by: bitsPerPass) {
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
