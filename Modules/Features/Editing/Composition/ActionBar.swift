import DataEditing
import Editing
import PixelUI
import Meshing
import MapsCore
import Minecraft
import WorldModel
import SwiftUI

struct ActionBar: View {
    @Bindable var editing: EditingSession
    @Bindable var placing: PlacementSession
    var session: DocumentSession?
    var compact = false

    init(editing: EditingSession,session: DocumentSession? = nil,compact: Bool = false) { self.editing = editing; placing = editing.placement; self.session = session; self.compact = compact }

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                if let session,session.scenePlayer.selected != nil,editing.brushModel.pointerTool == .select {
                    let primary = EditorCommand.primary(in: session)
                    let secondary: EditorCommand = session.entityTransform.hasPlayerPreview ? .apply : .redo
                    commandButton(primary).frame(maxWidth: .infinity)
                    commandButton(secondary).frame(maxWidth: .infinity)
                    Button { Task { await session.entityTransform.savePlayer(in: session) } } label: {
                        if compact { Image(systemName: "square.and.arrow.down") } else { Text("Save player") }
                    }.disabled(session.players.busy || editing.busy || session.scenePlayer.selected?.canSave != true).frame(width: compact ? 28 : 120).hoverHint(playerSaveRestriction(for: session.scenePlayer.selected) ?? "Save this player's profile").accessibilityLabel("Save player")
                } else {
                let primary = session.map { EditorCommand.primary(in: $0) } ?? EditorCommand.primary(in: editing)
                commandButton(primary)
                    .frame(maxWidth: .infinity)
                ForEach([EditorCommand.redo,.apply,.save],id: \.self) { command in
                    commandButton(command)
                        .frame(maxWidth: .infinity)
                }
                }
            }.buttonStyle(PixelButtonStyle(expands: true)).frame(height: Appearance.controlHeight)
            if !compact { HStack(alignment: .top,spacing: 4) {
                Text(status).font(Appearance.note).lineLimit(2).truncationMode(.tail)
                .fixedSize(horizontal: false,vertical: true)
                .frame(maxWidth: .infinity,alignment: .topLeading).hoverHint(status)
                if let session,editing.objectModel.drafts.isDirty {
                    Button("Drafts \(editing.objectModel.drafts.dirtyCount)") { session.reviewNBTDrafts() }
                        .buttonStyle(PixelButtonStyle()).disabled(!session.canReviewNBTDrafts)
                } else if let session {
                    ChangedFilesButton(session: session,editing: editing,players: session.players)
                }
            }.frame(minHeight: 28,maxHeight: 28,alignment: .topLeading) }
        }.font(compact ? Appearance.note : Appearance.body).frame(width: compact ? 124 : Appearance.panelWidth-16,height: compact ? Appearance.controlHeight : Appearance.actionHeight)
    }

    private func commandButton(_ command: EditorCommand) -> some View {
        let reason: String?
        if let session { reason = command.disabledReason(in: session) }
        else { reason = command.disabledReason(in: editing) }
        return Button {
            if let session { command.perform(in: session) }
            else { command.perform(in: editing) }
        } label: {
            if compact { Image(systemName: command.symbol) } else { Text(command.title) }
        }.disabled(reason != nil).hoverHint((session.map { command.hint(in: $0) } ?? command.hint)+(reason.map { "\nUnavailable: "+$0 } ?? "")).accessibilityLabel(command.title)
    }

    private var status: String {
        if let session,session.scenePlayer.selected != nil,editing.brushModel.pointerTool == .select {
            return session.entityTransform.hasPlayerPreview ? "Player preview · Apply or Cancel" : [session.players.status,"Save player writes this profile"].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        let unsaved = editing.hasUnsavedChanges || session?.players.hasUnsavedChanges == true
        return [unsaved ? "Unsaved changes" : "Saved",editing.previewDetail,editing.statusModel.fileMessage,editing.statusModel.message]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var placement: some View {
        VStack(alignment: .leading,spacing: 4) {
            Text(editing.placementName).font(Appearance.body).lineLimit(1)
            ApplyModeToggle(editing: editing)
            if editing.preview?.isPlacement == true || editing.isStamping {
                HStack(spacing: 12) {
                    Text("Place")
                    Toggle("Blocks",isOn: Binding(get: { editing.preview?.placement?.blocks ?? editing.placement.blocks },set: { editing.setPlacement(blocks: $0) }))
                        .disabled(editing.busy || !editing.placement.creatures).hoverHint("Blocks, including chests and other block data")
                    Toggle("Entities",isOn: Binding(get: { editing.preview?.placement?.creatures ?? editing.placement.creatures },set: { editing.setPlacement(creatures: $0) }))
                        .disabled(editing.busy || !editing.placement.blocks).hoverHint("Place entities\nInclude mobs, vehicles, dropped items, effects and their passengers in this copy.")
                }
            }
            if editing.isStamping {
                HStack {
                    Text("Duplicate").font(Appearance.body)
                    Spacer()
                    Button("Done") { editing.placement.stopStamping(); editing.statusModel.message = "Duplication stopped" }
                        .hoverHint("Finish duplication · Esc\nStop placing copies. Previously accepted copies stay in the document and can be undone.")
                }
                Stepper("Spacing: \(placing.spacing)",value: $placing.spacing,in: 1...512)
                    .hoverHint("Copy spacing\nSet the distance in blocks between repeated copies while dragging.")
                PanelNote(editing.brushModel.applyImmediately ? "Click or drag to place copies. Undo reverses each copy." : "Click to preview a copy, then Apply or Cancel.")
            } else {
                Toggle("Follow cursor",isOn: $placing.followsCursor)
                    .hoverHint("Follow cursor\nMove the placement preview with the pointed surface. Turn off to keep a fixed destination while inspecting it.")
                PanelNote(editing.brushModel.applyImmediately ? "Click to apply the placement. Undo reverses it." : "Click to fix the preview, then Apply. Esc or Cancel discards it.")
                HStack {
                    Text("To")
                    ForEach(BlockAxis.allCases,id: \.self) { axis in
                        if editing.preview?.placement?.clipboard.isEntityOnly == true {
                            TextField(axis.rawValue,value: entityDestination(axis),format: .number.precision(.fractionLength(0...3))).modifier(PixelTextFieldAppearance()).onSubmit { editing.confirmPlacement() }
                        } else {
                            TextField(axis.rawValue,value: destination(axis),formatter: Formatter.blockCoordinate).modifier(PixelTextFieldAppearance()).onSubmit { editing.confirmPlacement() }
                        }
                    }
                }.disabled(editing.busy)
            }
        }
    }

    private func entityDestination(_ axis: BlockAxis) -> Binding<Double> {
        Binding { editing.preview?.placement?.position[axis.index] ?? 0 } set: { value in
            editing.setPlacementCoordinate(axis,to: value)
        }
    }

    private func destination(_ axis: BlockAxis) -> Binding<Int> {
        Binding {
            let p = editing.preview?.selection.lower ?? BlockPosition.zero
            return p[axis]
        } set: { value in
            editing.setPlacementCoordinate(axis,to: Double(value))
        }
    }
}

extension Formatter {
    @MainActor static let blockCoordinate: NumberFormatter = {
        let value = NumberFormatter()
        value.numberStyle = .decimal; value.usesGroupingSeparator = false
        value.minimum = NSNumber(value: WorldLimits.horizontal.lowerBound); value.maximum = NSNumber(value: WorldLimits.horizontal.upperBound)
        return value
    }()
}
