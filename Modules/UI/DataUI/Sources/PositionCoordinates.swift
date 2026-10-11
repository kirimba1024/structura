import PixelUI
import Meshing
import MapsCore
import SwiftUI

package struct PositionCoordinates: View {
    package let position: SIMD3<Double>
    package var integral = false
    package var label: String? = nil

    package var body: some View {
        HStack(spacing: 12) {
            if let label { Text(label) }
            ForEach(0..<3,id: \.self) { axis in
                Text(integral ? "\(["X","Y","Z"][axis]) \(Int(position[axis]))"
                     : String(format: "%@ %.1f",["X","Y","Z"][axis],position[axis]))
                    .foregroundStyle(Appearance.axes[axis])
            }
        }.font(Appearance.note.monospaced()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
    }
    package init(position: SIMD3<Double>, integral: Bool = false, label: String? = nil) {
        self.position = position
        self.integral = integral
        self.label = label
    }
}
