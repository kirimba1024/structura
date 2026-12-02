import AppKit
import PixelUI
import SwiftUI

struct WorkspaceFloatingPanel<Actions: View, Content: View>: View {
    let title: String
    let frameName: String
    let viewport: CGSize
    let preferredWidth: CGFloat
    var maximumHeight: CGFloat?
    @Binding var origin: CGPoint?
    @ViewBuilder var actions: () -> Actions
    @ViewBuilder var content: (CGSize) -> Content
    @State private var panelSize = CGSize.zero

    var body: some View {
        let inset = WorkspaceFloatingPanelLayout.inset
        let width = min(preferredWidth, max(1, viewport.width - 2 * inset))
        let height = min(maximumHeight ?? .infinity, max(1, viewport.height - 2 * inset - min(120, viewport.height / 8)))
        let titleHeight = Appearance.controlHeight + 2 * Appearance.panelPadding
        let position = origin
        WorkspaceFloatingPanelLayout(viewport: viewport, origin: position) {
            VStack(spacing: 0) {
                HStack(spacing: Appearance.grid) {
                    Text(title).font(Appearance.note).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading).frame(height: Appearance.controlHeight)
                        .overlay {
                            WorkspacePanelDragArea(origin: {
                                WorkspaceFloatingPanelLayout.place(position, panel: panelSize, viewport: viewport)
                            }) { next in
                                origin = WorkspaceFloatingPanelLayout.place(next, panel: panelSize, viewport: viewport)
                            }
                        }
                    actions()
                }.padding(Appearance.panelPadding)
                content(CGSize(width: width, height: max(1, height - titleHeight)))
            }
            .frame(width: width).fixedSize(horizontal: false, vertical: true)
            .frame(maxHeight: height, alignment: .top).clipped()
            .background(Appearance.paper).border(Appearance.muted).contentShape(Rectangle())
            .workspaceToolFrame(frameName)
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { panelSize = $0 }
        }
    }
}

private struct WorkspaceFloatingPanelLayout: Layout {
    static let inset: CGFloat = 8
    let viewport: CGSize
    let origin: CGPoint?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { viewport }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let panel = subviews.first else { return }
        let size = panel.sizeThatFits(.unspecified)
        let origin = Self.place(origin, panel: size, viewport: bounds.size)
        panel.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), anchor: .topLeading, proposal: ProposedViewSize(size))
    }

    static func place(_ origin: CGPoint?, panel: CGSize, viewport: CGSize) -> CGPoint {
        func limit(_ value: CGFloat, space: CGFloat) -> CGFloat {
            let available = max(0, space)
            let inset = min(Self.inset, available / 2)
            return min(max(inset, value), available - inset)
        }
        let origin = origin ?? CGPoint(x: inset, y: inset)
        return CGPoint(x: limit(origin.x, space: viewport.width - panel.width), y: limit(origin.y, space: viewport.height - panel.height))
    }
}

private struct WorkspacePanelDragArea: NSViewRepresentable {
    let origin: () -> CGPoint
    let move: (CGPoint) -> Void

    func makeNSView(context: Context) -> WorkspacePanelDragHandle { WorkspacePanelDragHandle() }

    func updateNSView(_ view: WorkspacePanelDragHandle, context: Context) {
        view.origin = origin
        view.move = move
    }
}

final class WorkspacePanelDragHandle: NSView {
    fileprivate var origin: () -> CGPoint = { .zero }
    fileprivate var move: (CGPoint) -> Void = { _ in }
    private let pointerLifetime = PointerGestureLifetime()
    private var start: (pointer: CGPoint, panel: CGPoint)?

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        pointerLifetime.move(to: newWindow) { [weak self] in self?.start = nil }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidHide() {
        super.viewDidHide()
        start = nil
    }

    override func mouseDown(with event: NSEvent) { start = (event.locationInWindow, origin()) }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = event.locationInWindow
        move(CGPoint(x: start.panel.x + point.x - start.pointer.x, y: start.panel.y + start.pointer.y - point.y))
    }

    override func mouseUp(with event: NSEvent) { start = nil }
}
