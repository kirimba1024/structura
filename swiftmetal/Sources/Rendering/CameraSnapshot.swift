import simd

struct CameraSnapshot: Sendable {
    static let tangent = tan(70*Float.pi/360)
    let position: SIMD3<Double>
    let forward: SIMD3<Float>
    let aspect: Float
    let inputAt: Double?
    let right: SIMD3<Float>
    let up: SIMD3<Float>
    private let planes: [SIMD3<Float>]

    init(position: SIMD3<Double>,forward: SIMD3<Float>,aspect: Float,inputAt: Double?) {
        self.position = position; self.forward = forward; self.aspect = aspect; self.inputAt = inputAt
        right = simd_normalize(simd_cross(forward,SIMD3<Float>(0,1,0)))
        up = simd_cross(right,forward)
        let tangent = Self.tangent
        planes = [forward*tangent*aspect+right, forward*tangent*aspect-right, forward*tangent+up, forward*tangent-up]
    }

    func ray(x: Double,y: Double) -> BlockRay {
        let direction = forward+right*Float(x)*Self.tangent*aspect+up*Float(y)*Self.tangent
        return BlockRay(origin: position,direction: SIMD3<Double>(simd_normalize(direction)))
    }

    func project(_ point: SIMD3<Double>) -> SIMD2<Float>? {
        let offset = SIMD3<Float>(point-position),depth = simd_dot(offset,forward)
        guard depth > 0.05 else { return nil }
        return SIMD2(simd_dot(offset,right)/(depth*Self.tangent*aspect),simd_dot(offset,up)/(depth*Self.tangent))
    }

    func intersects(_ address: ColumnAddress, minimumY: Int, maximumY: Int,margin: Float = 0) -> Bool {
        let center = SIMD3<Float>(Float(Double(address.x*16+8)-position.x),
                                 Float(Double(minimumY+maximumY)/2-position.y),
                                 Float(Double(address.z*16+8)-position.z))
        let extent = SIMD3<Float>(8+margin,Float(maximumY-minimumY)/2+margin,8+margin)
        if simd_dot(center,forward)+simd_dot(extent,abs(forward)) < 0.1 { return false }
        for plane in planes {
            if simd_dot(center,plane)+simd_dot(extent,abs(plane)) < 0 { return false }
        }
        return true
    }
}
