import Assets
import Foundation
import PixelUI

package struct ResourceBrowserGeometry {
    package let showsNames: Bool
    package init(showsNames: Bool) { self.showsNames = showsNames }

    package var cellWidth: CGFloat { showsNames ? 72 : 48 }
    package var thumbnailHeight: CGFloat { 48 }
    package var nameHeight: CGFloat { showsNames ? 32 : 0 }
    private var rowStride: CGFloat { thumbnailHeight + nameHeight + Appearance.grid }

    package func capacity(for size: CGSize) -> Int {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return ResourceCatalogPage.size }
        let limit = CGFloat(ResourceCatalogPage.maximumSize)
        let columns = max(1, Int(min(limit, (size.width + Appearance.grid) / (cellWidth + Appearance.grid))))
        let rows = max(1, Int(min(limit, floor((size.height + Appearance.grid) / rowStride))))
        return min(ResourceCatalogPage.maximumSize, columns * rows)
    }

    package func embeddedHeight(maximum: CGFloat, showsTypes: Bool, maximumRows: Int) -> CGFloat {
        let header =
            Appearance.panelPadding * 2 + Appearance.controlHeight + Appearance.panelPadding
            + (showsTypes ? Appearance.controlHeight + Appearance.panelPadding : 0)
        let rows = max(1, min(CGFloat(maximumRows), floor((maximum - header + Appearance.grid) / rowStride)))
        return min(maximum, header + rows * rowStride - Appearance.grid)
    }
}
