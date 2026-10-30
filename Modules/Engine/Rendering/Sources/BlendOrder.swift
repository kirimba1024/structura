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
    let depth: Double
    let cpuMilliseconds: Double
    let runs: [(range: Range<Int>,hurt: Bool)]
}

struct BlendOrder: @unchecked Sendable {
    let centers: [SIMD4<Float>]
    let sources: [UInt32]
    let geometry: any MTLBuffer
    let stride: Int
    let buffers: [any MTLBuffer]
    let motions: [EntityPartMotion]
    var byteCount: Int { centers.capacity*MemoryLayout<SIMD4<Float>>.stride+sources.capacity*4+buffers.reduce(0) { $0+max($1.length,$1.allocatedSize) }+motions.capacity*MemoryLayout<EntityPartMotion>.stride }

    static func bytes(count: Int,slots: Int,motions: Int = 0,device: any MTLDevice) -> Int {
        guard count > 0 else { return 0 }
        return count*20+slots*device.heapBufferSizeAndAlign(length: count*4,options: .storageModeShared).size+motions*MemoryLayout<EntityPartMotion>.stride
    }

    static func prepare(centers: [SIMD4<Float>],sources: [UInt32],geometry: any MTLBuffer,stride: Int,slots: Int,device: any MTLDevice,
                        motions: [EntityPartMotion] = [],check: @Sendable () throws -> Void = {}) throws -> Self? {
        guard !sources.isEmpty else { return nil }
        guard centers.count == sources.count,sources.count <= Int(UInt32.max),stride > 0,slots > 0,
              sources.allSatisfy({ Int($0) < geometry.length/stride }) else { throw WorldError.invalid("Invalid transparent geometry indices") }
        let animated = centers.contains { $0.w.bitPattern >> 8 > 0 }
        for (index,p) in centers.enumerated() {
            if index & 4095 == 0 { try check() }
            guard p.x.isFinite,p.y.isFinite,p.z.isFinite,Int(p.w.bitPattern >> 8) <= motions.count else { throw WorldError.invalid("Invalid transparent geometry centers") }
        }
        let buffers = try (0..<slots).map { _ -> any MTLBuffer in
            try check()
            guard let buffer = device.makeBuffer(length: sources.count*4,options: .storageModeShared) else { throw WorldError.invalid("Unable to allocate transparency order") }
            return buffer
        }
        return Self(centers: centers,sources: sources,geometry: geometry,stride: stride,buffers: buffers,motions: animated ? motions : [])
    }

    static func preview(_ vertices: [PreviewVertex],buffer: any MTLBuffer,slots: Int,device: any MTLDevice,
                        motions: [EntityPartMotion] = [],check: @Sendable () throws -> Void = {}) throws -> Self? {
        guard vertices.count%6 == 0 else { throw WorldError.invalid("Invalid transparent preview faces") }
        var centers: [SIMD4<Float>] = [];centers.reserveCapacity(vertices.count/6)
        for index in Swift.stride(from: 0,to: vertices.count,by: 6) {
            if index & 4095 == 0 { try check() }
            let mean = (vertices[index].position+vertices[index+1].position+vertices[index+2].position+vertices[index+5].position)/4
            guard let flags = UInt32(exactly: vertices[index].position.w),let reference = UInt32(exactly: vertices[index].texture.w) else { throw WorldError.invalid("Invalid transparent preview metadata") }
            let layer = flags >> RenderPreviewLayerShift & 255
            let motion = reference >> RenderPreviewMotionShift
            centers.append(SIMD4(mean.x,mean.y,mean.z,Float(bitPattern: layer | motion<<8)))
        }
        return try prepare(centers: centers,sources: centers.indices.map { UInt32($0) },geometry: buffer,stride: 6*MemoryLayout<PreviewVertex>.stride,
                           slots: slots,device: device,motions: motions,check: check)
    }

    func ordered(slot: Int,origin: SIMD3<Float>,camera: CameraFrame,visible: ((Int) -> Bool)? = nil,hurt: Range<Int>? = nil) -> BlendDraw? {
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        var selected = sources.indices.compactMap { visible?(Int(sources[$0])) == false ? nil : UInt32($0) }
        guard !selected.isEmpty else { return nil }
        var depths = [Float](repeating: 0,count: centers.count)
        for entry in selected {
            let index = Int(entry),center = centers[index],motion = Int(center.w.bitPattern >> 8)
            var point = SIMD4(center.x,center.y,center.z,0)
            if motion > 0,camera.flags & RenderEntityAnimation != 0 {
                let m = motions[motion-1]
                point = RenderEntityMotionPoint(point,m.pivot,m.axis,camera.animationPhase)
            }
            var relative = SIMD3(point.x,point.y,point.z)+origin
            if camera.previewRotation.z != 1 || camera.previewRotation.w != 0 {
                let x = relative.x-camera.previewRotation.x,z = relative.z-camera.previewRotation.y
                relative.x = camera.previewRotation.x+x*camera.previewRotation.z+z*camera.previewRotation.w
                relative.z = camera.previewRotation.y-x*camera.previewRotation.w+z*camera.previewRotation.z
            }
            depths[index] = simd_dot(relative,SIMD3(camera.forward.x,camera.forward.y,camera.forward.z))
        }
        let words = geometry.contents().assumingMemoryBound(to: UInt32.self),width = stride/4
        selected.sort { a,b in
            let i = Int(a),j = Int(b),p = centers[i],q = centers[j]
            if depths[i] != depths[j] { return depths[i] > depths[j] }
            let firstLayer = p.w.bitPattern & 255,secondLayer = q.w.bitPattern & 255
            if firstLayer != secondLayer { return firstLayer < secondLayer }
            let firstHurt = hurt?.contains(Int(sources[i])) == true,secondHurt = hurt?.contains(Int(sources[j])) == true
            if firstHurt != secondHurt { return !firstHurt }
            for axis in 0..<3 where p[axis] != q[axis] { return p[axis] < q[axis] }
            for word in 0..<width {
                let first = words[Int(sources[i])*width+word],second = words[Int(sources[j])*width+word]
                if first != second { return first < second }
            }
            return sources[i] < sources[j]
        }
        let buffer = buffers[slot],output = buffer.contents().assumingMemoryBound(to: UInt32.self)
        var runs: [(range: Range<Int>,hurt: Bool)] = [],first = 0,wasHurt = hurt?.contains(Int(sources[Int(selected[0])])) == true
        var depth = Double(0)
        for (index,entry) in selected.enumerated() {
            let source = sources[Int(entry)],isHurt = hurt?.contains(Int(source)) == true
            output[index] = source;depth += Double(depths[Int(entry)])
            if isHurt != wasHurt { runs.append((first..<index,wasHurt));first = index;wasHurt = isHurt }
        }
        runs.append((first..<selected.count,wasHurt))
        return BlendDraw(buffer: buffer,count: selected.count,depth: depth/Double(selected.count),
                         cpuMilliseconds: Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)-start)/1_000_000,runs: runs)
    }
}
