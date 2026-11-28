import Assets
import Concurrency
import DataEditing
import DataUI
import Document
import Editing
import Formats
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct SelectionInformationPanel: View {
    @Bindable var editing: EditingSession
    let session: DocumentSession
    @ObservedObject private var players: PlayerSession

    init(editing: EditingSession, session: DocumentSession) {
        self.editing = editing
        self.session = session
        players = session.players
    }
    private struct Request: Equatable {
        let target: SelectionInspectorTarget
        let revision: UInt64
        let playerRevision: UInt64
        let profileRevision: UInt64
        let attempt: Int
    }
    private struct AnalysisRequest: Equatable {
        let source: Request
        let materials: UUID?
        let ready: Bool
    }
    @State private var information: SelectionInstanceInformation?
    @State private var informationSource: Request?
    @State private var failure = ""
    @State private var attempt = 0
    private var request: Request {
        Request(
            target: SelectionInspectorTarget(editing: editing, player: session.scenePlayer.selected?.id),
            revision: session.scenePlayer.selected == nil ? editing.documentRevision : 0, playerRevision: session.scenePlayer.revision,
            profileRevision: session.scenePlayer.selected == nil ? 0 : players.revision, attempt: attempt)
    }
    private var region: Bool {
        session.scenePlayer.selected == nil && editing.selectedEntity == nil && editing.selectedGroup == nil
            && (editing.virtualStructure != nil || (editing.selection?.volume ?? 0) > 1)
    }

    var body: some View {
        let source = request
        VStack(alignment: .leading, spacing: 8) {
            if region {
                if let bounds = editing.virtualStructure?.value.selection(at: .zero) ?? editing.selection {
                    let size = bounds.dimensions
                    Text("Bounds \(size.x) × \(size.y) × \(size.z) · \(bounds.volume.formatted()) cells").font(Appearance.note).textSelection(.enabled)
                    ReferenceFactRow("Origin") { Text("X \(bounds.lower.x) · Y \(bounds.lower.y) · Z \(bounds.lower.z)") }
                }
                if let result = editing.currentAnalysis {
                    SelectionAnalysisPanel(
                        result: result, materials: editing.exportMaterials, openResource: { resource in if request == source { session.openWiki(resource) } })
                } else {
                    if let composition = editing.currentSelectionComposition {
                        SelectionCompositionPanel(
                            value: composition.value, materials: editing.exportMaterials,
                            openResource: { resource in if request == source { session.openWiki(resource) } })
                    }
                    if editing.analyzingSelection {
                        ProgressView("Analyzing connected blocks and enclosed spaces…").font(Appearance.note)
                    } else {
                        Text(editing.currentAnalysisFailure ?? "Analysis is not ready for this selection.").font(Appearance.note).fixedSize(
                            horizontal: false, vertical: true)
                        TextActionButton("Retry analysis", detail: "Read this same selection again and recompute its analysis.") {
                            if request == source { editing.analyzeSelection(reportStatus: false) }
                        }.disabled(
                            editing.busy || editing.fileBusy)
                    }
                }
            } else if informationSource == request {
                if !failure.isEmpty {
                    Text(failure).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                    TextActionButton("Retry", detail: "Read this same selected instance again.") {
                        guard request == source else { return }
                        attempt &+= 1
                        if session.scenePlayer.selected == nil, editing.selectedEntity == nil, editing.selectedGroup == nil, editing.selection?.volume == 1 {
                            editing.reloadSelectionInformation()
                        }
                    }.disabled(editing.busy || editing.fileBusy || session.closing)
                }
                if let information {
                    ForEach(Array(information.facts.enumerated()), id: \.offset) { _, fact in
                        ReferenceFactRow(fact.title) { Text(fact.text).textSelection(.enabled) }
                    }
                    if let resource = information.resource {
                        IconActionButton(
                            "book", title: "Read Wiki", detail: "Open the exact resource article. Instance data stays in this document.",
                            enabled: session.canChangeEditorMode
                        ) {
                            guard request == source else { return }
                            session.openWiki(resource)
                        }
                    }
                }
            } else {
                ProgressView("Reading current instance data…").font(Appearance.note)
            }
            if session.scenePlayer.selected != nil {
                PanelNote("These are the loaded saved profile values. Save player accepts changes from Properties, Inventory, Fields and Raw NBT.")
            } else if editing.preview != nil {
                PanelNote("Preview changes are not included in the current document values above.")
            }
            dataActions
        }.frame(maxWidth: .infinity, alignment: .leading)
            .task(id: request) { await load(request) }
            .task(id: AnalysisRequest(source: request, materials: editing.exportMaterials?.identity, ready: !editing.busy && !editing.fileBusy)) {
                if region, !editing.busy, !editing.fileBusy { editing.analyzeSelection(reportStatus: false, automatically: true) }
            }
    }

    private var dataActions: some View {
        let source = request
        return PixelActionGroup {
            ForEach([DataEditorTab.properties, .inventory, .fields, .nbt], id: \.self) { tab in
                IconActionButton(
                    tab == .properties
                        ? "slider.horizontal.3"
                        : tab == .inventory ? "shippingbox" : tab == .fields ? "list.bullet.indent" : "chevron.left.forwardslash.chevron.right",
                    title: tab == .nbt ? "Raw NBT" : tab.rawValue, detail: "Open \(tab.rawValue) for this same selection.",
                    disabledReason: WorkspaceCommand.editData.disabledReason(in: session)
                ) {
                    guard request == source else { return }
                    if session.scenePlayer.selected != nil {
                        session.editSelectedPlayer(tab: tab)
                    } else {
                        session.openDataEditor(entities: editing.selectedGroup != nil || editing.selectedEntity != nil || region, tab: tab)
                    }
                }
            }
        }
    }

    private func load(_ source: Request) async {
        guard !region, !editing.retired, !session.closing else { return }
        informationSource = nil
        information = nil
        failure = ""
        do {
            let root: NBT
            let state: BlockState?
            let entities: Bool
            let player = session.scenePlayer.selected
            let version: Int
            if let selected = player {
                guard let player = players.storedProfile(for: selected.id) else {
                    throw WorldError.invalid("The selected saved profile is unavailable; choose it again in Players")
                }
                root = player.player
                state = nil
                entities = false
                version = player.dataVersion
            } else if let selected = editing.entityDataRequest, selected.isEntityTarget {
                let captured = try await editing.document.readEntities(selected)
                guard captured.revision == source.revision else { return }
                root = .compound([
                    "Entities": .list(
                        type: 10,
                        try EntityTree.translated(captured.entities, by: selected.selection.lower.vector, dataVersion: captured.dataVersion, scope: .entity))
                ])
                state = nil
                entities = true
                version = captured.dataVersion
            } else if let selected = editing.selectionRequest {
                let captured = try await editing.document.readSelection(selected)
                guard captured.revision == source.revision else { return }
                root = captured.value.objects.first?.data ?? .compound([:])
                state = captured.value.state(.zero)
                entities = false
                version = captured.value.dataVersion
            } else {
                return
            }
            let value = try await WorkPool.inventory.runCancellable { check in
                try check()
                return try SelectionInstanceInformation.read(root, entities: entities, player: player != nil, state: state, dataVersion: version)
            }
            guard !Task.isCancelled, !editing.retired, !session.closing, request == source else { return }
            information = value
            informationSource = source
        } catch is CancellationError {} catch {
            guard !Task.isCancelled, !editing.retired, !session.closing, request == source else { return }
            failure = "Unable to read this selection: " + error.localizedDescription
            informationSource = source
            session.issues.report(failure)
        }
    }
}
