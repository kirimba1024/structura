import simd

struct CameraSnapshot: Sendable {
    static let tangent = tan(70*Float.pi/360)
    let position: SIMD3<Double>
    let forward: SIMD3<Float>
    let aspect: Float
    let inputAt: Double?

    func intersects(_ address: ColumnAddress, minimumY: Int, maximumY: Int) -> Bool {
        let center = SIMD3<Float>(Float(Double(address.x*16+8)-position.x),
                                 Float(Double(minimumY+maximumY)/2-position.y),
                                 Float(Double(address.z*16+8)-position.z))
        let extent = SIMD3<Float>(8,Float(maximumY-minimumY)/2,8)
        let right = simd_normalize(simd_cross(forward,SIMD3<Float>(0,1,0)))
        let up = simd_cross(right,forward), tangent = Self.tangent
        if simd_dot(center,forward)+simd_dot(extent,abs(forward)) < 0.1 { return false }
        for plane in [forward*tangent*aspect+right, forward*tangent*aspect-right, forward*tangent+up, forward*tangent-up] {
            if simd_dot(center,plane)+simd_dot(extent,abs(plane)) < 0 { return false }
        }
        return true
    }
}
