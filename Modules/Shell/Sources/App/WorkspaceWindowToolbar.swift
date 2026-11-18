import AppKit
import Combine
import CoreFoundation
import Editing
import Observation
import PixelUI
import SwiftUI

struct WorkspaceToolbarAttachment: NSViewRepresentable {
    let session: DocumentSession

    func makeCoordinator() -> WorkspaceWindowToolbar { WorkspaceWindowToolbar(session: session) }

    func makeNSView(context: Context) -> WorkspaceToolbarAnchor {
        let view = WorkspaceToolbarAnchor()
        view.toolbar = context.coordinator
        view.session = session
        return view
    }

    func updateNSView(_ view: WorkspaceToolbarAnchor, context: Context) {
        view.session = session
        view.attachToolbar()
    }

    static func dismantleNSView(_ view: WorkspaceToolbarAnchor, coordinator: WorkspaceWindowToolbar) {
        view.toolbar = nil
        view.session = nil
        view.cancelAttachment()
        coordinator.retire()
        afterWorkspaceLayout { coordinator.detach() }
    }
}

final class WorkspaceToolbarAnchor: NSView {
    weak var toolbar: WorkspaceWindowToolbar?
    weak var session: DocumentSession? {
        didSet { if oldValue !== session { toolbar?.retire() } }
    }
    private var attachment: CFRunLoopObserver?
    private var generation: UInt64 = 0

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        attachToolbar()
    }

    func attachToolbar() {
        cancelAttachment()
        let generation = generation
        attachment = afterWorkspaceLayout { [weak self] in
            guard let self, self.generation == generation else { return }
            self.attachment = nil
            guard let session = self.session else { return }
            self.toolbar?.attach(to: self.window, session: session)
        }
    }

    func cancelAttachment() {
        generation &+= 1
        if let attachment { CFRunLoopObserverInvalidate(attachment) }
        attachment = nil
    }
}

@MainActor @discardableResult func afterWorkspaceLayout(_ action: @escaping @MainActor () -> Void) -> CFRunLoopObserver? {
    let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, false, Int.max) { _, _ in
        MainActor.assumeIsolated { action() }
    }
    if let observer {
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
    return observer
}

@MainActor final class WorkspaceWindowToolbar: NSObject, NSToolbarDelegate {
    private var session: DocumentSession
    private(set) var toolbar = NSToolbar(identifier: "workspace.commands")
    let status = NSTitlebarAccessoryViewController()
    private weak var window: NSWindow?
    private var menus: ApplicationMenu?
    private var items: [WorkspaceToolbar.Part: NSToolbarItem] = [:]
    private var hosts: [WorkspaceToolbar.Part: NSHostingView<AnyView>] = [:]
    private var statusHost: NSHostingView<AnyView>?
    private var context: Context?
    private var observing = false
    private var generation: UInt64 = 0
    private var playerChanges: AnyCancellable?
    private var update: CFRunLoopObserver?

    private struct Context: Equatable {
        let editing: ObjectIdentifier
        let owner: EditorSaveOwner
        let parts: [WorkspaceToolbar.Part]
        let state: [String]
    }

    init(session: DocumentSession) {
        self.session = session
        super.init()
        configureToolbar()
        status.layoutAttribute = .right
    }

    private func configureToolbar() {
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
    }

    private func resetToolbar() {
        toolbar.delegate = nil
        toolbar = NSToolbar(identifier: "workspace.commands")
        configureToolbar()
    }

    func attach(to window: NSWindow?, session requestedSession: DocumentSession? = nil) {
        let session = requestedSession ?? self.session
        guard self.window !== window || self.session !== session else { return }
        detach()
        self.session = session
        guard let window, window.styleMask.contains(.titled) else { return }
        if let previous = window.toolbar?.delegate as? WorkspaceWindowToolbar { previous.detach() }
        self.window = window
        playerChanges = session.players.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.scheduleUpdate() }
        }
        refresh()
    }

    fileprivate func retire() {
        generation &+= 1
        if let update { CFRunLoopObserverInvalidate(update) }
        update = nil
        playerChanges = nil
        menus = nil
        observing = false
        context = nil
    }

    func detach() {
        retire()
        hosts.removeAll()
        items.removeAll()
        statusHost = nil
        status.view = NSView()
        if let window {
            if window.toolbar === toolbar { window.toolbar = nil }
            if let index = window.titlebarAccessoryViewControllers.firstIndex(where: { $0 === status }) {
                window.removeTitlebarAccessoryViewController(at: index)
            }
        }
        window = nil
        resetToolbar()
    }

    private func scheduleUpdate() {
        guard update == nil, window != nil else { return }
        let generation = generation
        update = afterWorkspaceLayout { [weak self] in
            guard let self, self.generation == generation else { return }
            self.update = nil
            self.refresh()
        }
    }

    private func observe() {
        guard !observing else { return }
        observing = true
        let generation = generation
        withObservationTracking {
            _ = currentContext()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == generation else { return }
                self.observing = false
                self.scheduleUpdate()
            }
        }
    }

    private func currentContext() -> Context? {
        guard session.workshop.documentForPresentation == nil || session.workshop.documentForPresentation === session,
            !session.closing, session.openingStage == nil, !session.workshop.isJigsawRoom,
            session.workshop.documentCommandRestriction == nil, let editing = session.editing
        else { return nil }
        let palette = WorkspaceToolbar(session: session, editing: editing)
        return Context(
            editing: ObjectIdentifier(editing), owner: session.saveOwner, parts: palette.parts,
            state: EditorCommand.allCases.flatMap { [$0.title(in: session), $0.disabledReason(in: session) ?? ""] }
                + [
                    String(editing.brushModel.applyImmediately), String(editing.hasGenerationPreview), String(editing.preparingGeneration),
                    String(session.canChangeEditorMode), session.applyModeDisabledReason ?? "", session.isolateWorkspaceUnavailable ?? "",
                    String(session.sidePanelsShown), String(session.lightingShown), String(session.workshop.busy), session.returnDocumentTitle,
                    session.dimensionID,
                ] + session.dimensions.flatMap { [$0.id, $0.name] })
    }

    private func accepts(_ editing: EditingSession, generation: UInt64) -> Bool {
        self.generation == generation && window?.toolbar === toolbar && session.editing === editing && !session.closing
            && session.openingStage == nil && session.commandContext == .document && session.sheet == nil && !session.exit.busy
            && session.workshop.documentCommandRestriction == nil
            && (session.workshop.documentForPresentation == nil || session.workshop.documentForPresentation === session)
    }

    private func palette(_ editing: EditingSession, owner: EditorSaveOwner) -> WorkspaceToolbar {
        let generation = generation
        return WorkspaceToolbar(
            session: session, editing: editing,
            acceptsAction: { [weak self, weak editing] in
                guard let self, let editing else { return false }
                return self.accepts(editing, generation: generation)
            },
            perform: { [weak self, weak editing] command in
                guard let self, let editing, self.accepts(editing, generation: generation), command != .save || self.session.saveOwner == owner else { return }
                command.perform(in: self.session, saving: owner)
            })
    }

    private func hosted(_ content: some View) -> NSHostingView<AnyView> {
        let view = NSHostingView(
            rootView: AnyView(
                content.font(Appearance.note).foregroundStyle(Appearance.ink).buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle())
                    .environment(\.pixelOverlayControls, false)))
        view.sizingOptions = [.intrinsicContentSize]
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }

    func refresh() {
        guard let window else { return }
        let next = currentContext()
        defer { observe() }
        guard context != next else { return }
        let previous = context
        context = next
        if previous?.editing != next?.editing {
            generation &+= 1
            observing = false
        }
        guard let next, let editing = session.editing else {
            menus = nil
            if window.toolbar === toolbar { window.toolbar = nil }
            if let index = window.titlebarAccessoryViewControllers.firstIndex(where: { $0 === status }) {
                window.removeTitlebarAccessoryViewController(at: index)
            }
            hosts.removeAll()
            items.removeAll()
            statusHost = nil
            status.view = NSView()
            resetToolbar()
            return
        }
        let palette = palette(editing, owner: next.owner)
        if previous?.editing != next.editing || menus == nil {
            menus = ApplicationMenu(session: session, includesSections: false)
            hosts.removeAll()
            items.removeAll()
            while !toolbar.items.isEmpty { toolbar.removeItem(at: toolbar.items.count - 1) }
            let host = hosted(palette.status.padding(.horizontal, Appearance.grid))
            statusHost = host
            status.view = host
            host.frame.size = host.fittingSize
        } else if previous?.owner != next.owner {
            hosts[.editing]?.rootView = AnyView(
                palette.control(.editing).padding(.vertical, Appearance.grid / 2).font(Appearance.note).buttonStyle(PixelButtonStyle()))
        }
        let identifiers = next.parts.map { NSToolbarItem.Identifier($0.rawValue) }
        if toolbar.items.map(\.itemIdentifier) != identifiers {
            while !toolbar.items.isEmpty { toolbar.removeItem(at: toolbar.items.count - 1) }
            for (index, part) in next.parts.enumerated() {
                if items[part] == nil {
                    let item = NSToolbarItem(itemIdentifier: .init(part.rawValue))
                    let host = hosted(palette.control(part).padding(.vertical, Appearance.grid / 2))
                    host.heightAnchor.constraint(equalToConstant: Appearance.controlHeight + Appearance.grid).isActive = true
                    item.view = host
                    item.isBordered = false
                    item.visibilityPriority = part == .editing ? .high : .standard
                    hosts[part] = host
                    items[part] = item
                }
                toolbar.insertItem(withItemIdentifier: .init(part.rawValue), at: index)
            }
        }
        for part in next.parts {
            items[part]?.label = part == .returnToSource ? session.returnDocumentTitle : part.rawValue.capitalized
            items[part]?.menuFormRepresentation = menu(for: part, editing: editing)
        }
        window.toolbarStyle = .unifiedCompact
        if window.toolbar !== toolbar { window.toolbar = toolbar }
        if !window.titlebarAccessoryViewControllers.contains(where: { $0 === status }) { window.addTitlebarAccessoryViewController(status) }
    }

    private func menu(for part: WorkspaceToolbar.Part, editing: EditingSession) -> NSMenuItem {
        let menu = NSMenu()
        guard let menus else { return NSMenuItem() }
        let session = session
        menu.delegate = menus
        switch part {
        case .returnToSource:
            let item = menus.add(session.returnDocumentTitle, to: menu, enabled: session.canChangeEditorMode) { session.showWorld() }
            menu.removeItem(item)
            return item
        case .editing:
            for command in [EditorCommand.undo, .redo] { menus.command(command, to: menu) }
            menus.add(
                "Apply immediately", to: menu, enabled: session.applyModeDisabledReason == nil, disabledReason: session.applyModeDisabledReason,
                checked: editing.brushModel.applyImmediately
            ) { session.setApplyImmediately(!editing.brushModel.applyImmediately) }
            menus.command(.save, to: menu)
            if !editing.brushModel.applyImmediately || editing.hasGenerationPreview || editing.preparingGeneration {
                for command in [EditorCommand.apply, .cancel] { menus.command(command, to: menu) }
            }
            if let owner = session.applyModeBlockingDocument, owner !== session {
                menus.add("Return to unfinished work in “" + owner.title + "”", to: menu) { session.returnToApplyModeBlocker() }
            }
        case .dimension:
            for dimension in session.dimensions {
                menus.add(dimension.name, to: menu, enabled: session.canChangeEditorMode, checked: dimension.id == session.dimensionID) {
                    session.chooseShortcut(dimension.storage)
                }
            }
        case .rooms:
            menus.add(
                "Isolate", to: menu, enabled: session.isolateWorkspaceUnavailable == nil, disabledReason: session.isolateWorkspaceUnavailable,
                checked: session.isIsolatedWorkspace
            ) {
                session.showIsolate()
            }
            menus.add("New structure", to: menu, enabled: !session.workshop.busy) { session.workshop.createEmptyIsolation(from: session) }
            menus.add("Open structure in Isolate…", to: menu, enabled: !session.workshop.busy) { session.workshop.openFile() }
            menus.add("Structure collection…", to: menu, enabled: !session.workshop.busy) { session.workshop.browseCollection() }
            menus.add("Jigsaw", to: menu, enabled: session.canChangeEditorMode) { session.showJigsaw() }
        case .view:
            menus.add(session.sidePanelsShown ? "Hide side panels" : "Show side panels", to: menu, checked: session.sidePanelsShown) {
                session.toggleSidePanels()
            }
        }
        let item = NSMenuItem(title: part.rawValue.capitalized, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        WorkspaceToolbar.Part.allCases.map { .init($0.rawValue) }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        context?.parts.map { .init($0.rawValue) } ?? []
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        WorkspaceToolbar.Part(rawValue: identifier.rawValue).flatMap { items[$0] }
    }
}
