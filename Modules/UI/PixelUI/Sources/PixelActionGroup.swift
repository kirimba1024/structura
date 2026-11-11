import SwiftUI

private struct PixelOverlayControlsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    package var pixelOverlayControls: Bool {
        get { self[PixelOverlayControlsKey.self] }
        set { self[PixelOverlayControlsKey.self] = newValue }
    }
}

package struct PixelActionGroup<Content: View>: View {
    private let columns: Int?
    private let content: Content
    @Environment(\.pixelOverlayControls) private var overlay

    package init(columns: Int? = nil, @ViewBuilder content: () -> Content) {
        self.columns = columns
        self.content = content()
    }

    package var body: some View {
        PixelActionLayout(columns: columns, inset: Appearance.grid) { content }
            .background(overlay ? Color.clear : Appearance.paper, in: RoundedRectangle(cornerRadius: Appearance.cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: Appearance.cornerRadius).strokeBorder(overlay ? .clear : Appearance.muted, lineWidth: 1))
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

package struct PixelActionLayout: Layout {
    package var columns: Int?
    private let inset: CGFloat
    package init(columns: Int? = nil, inset: CGFloat = 0) {
        self.columns = columns
        self.inset = inset
    }

    package func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(width: proposal.width, subviews: subviews)
        guard !frames.isEmpty else { return .zero }
        return CGSize(width: (frames.map(\.maxX).max() ?? 0) + inset, height: (frames.map(\.maxY).max() ?? 0) + inset)
    }

    package func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(width: CGFloat?, subviews: Subviews) -> [CGRect] {
        let gap = Appearance.grid
        let limit = width.flatMap { $0.isFinite ? max(0, $0 - inset * 2) : nil } ?? .greatestFiniteMagnitude
        var rows: [[CGRect]] = []
        var row: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var height: CGFloat = 0
        for view in subviews {
            let natural = view.sizeThatFits(.unspecified)
            let size = view.sizeThatFits(ProposedViewSize(width: min(natural.width, limit), height: natural.height))
            if !row.isEmpty, x + size.width > limit || columns.map({ row.count >= max(1, $0) }) == true {
                rows.append(row)
                row = []
                x = 0
                y += height + gap
                height = 0
            }
            row.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            x += size.width + gap
            height = max(height, size.height)
        }
        if !row.isEmpty { rows.append(row) }
        let widest = rows.compactMap { $0.last?.maxX }.max() ?? 0
        return rows.flatMap { row in
            let offset = (widest - (row.last?.maxX ?? 0)) / 2
            let rowHeight = row.map(\.height).max() ?? 0
            return row.map { $0.offsetBy(dx: offset + inset, dy: inset + (rowHeight - $0.height) / 2) }
        }
    }
}
