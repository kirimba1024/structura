import PixelUI
import SwiftUI
import WorldModel

struct EditingCoordinateField: View {
    let title: String
    @Binding var value: Double
    let axis: BlockAxis
    var height = CoordinateLimits.height
    let detail: String

    var body: some View {
        if axis == .y {
            PixelDecimalField(
                title, value: $value, range: Double(height.lowerBound)..<Double(height.upperBound), axis: axis.index, detail: detail)
        } else {
            PixelDecimalField(
                title, value: $value,
                range: Double(CoordinateLimits.horizontal.lowerBound)...Double(CoordinateLimits.horizontal.upperBound), axis: axis.index, detail: detail)
        }
    }
}
