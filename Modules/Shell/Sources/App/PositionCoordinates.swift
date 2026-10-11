import Meshing
import MapsCore
import SwiftUI

struct PositionCoordinates: View {
    let position: SIMD3<Double>
    var integral = false
    var label: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            if let label { Text(label) }
            ForEach(0..<3,id: \.self) { axis in
                Text(integral ? "\(["X","Y","Z"][axis]) \(Int(position[axis]))"
                     : String(format: "%@ %.1f",["X","Y","Z"][axis],position[axis]))
                    .foregroundStyle(Appearance.axes[axis])
            }
        }.font(Appearance.note.monospaced()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
    }
}
