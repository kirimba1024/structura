import Foundation

package struct ModelOrbit: Equatable, Sendable {
    package var azimuth = 35.0
    package var elevation = 29.0
    package private(set) var scale = 1.0

    package mutating func zoom(_ delta: Double) {
        guard delta.isFinite else { return }
        scale = min(16,max(0.25,scale*exp(min(4,max(-4,delta*0.01)))))
    }

    package mutating func magnify(_ amount: Double) {
        guard amount.isFinite,amount > -1 else { return }
        scale = min(16,max(0.25,scale*(1+amount)))
    }

    package mutating func advance(_ seconds: Double) { azimuth = (azimuth+30*min(0.05,max(0,seconds))).truncatingRemainder(dividingBy: 360) }

    package mutating func drag(dx: Double,dy: Double) {
        azimuth = (azimuth-dx*0.5).truncatingRemainder(dividingBy: 360)
        elevation = min(80,max(-80,elevation+dy*0.5))
    }

    package func eye(center: SIMD3<Float>,radius: Float,aspect: Float,projectionTangent: Float) -> SIMD3<Float> {
        let a = azimuth * .pi/180,e = elevation * .pi/180
        let distance = max(0.25,radius/projectionTangent/min(1,max(0.1,aspect))*1.15)/Float(scale)
        return center+SIMD3(Float(sin(a)*cos(e)),Float(sin(e)),Float(cos(a)*cos(e)))*distance
    }
    package init(azimuth: Double = 35.0, elevation: Double = 29.0) {
        self.azimuth = azimuth
        self.elevation = elevation
    }
}

