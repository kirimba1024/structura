import Assets
import Concurrency
import DataUI
import Document
import Editing
import Minecraft
import PixelUI
import WorldModel
import Meshing
import SwiftUI

enum ScenePaletteTab: String,CaseIterable,Sendable {
    case blocks = "Blocks",entities = "Entities",items = "Items",effects = "Effects"
    init(entity identifier: String) {
        self = identifier == "minecraft:item" ? .items : EntityEffect.supports(identifier) ? .effects : .entities
    }
    init(clipboard: BlockClipboard) {
        guard clipboard.isEntityOnly else { self = .blocks; return }
        let tabs = (clipboard.entities ?? []).map { Self(entity: $0["id"]?.text ?? "") }
        self = tabs.allSatisfy { $0 == .items } ? .items : tabs.allSatisfy { $0 == .effects } ? .effects : .entities
    }
    var kind: IndividualKind { self == .blocks ? .block : self == .items ? .item : .entity }
    var prompt: String {
        switch self {
        case .blocks: "Choose a block"
        case .entities: "Choose an entity"
        case .items: "Choose an item"
        case .effects: "Choose an effect"
        }
    }
    func accepts(_ entry: ResourceGuide.Entry) -> Bool {
        if self == .effects { return EntityEffect.supports(entry.id) }
        return entry.id != "minecraft:player" && (self != .entities || entry.id != "minecraft:item")
    }
}

struct ScenePalette: View {
    let session: DocumentSession
    var embedded = false
    private var tab: ScenePaletteTab { session.paletteTab }
    @State private var browsers: [ScenePaletteTab: ResourceBrowserSession]

    init(session: DocumentSession,embedded: Bool = false) {
        self.session = session; self.embedded = embedded
        _browsers = State(initialValue: Dictionary(uniqueKeysWithValues: ScenePaletteTab.allCases.map { tab in
            (tab,ResourceBrowserSession(materials: session.editing?.exportMaterials,kind: tab.kind.resourceKind,accepts: { tab.accepts($0) }))
        }))
    }

    var body: some View {
        VStack(spacing: 0) {
            if !embedded { HStack {
                Text(session.isWorkshop ? "Build structure" : "Add to world")
                Spacer(minLength: 0)
                IconActionButton("xmark",title: "Close palette · Esc",detail: "Return to Select in this document. Closing the catalog does not add its selected resource.") { session.choosePointerTool(.select) }
            }.padding(.horizontal,12).padding(.top,8) }
            HStack(spacing: 4) {
                ForEach(ScenePaletteTab.allCases,id: \.self) { value in
                    IconActionButton(value == .blocks ? "cube" : value == .entities ? "pawprint" : value == .items ? "shippingbox" : "sparkles",title: value.rawValue,
                        detail: value == .blocks ? "Choose a block to paint the active document." : value == .entities ? "Choose an entity to place in the active document." : value == .items ? "Choose an item stack to drop in the scene." : "Choose an effect with an approximate animated preview.",
                        enabled: session.canChangeEditorMode,selected: value == tab) { session.choosePaletteTab(value) }
                }
            }.padding(.horizontal,12).padding(.top,8)
            if tab == .effects {
                HStack(spacing: 4) {
                    Text("Visual previews").font(Appearance.note)
                    Spacer(minLength: 0)
                    IconActionButton(session.effectPlayback.paused ? "play.fill" : "pause.fill",title: session.effectPlayback.paused ? "Play effect previews" : "Pause effect previews",detail: "Approximate animation without game simulation. Playback does not change saved data.") { session.effectPlayback.toggle() }
                    IconActionButton("arrow.counterclockwise",title: "Restart effect previews",detail: "Play the approximate effect animations again from the beginning. Saved data stays unchanged.") { session.effectPlayback.restart() }
                }.padding(.horizontal,8).padding(.top,4)
                    .hoverHint("Effect previews\nApproximate animation without game simulation. Playback does not change saved data.")
            }
            if let browser = browsers[tab] {
                ResourceBrowser(browser: browser,selected: tab == .blocks ? (session.editing?.materialModel.blockIdentifier ?? "").components(separatedBy: "[")[0] : "",showsHeader: false,embedded: embedded,canChoose: session.canChoosePalette) { entry in
                    session.choosePalette(entry.id,kind: tab.kind)
                }.id(tab)
            }
        }.font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }
}

extension DocumentSession {
    var palettePrompt: String? {
        paintCatalogShown && paletteTab != .blocks && editing?.isStamping != true && editing?.preview?.isPlacement != true ? paletteTab.prompt : nil
    }

    func choosePaletteTab(_ tab: ScenePaletteTab) {
        guard tab != paletteTab || !paintCatalogShown else { return }
        _ = beginPaintPlacement(tab)
    }

    @discardableResult func beginPaintPlacement(_ tab: ScenePaletteTab) -> Bool {
        guard canChangeEditorMode,let editing else { return false }
        endEditorMode()
        paletteTab = tab
        showWorkspace(.scene(.paint))
        editing.hoverBrush(at: nil)
        revealSidePanels()
        startSelecting()
        return true
    }

    var canChoosePalette: Bool {
        canNavigateWorkspace && sheet == nil && editing?.busy == false && editing?.fileBusy == false && editing?.preview == nil && editing?.brushModel.strokeActive == false
    }

    func openPalette() {
        guard canChangeEditorMode else { return }
        choosePointerTool(.paint)
    }

    func choosePalette(_ identifier: String,kind: IndividualKind) {
        guard canChoosePalette,kind != .player,let editing else { return }
        let tab: ScenePaletteTab = kind == .block ? .blocks : kind == .item ? .items : .init(entity: identifier)
        guard beginPaintPlacement(tab) else { return }
        entityTransform.reset()
        let version = editing.structure?.clipboard.dataVersion ?? editing.worldDataVersion ?? MinecraftTarget.dataVersion
        let navigation = workspaceRevision
        palettePlacement.start { [self] ticket in
            do {
                let template = try await editing.files.run { try IndividualTemplate.create(kind: kind,identifier: identifier,dataVersion: version) }
                guard palettePlacement.accepts(ticket),self.editing === editing,workspaceRevision == navigation,canChoosePalette,paintCatalogShown,paletteTab == tab else { return }
                if kind == .block {
                    editing.chooseMaterial(identifier)
                } else {
                    let value = try await editing.files.run { try template.clipboard() }
                    guard palettePlacement.accepts(ticket),self.editing === editing,workspaceRevision == navigation,canChoosePalette,paintCatalogShown,paletteTab == tab else { return }
                    try editing.placeIndividual(value,stamping: true)
                    startSelecting()
                }
            } catch is CancellationError {}
            catch { if palettePlacement.accepts(ticket) { editing.fail(error) } }
        }
    }
}
