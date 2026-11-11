import AppKit
import PixelUI
import SwiftUI

enum WorkspacePaneSize {
    static let minimum: CGFloat = 240
    static let maximum: CGFloat = 480
    static let initial = Appearance.panelWidth

    static func clamped(_ width: CGFloat) -> CGFloat {
        width.isFinite ? min(maximum, max(minimum, width)) : initial
    }
}

struct WorkspaceSplitView<Content: View, Panel: View>: NSViewControllerRepresentable {
    let shown: Bool
    let preferredWidth: CGFloat
    let resized: (CGFloat) -> Void
    @ViewBuilder var content: () -> Content
    @ViewBuilder var panel: () -> Panel

    func makeNSViewController(context: Context) -> WorkspaceSplitController { WorkspaceSplitController() }

    func updateNSViewController(_ controller: WorkspaceSplitController, context: Context) {
        controller.update(
            content: AnyView(content().environment(\.self, context.environment)),
            panel: AnyView(panel().environment(\.self, context.environment)), shown: shown, preferredWidth: preferredWidth, resized: resized)
    }

    static func dismantleNSViewController(_ controller: WorkspaceSplitController, coordinator: ()) { controller.stop() }
}

@MainActor final class WorkspaceSplitController: NSSplitViewController {
    let contentHost: NSHostingController<AnyView>
    let panelHost: NSHostingController<AnyView>
    let panelItem: NSSplitViewItem
    private let widthConstraint: NSLayoutConstraint
    private var resized: ((CGFloat) -> Void)?
    private var updating = false
    private var initialized = false
    private var restoringWidth = true

    init() {
        let content = NSHostingController(rootView: AnyView(EmptyView()))
        let panel = NSHostingController(rootView: AnyView(EmptyView()))
        contentHost = content
        panelHost = panel
        panelItem = NSSplitViewItem(viewController: panel)
        widthConstraint = panel.view.widthAnchor.constraint(equalToConstant: WorkspacePaneSize.initial)
        super.init(nibName: nil, bundle: nil)
        content.sizingOptions = [.intrinsicContentSize]
        panel.sizingOptions = [.intrinsicContentSize]
        content.view.translatesAutoresizingMaskIntoConstraints = false
        panel.view.translatesAutoresizingMaskIntoConstraints = false
        panel.view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        panel.view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        widthConstraint.priority = .init(300)
        widthConstraint.isActive = true
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        let main = NSSplitViewItem(viewController: content)
        main.minimumThickness = 400
        panelItem.minimumThickness = WorkspacePaneSize.minimum
        panelItem.maximumThickness = WorkspacePaneSize.maximum
        panelItem.holdingPriority = .init(260)
        panelItem.canCollapse = false
        panelItem.canCollapseFromWindowResize = false
        panelItem.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        addSplitViewItem(main)
        addSplitViewItem(panelItem)
        NotificationCenter.default.addObserver(self, selector: #selector(didResize(_:)), name: NSSplitView.didResizeSubviewsNotification, object: splitView)
    }

    required init?(coder: NSCoder) { nil }

    func update(content: AnyView, panel: AnyView, shown: Bool, preferredWidth: CGFloat, resized: @escaping (CGFloat) -> Void) {
        updating = true
        defer { updating = false }
        self.resized = resized
        if !initialized {
            widthConstraint.constant = WorkspacePaneSize.clamped(preferredWidth)
            initialized = true
        }
        contentHost.rootView = content
        panelHost.rootView = AnyView(
            panel.frame(minWidth: WorkspacePaneSize.minimum, idealWidth: WorkspacePaneSize.clamped(preferredWidth), maxWidth: WorkspacePaneSize.maximum))
        if panelItem.isCollapsed == shown {
            if shown { restoringWidth = true }
            panelItem.isCollapsed = !shown
        }
    }

    func stop() {
        resized = nil
        NotificationCenter.default.removeObserver(self, name: NSSplitView.didResizeSubviewsNotification, object: splitView)
        contentHost.rootView = AnyView(EmptyView())
        panelHost.rootView = AnyView(EmptyView())
    }

    @objc private func didResize(_ notification: Notification) {
        guard !updating, !panelItem.isCollapsed, view.window != nil, splitView.bounds.width > 0 else { return }
        let width = panelHost.view.bounds.width
        guard width.isFinite, width >= WorkspacePaneSize.minimum - 0.5, width <= WorkspacePaneSize.maximum + 0.5 else { return }
        if restoringWidth {
            guard abs(widthConstraint.constant - width) <= 0.5 else { return }
            restoringWidth = false
        }
        if abs(widthConstraint.constant - width) > 0.5 { widthConstraint.constant = width }
        resized?(width)
    }
}
