import Assets
import Concurrency
import DataUI
import Document
import Editing
import Minecraft
import PixelUI
import WorldModel
import SwiftUI

enum ScenePaletteTab: String,CaseIterable,Sendable {
    case blocks = "Blocks",entities = "Entities",items = "Items",effects = "Effects"
    var kind: IndividualKind { self == .blocks ? .block : self == .items ? .item : .entity }
    func accepts(_ entry: ResourceGuide.Entry) -> Bool {
        if self == .effects { return IndividualEntityGroup.technical.matches(entry.id) }
        return entry.id != "minecraft:player" && (self != .entities || entry.id != "minecraft:item")
    }
}

struct ScenePalette: View {
    let session: DocumentSession
    @State private var tab = ScenePaletteTab.blocks
    @State private var browsers: [ScenePaletteTab: ResourceBrowserSession]

    init(session: DocumentSession) {
        self.session = session
        _browsers = State(initialValue: Dictionary(uniqueKeysWithValues: ScenePaletteTab.allCases.map { tab in
            (tab,ResourceBrowserSession(materials: session.editing?.exportMaterials,kind: tab.kind.resourceKind,accepts: { tab.accepts($0) }))
        }))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(session.isWorkshop ? "Build structure" : "Add to world")
                Spacer(minLength: 0)
                Button { session.paletteShown = false } label: { Image(systemName: "xmark") }.frame(width: 28).help("Close palette · Esc")
            }.padding(.horizontal,12).padding(.top,8)
            HStack(spacing: 4) {
                ForEach(ScenePaletteTab.allCases,id: \.self) { value in
                    Button(value.rawValue) { tab = value }.buttonStyle(PixelButtonStyle(expands: true,selected: value == tab))
                }
            }.padding(.horizontal,12).padding(.top,8)
            if let browser = browsers[tab] {
                ResourceBrowser(browser: browser,selected: tab == .blocks ? session.editing?.materialModel.blockIdentifier ?? "" : "",showsHeader: false) { entry in
                    session.choosePalette(entry.id,kind: tab.kind)
                }.id(tab)
            }
        }.font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }
}

extension DocumentSession {
    var canChoosePalette: Bool {
        canNavigateWorkspace && sheet == nil && editing?.busy == false && editing?.fileBusy == false && editing?.preview == nil && editing?.brushModel.strokeActive == false
    }

    func openPalette() {
        guard canChoosePalette else { return }
        showWorkspace(.scene); startSelecting(); paletteShown = true
    }

    func choosePalette(_ identifier: String,kind: IndividualKind) {
        guard canChoosePalette,kind != .player,let editing else { return }
        paletteShown = false
        let version = editing.structure?.clipboard.dataVersion ?? editing.worldDataVersion ?? MinecraftTarget.dataVersion
        palettePlacement.start { [self] ticket in
            do {
                let template = try await editing.files.run { try IndividualTemplate.create(kind: kind,identifier: identifier,dataVersion: version) }
                guard palettePlacement.accepts(ticket),self.editing === editing,canChoosePalette,showsScene else { return }
                if kind == .block {
                    editing.chooseMaterial(template.state.identifier)
                    editing.brushModel.placeBlocks = true
                    choosePointerTool(.paint)
                } else {
                    let value = try await editing.files.run { try template.clipboard() }
                    guard palettePlacement.accepts(ticket),self.editing === editing,canChoosePalette,showsScene else { return }
                    showWorkspace(.scene)
                    try editing.placeIndividual(value)
                    startSelecting()
                }
            } catch is CancellationError {}
            catch { if palettePlacement.accepts(ticket) { editing.fail(error) } }
        }
    }
}
