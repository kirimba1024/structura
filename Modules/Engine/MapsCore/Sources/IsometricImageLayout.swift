import Foundation
import Meshing

package struct IsometricImageLayout: Equatable, Sendable {
    package let region: IsometricMapRegion
    package let size: SIMD2<Int>
    package var byteCount: Int { size.x * size.y * MemoryLayout<SIMD4<UInt8>>.stride }

    package init?(region: IsometricMapRegion, viewport: SIMD2<Int>, pixelLimit: Int = 16 * 1024 * 1024) {
        guard viewport.x > 0, viewport.y > 0, pixelLimit > 0, region.span.isFinite, region.span > 0, region.aspect.isFinite, region.aspect > 0 else {
            return nil
        }
        let pixels = Double(viewport.x) * Double(viewport.y)
        guard pixels <= Double(pixelLimit), max(viewport.x, viewport.y) <= 8192 else { return nil }
        let factor = min(1.25, sqrt(Double(pixelLimit) / pixels), 8192 / Double(max(viewport.x, viewport.y)))
        let padding = max(0, (factor - 1) / 2)
        let width = viewport.x + 2 * Int(floor(Double(viewport.x) * padding))
        let height = viewport.y + 2 * Int(floor(Double(viewport.y) * padding))
        size = SIMD2(width, height)
        let span = region.span * Double(width) / Double(viewport.x)
        let vertical = region.span / region.aspect * Double(height) / Double(viewport.y)
        self.region = IsometricMapRegion(center: region.center, span: span, turn: region.turn, aspect: span / vertical)
    }

    package func rect(in destination: IsometricMapRegion) -> SIMD4<Float>? {
        guard (region.turn % 4 - destination.turn % 4).isMultiple(of: 4), destination.span.isFinite, destination.span > 0,
            destination.aspect.isFinite, destination.aspect > 0
        else { return nil }
        let center = destination.coordinates(region.center)
        let width = region.span / destination.span
        let height = region.span / region.aspect / destination.span * destination.aspect
        return SIMD4(Float(center.x - width / 2), Float(center.y - height / 2), Float(width), Float(height))
    }

    package func covers(_ destination: IsometricMapRegion) -> Bool {
        guard let rect = rect(in: destination) else { return false }
        return rect.x <= 0 && rect.y <= 0 && rect.x + rect.z >= 1 && rect.y + rect.w >= 1
    }
}
