import Foundation

enum MapScrollMotion: Sendable {
    case pan(SIMD2<Double>)
    case zoom(Double)
}

enum MapInteraction {
    static func scroll(_ delta: SIMD2<Double>,precise: Bool,zoom: Bool) -> MapScrollMotion? {
        guard delta.x.isFinite,delta.y.isFinite,delta != .zero else { return nil }
        if precise,!zoom { return .pan(SIMD2(delta.x,-delta.y)) }
        guard delta.y != 0 else { return nil }
        let exponent = min(2,max(-2,delta.y*(precise ? 0.01 : 0.12)))
        return .zoom(exp(exponent))
    }

    static func cameraDirection(_ forward: SIMD3<Float>,projection: MapProjection) -> SIMD2<Double> {
        SIMD2(Double(forward[projection.horizontalAxis]) * (projection.reverseHorizontal ? -1 : 1),
              Double(forward[projection.verticalAxis]) * (projection.reverseVertical ? -1 : 1))
    }

    static func radius(_ current: Double,magnification: Double) -> Double? {
        guard magnification.isFinite,magnification > 0 else { return nil }
        return min(1_875_000,max(-0.375,(current+0.5)/magnification-0.5))
    }

    static func valid(point: CGPoint,size: CGSize) -> Bool {
        point.x.isFinite && point.y.isFinite && size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    static func contains(_ point: CGPoint,size: CGSize) -> Bool {
        valid(point: point,size: size) && point.x >= 0 && point.y >= 0 && point.x <= size.width && point.y <= size.height
    }

    static func fitted(_ available: CGSize,frame: MapFrame?) -> CGSize {
        let width = CGFloat(max(1,frame?.width ?? 1)),height = CGFloat(max(1,frame?.height ?? 1))
        let scale = max(0,min(available.width/width,available.height/height))
        return CGSize(width: width*scale,height: height*scale)
    }
}
