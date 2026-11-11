import Assets
import PixelUI
import SwiftUI

struct RecipeCard<Content: View>: View {
    let title: String
    let hint: String
    private let content: Content

    init(title: String, hint: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.hint = hint
        self.content = content()
    }

    var body: some View {
        PixelActionLayout(columns: 1, inset: 8) {
            Text(title).font(Appearance.note.weight(.semibold)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).hoverHint(hint)
            content
        }.background(Appearance.highlight.opacity(0.5), in: RoundedRectangle(cornerRadius: Appearance.cornerRadius))
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

struct RecipeArrow: View {
    let ticks: Int?

    var body: some View {
        VStack(spacing: 2) {
            if let ticks {
                Text(String(format: "%g s", Double(ticks) / 20)).font(.system(size: 10)).foregroundStyle(Appearance.secondaryInk)
                    .hoverHint("Processing time\nNominal time at 20 game ticks per second.")
            }
            Image(systemName: "arrow.right").font(Appearance.note).accessibilityHidden(true)
        }.frame(minWidth: 24)
    }
}

struct RecipeGrid<Cell: View>: View {
    let columns: Range<Int>
    let rows: Range<Int>
    private let cell: (Int, Int) -> Cell

    init(columns: Range<Int>, rows: Range<Int>, @ViewBuilder cell: @escaping (Int, Int) -> Cell) {
        self.columns = columns
        self.rows = rows
        self.cell = cell
    }

    var body: some View {
        VStack(spacing: 4) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(columns, id: \.self) { column in
                        cell(row, column).frame(width: RecipeItemIcon.side, height: RecipeItemIcon.side)
                    }
                }
            }
        }
    }
}

struct RecipeItemIcon: View {
    static let side: CGFloat = 32
    let identifier: String
    let name: String
    let count: Int
    let materials: MaterialLibrary?
    var showsCount = false

    var body: some View {
        Group {
            if identifier.hasPrefix("#") {
                Image(systemName: "square.stack.3d.up").font(.system(size: 16)).foregroundStyle(Appearance.ink)
            } else {
                ResourceIcon(identifier, kind: "item", materials: materials, side: Self.side)
            }
        }.frame(width: Self.side, height: Self.side).background(Appearance.input)
            .overlay(alignment: .bottomTrailing) {
                if showsCount || count > 1 {
                    Text("\(count)").font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(.white).shadow(
                        color: .black, radius: 0, x: 1, y: 1
                    ).padding(.horizontal, 2)
                }
            }.accessibilityElement(children: .ignore).accessibilityLabel(name + " ×\(count)")
    }
}
