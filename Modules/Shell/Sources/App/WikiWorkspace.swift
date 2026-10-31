import Assets
import DataUI
import Editing
import Observation
import PixelUI
import SwiftUI
import AppKit

@MainActor @Observable final class WikiSession {
    private(set) var entryID: String?
    private(set) var entryKind: String?
    private(set) var selectedTitle: String?
    private(set) var index: ResourceBrowserSession?
    private struct Page: Equatable { let id: String?; let title: String?; var kind: String? = nil }
    private var history: [Page] = []
    var canGoBack: Bool { !history.isEmpty }

    func prepareIndex(materials: MaterialLibrary?) {
        guard index == nil || index?.materials?.fingerprint != materials?.fingerprint else { return }
        index = ResourceBrowserSession(materials: materials,kind: nil)
    }

    func open(_ entry: ResourceGuide.Entry) {
        navigate(to: Page(id: entry.id,title: entry.name))
    }

    func open(_ choice: CatalogChoice) {
        guard let entry = choice.resource else { return }
        navigate(to: Page(id: entry.id,title: entry.name,kind: choice.kind))
    }

    func open(title: String,guide: ResourceGuide?) {
        let target = title.lowercased()
        if let entry = guide?.entries.first(where: { entry in
            entry.name.lowercased() == target || entry.wiki.flatMap(WikiArticle.title(from:))?.lowercased() == target
        }) { open(entry) }
        else { navigate(to: Page(id: nil,title: title)) }
    }

    func showIndex() { history = []; entryID = nil; entryKind = nil; selectedTitle = nil }

    @discardableResult func goBack() -> Bool {
        guard let previous = history.popLast() else { return false }
        entryID = previous.id; selectedTitle = previous.title; entryKind = previous.kind
        return true
    }

    private func navigate(to page: Page) {
        let current = Page(id: entryID,title: selectedTitle,kind: entryKind)
        guard current != page else { return }
        history.append(current)
        entryID = page.id; selectedTitle = page.title; entryKind = page.kind
    }

    func webURL(in guide: ResourceGuide?) -> URL? {
        guard let selectedTitle else { return nil }
        if let entryID { return guide?.entry(entryID)?.wiki }
        return WikiArticle.source(selectedTitle)
    }

    func browse(guide: ResourceGuide?,open: (URL) -> Void) {
        if let url = webURL(in: guide) { open(url) }
    }
}

extension DocumentSession {
    func openWiki(_ identifier: String? = nil) {
        if let source = leaveIsolatedWorkspaceForMainMode() { source.openWiki(identifier); return }
        guard canChangeEditorMode,let editing else { return }
        if toolWorkspace != .wiki {
            endEditorMode()
            editing.choosePointerTool(.select)
            openTools(.wiki)
        }
        if let identifier,let entry = editing.exportMaterials?.guide?.entry(identifier) { wiki.open(entry) }
    }

    @discardableResult func openWikiURL(_ url: URL) -> Bool {
        guard let title = WikiArticle.title(from: url) else { return false }
        if let source = leaveIsolatedWorkspaceForMainMode() { return source.openWikiURL(url) }
        guard canChangeEditorMode else {
            editing?.statusModel.showActionError("Wait for the current operation before opening Wiki")
            return true
        }
        openWiki()
        wiki.open(title: title,guide: editing?.exportMaterials?.guide)
        return true
    }
}

struct WikiWorkspace: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    let height: CGFloat
    @Environment(\.workspaceToolRailActive) private var toolRailActive

    private var entry: ResourceGuide.Entry? { editing.exportMaterials?.guide?.entry(session.wiki.entryID ?? "") }

    var body: some View {
        @Bindable var wiki = session.wiki
        let headerHeight = Appearance.controlHeight+Appearance.grid*2
        let footerHeight = Appearance.statusHeight
        VStack(alignment: .leading,spacing: 0) {
            if !toolRailActive { PointerTools(editing: editing,session: session).buttons.padding(.horizontal,8).padding(.vertical,4) }
            PixelActionGroup {
                IconActionButton("list.bullet",title: "Wiki index",detail: "Browse the local resource reference.") { wiki.showIndex() }
                IconActionButton("arrow.up.right.square",title: "Open current wiki article on the web",detail: "Open Minecraft Wiki in the browser for more details and current information.",disabledReason: wiki.webURL(in: editing.exportMaterials?.guide) == nil ? "Choose a resource with a wiki article first" : nil) {
                    wiki.browse(guide: editing.exportMaterials?.guide) { NSWorkspace.shared.open($0) }
                }
                if let source = entry?.source {
                    Link(destination: source) { ActionIcon("link").frame(width: 20,height: 20) }
                        .buttonStyle(PixelButtonStyle(horizontalPadding: 4)).accessibilityLabel("Read Minecraft source")
                        .hoverHint("Minecraft source\nOpen the source for this local description in the browser.")
                }

                IconActionButton("arrow.backward",title: "Back · Esc",detail: "Return to the previous local reference or resource index.",
                    disabledReason: wiki.canGoBack ? nil : "Already at the Wiki index. Esc returns to Select.") { wiki.goBack() }
            }.padding(.horizontal,8)
            if wiki.selectedTitle == nil {
                if let browser = wiki.index {
                    ResourceBrowser(browser: browser,selected: "",showsHeader: false,embedded: true,showsNames: true,allows3DPreviews: false,choose: { wiki.open($0) })
                } else { Text("Loading local resources…").font(Appearance.note).padding(8).frame(maxHeight: .infinity,alignment: .topLeading) }
            } else {
                ContentSizedScrollView(maximumHeight: max(44,height-headerHeight-footerHeight-(toolRailActive ? 0 : headerHeight+Appearance.grid*2))) {
                    VStack(alignment: .leading,spacing: 10) {
                        if let entry { WikiLocalReference(entry: entry,kind: wiki.entryKind,materials: editing.exportMaterials).id((wiki.entryKind ?? "")+"|"+entry.id) }
                        else { Text("The local reference for "+(wiki.selectedTitle ?? "this resource")+" is being prepared.").font(Appearance.note) }
                    }.padding(8).frame(maxWidth: .infinity,alignment: .leading)
                }
            }
            Text("Local reference · Full wiki in preparation").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                .padding(.horizontal,8).frame(height: footerHeight)
        }.frame(width: Appearance.panelWidth,height: wiki.selectedTitle == nil ? height : nil,alignment: .topLeading).background(Appearance.paper)
            .task(id: editing.exportMaterials?.fingerprint) { wiki.prepareIndex(materials: editing.exportMaterials) }
    }
}

private struct WikiLocalReference: View {
    let entry: ResourceGuide.Entry
    let kind: String?
    let materials: MaterialLibrary?
    @State private var preview = CatalogPreview()

    private var reference: ResourceGuide.Entry {
        ResourceGuide.Entry(id: entry.id,name: entry.name,kinds: entry.kinds,
            description: entry.description.isEmpty ? entry.groupDescription ?? "The detailed reference for this resource is being prepared." : entry.description,
            tags: [],properties: [:],facts: Array(entry.facts.prefix(6)),source: entry.source)
    }

    var body: some View {
        VStack(alignment: .leading,spacing: 10) {
            Text(entry.name).font(Appearance.body).fixedSize(horizontal: false,vertical: true).hoverHint(entry.id)
            HStack(alignment: .top,spacing: 8) {
                ResourceReferencePreview(entry: entry,materials: materials,preview: preview,kind: kind)
                Text(reference.description).font(Appearance.note).fixedSize(horizontal: false,vertical: true).textSelection(.enabled)
                    .frame(maxWidth: .infinity,alignment: .leading)
            }
            ResourceGuideCard(entry: reference,showsSummary: false,materials: materials,showsLinks: false,showsBlockStates: false)
        }.frame(maxWidth: .infinity,alignment: .leading)
    }
}
