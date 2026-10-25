import SwiftUI

package struct IconActionButton: View {
    private let symbol: String
    private let title: String
    private let detail: String
    private let enabled: Bool
    private let selected: Bool
    private let borderColor: Color?
    private let disabledReason: String?
    private let action: () -> Void
    @Environment(\.controlDisabledReason) private var inheritedReason

    package init(_ symbol: String,title: String,detail: String,enabled: Bool = true,selected: Bool = false,borderColor: Color? = nil,disabledReason: String? = nil,action: @escaping () -> Void) {
        self.symbol = symbol; self.title = title; self.detail = detail; self.enabled = enabled; self.selected = selected; self.borderColor = borderColor; self.disabledReason = disabledReason; self.action = action
    }

    package init(_ symbol: String,hint: String,enabled: Bool = true,selected: Bool = false,borderColor: Color? = nil,disabledReason: String? = nil,action: @escaping () -> Void) {
        let parts = hint.split(separator: "\n",maxSplits: 1).map(String.init)
        self.init(symbol,title: parts.first ?? "",detail: parts.count > 1 ? parts[1] : "",enabled: enabled,selected: selected,borderColor: borderColor,disabledReason: disabledReason,action: action)
    }

    package var body: some View {
        Button(action: action) {
            ActionIcon(symbol).font(.system(size: 16,weight: .medium)).symbolRenderingMode(.monochrome).frame(width: 20,height: 20).frame(maxWidth: .infinity)
        }
            .buttonStyle(PixelButtonStyle(expands: true,selected: selected,horizontalPadding: Appearance.grid,borderColor: borderColor)).frame(width: Appearance.controlHeight,height: Appearance.controlHeight)
            .hoverHint(title+"\n"+detail,priority: 1).accessibilityLabel(title).accessibilityHint(explanation)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .disabled(!enabled).disabled(reason: disabledReason)
    }

    private var explanation: String {
        detail+((inheritedReason ?? disabledReason).map { "\nUnavailable: "+$0 } ?? "")
    }
}

package struct ActionIcon: View {
    private let symbol: String
    package init(_ symbol: String) { self.symbol = symbol }
    package var body: some View {
        if symbol == "structura.save" { DisketteIcon().stroke(style: StrokeStyle(lineWidth: 1.5,lineCap: .round,lineJoin: .round)).frame(width: 16,height: 16) }
        else { Image(systemName: symbol) }
    }
}

private struct DisketteIcon: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addLines([CGPoint(x: 1.5,y: 1.5),CGPoint(x: 11.5,y: 1.5),CGPoint(x: 14.5,y: 4.5),CGPoint(x: 14.5,y: 14.5),CGPoint(x: 1.5,y: 14.5)]); p.closeSubpath()
        p.addRect(CGRect(x: 4,y: 1.5,width: 7,height: 4.5))
        p.addLines([CGPoint(x: 4,y: 14.5),CGPoint(x: 4,y: 9),CGPoint(x: 12,y: 9),CGPoint(x: 12,y: 14.5)])
        p.move(to: CGPoint(x: 9,y: 3)); p.addLine(to: CGPoint(x: 9,y: 4.5))
        return p.applying(CGAffineTransform(scaleX: rect.width/16,y: rect.height/16).translatedBy(x: rect.minX,y: rect.minY))
    }
}
