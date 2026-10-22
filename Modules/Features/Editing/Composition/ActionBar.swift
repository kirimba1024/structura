import DataEditing
import Editing
import PixelUI
import Meshing
import MapsCore
import Minecraft
import WorldModel
import SwiftUI

struct ActionBar: View {
    static let compactWidth: CGFloat = 220
    @Bindable var editing: EditingSession
    @Bindable var placing: PlacementSession
    var session: DocumentSession?
    var compact = false

    init(editing: EditingSession,session: DocumentSession? = nil,compact: Bool = false) { self.editing = editing; placing = editing.placement; self.session = session; self.compact = compact }

    var body: some View {
        if let session { PlayerActionBar(players: session.players) { controls } }
        else { controls }
    }

    private var controls: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                if let session,session.scenePlayer.selected != nil,editing.brushModel.pointerTool == .select {
                    let primary = EditorCommand.primary(in: session)
                    let secondary: EditorCommand = session.entityTransform.hasPlayerPreview ? .apply : .redo
                    commandButton(primary).frame(maxWidth: .infinity)
                    commandButton(secondary).frame(maxWidth: .infinity)
                    Button { Task { await session.entityTransform.savePlayer(in: session) } } label: {
                        Text("Save player")
                    }.disabled(session.players.busy || editing.busy || session.scenePlayer.selected?.canSave != true).frame(width: 124).hoverHint(playerSaveRestriction(for: session.scenePlayer.selected) ?? "Save this player's profile").accessibilityLabel("Save player")
                } else {
                let primary = session.map { EditorCommand.primary(in: $0) } ?? EditorCommand.primary(in: editing)
                commandButton(primary).frame(width: compact || primary == .undo ? 28 : 64)
                commandButton(.redo).frame(width: 28)
                commandButton(.apply).frame(width: compact ? 28 : 72)
                commandButton(.save).frame(maxWidth: .infinity)
                }
            }.buttonStyle(PixelButtonStyle(expands: true)).frame(height: Appearance.controlHeight)
            if !compact { HStack(alignment: .top,spacing: 4) {
                Text(status).font(Appearance.note).lineLimit(2).truncationMode(.tail)
                .fixedSize(horizontal: false,vertical: true)
                .frame(maxWidth: .infinity,alignment: .topLeading).hoverHint(status)
                if let session,editing.objectModel.drafts.isDirty || session.players.hasUnsavedChanges {
                    Button("Review \(editing.objectModel.drafts.dirtyCount+session.players.dirtyCount)") { session.reviewNBTDrafts() }
                        .buttonStyle(PixelButtonStyle()).disabled(!session.canReviewChanges)
                } else if let session {
                    ChangedFilesButton(session: session,editing: editing,players: session.players)
                }
            }.frame(minHeight: 28,maxHeight: 28,alignment: .topLeading) }
        }.font(compact ? Appearance.note : Appearance.body).frame(width: compact ? Self.compactWidth : Appearance.panelWidth-16,height: compact ? Appearance.controlHeight : Appearance.actionHeight)
    }

    private func commandButton(_ command: EditorCommand) -> some View {
        let reason: String?
        if let session { reason = command.disabledReason(in: session) }
        else { reason = command.disabledReason(in: editing) }
        let title = session.map { command.title(in: $0) } ?? command.title(in: editing)
        return Button {
            if let session { command.perform(in: session) }
            else { command.perform(in: editing) }
        } label: {
            if compact && command != .save || command == .undo || command == .redo { Image(systemName: command.symbol) }
            else { Text(title).lineLimit(1) }
        }.disabled(reason != nil).hoverHint((session.map { command.hint(in: $0) } ?? command.hint(in: editing))+(reason.map { "\nUnavailable: "+$0 } ?? "")).accessibilityLabel(title)
    }

    private var status: String {
        if let session,session.scenePlayer.selected != nil,editing.brushModel.pointerTool == .select {
            return session.entityTransform.hasPlayerPreview ? "Player preview · Apply or Cancel" : [session.players.status,"Save player writes this profile"].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        let owner = editing.structure == nil ? "World" : "Structure"
        let pending = editing.objectModel.drafts.dirtyCount
        let players = session?.players.dirtyCount ?? 0
        let saved = editing.statusModel.isDirty || editing.isNewStructure ? owner+" unsaved" : owner+" saved"
        return [saved,pending > 0 ? "\(pending) object draft\(pending == 1 ? "" : "s")" : "",
                players > 0 ? "\(players) player profile\(players == 1 ? "" : "s") unsaved" : "",
                editing.previewDetail,editing.statusModel.fileMessage,editing.statusModel.message]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var placement: some View {
        VStack(alignment: .leading,spacing: 4) {
            Text(editing.placementName).font(Appearance.body).lineLimit(1)
            if editing.preview?.placement?.clipboard.isEntityOnly == false || editing.isStamping {
                placementTransforms
            }
            if editing.preview?.isPlacement == true || editing.isStamping {
                HStack(spacing: 12) {
                    Text("Place")
                    Toggle("Blocks",isOn: Binding(get: { editing.preview?.placement?.blocks ?? editing.placement.blocks },set: { editing.setPlacement(blocks: $0) }))
                        .disabled(editing.busy || !editing.placement.creatures).hoverHint("Blocks, including chests and other block data")
                    Toggle("Entities",isOn: Binding(get: { editing.preview?.placement?.creatures ?? editing.placement.creatures },set: { editing.setPlacement(creatures: $0) }))
                        .disabled(editing.busy || !editing.placement.blocks).hoverHint("Place entities\nInclude mobs, vehicles, dropped items, effects and their passengers in this copy.")
                }
            }
            if let plan = editing.preview?.placement,plan.source == nil {
                PastePlacementOptions(editing: editing)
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
                Text((editing.pasteOptions.includeAir ? "Include air" : "Ignore air")+(editing.pasteOptions.filter.isEmpty ? " · No filter" : " · Filter: "+editing.pasteOptions.filter)).font(Appearance.note)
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

    var placementTransforms: some View {
        let unavailable = editing.preview?.isPlacement == true && !editing.isStamping && !editing.rotationAxes.contains(editing.transformAxis)
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                Picker("Rotation axis",selection: $editing.transformAxis) {
                    ForEach(BlockAxis.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 64).accessibilityLabel("Placement rotation axis")
                Button("Rotate 90°") { editing.transform(mirror: false) }.disabled(unavailable)
                    .hoverHint("Rotate placement · R / Shift-R\nTurn the preview around the rotation axis. R turns around Y; Shift-R turns back. Apply or a placement click accepts it."
                        + (unavailable ? "\nUnavailable: "+(editing.rotationWork.running ? "Checking this copy's supported axes" : "This copy cannot rotate around "+editing.transformAxis.rawValue+"; choose another axis") : ""))
            }
            HStack(spacing: 4) {
                Picker("Mirror axis",selection: $editing.mirrorAxis) {
                    Text("X (horizontal)").tag(BlockAxis.x)
                    Text("Z (horizontal)").tag(BlockAxis.z)
                    Text("Y (vertical)").tag(BlockAxis.y)
                }.labelsHidden().frame(width: 144).accessibilityLabel("Placement mirror axis")
                Button("Mirror") { editing.transform(mirror: true) }
                    .hoverHint("Mirror placement\nX or Z reflects horizontally; Y flips top and bottom. The rotation axis is separate. The source stays unchanged until Apply.")
            }
        }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.fileBusy)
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

private struct PlayerActionBar<Content: View>: View {
    @ObservedObject var players: PlayerSession
    @ViewBuilder var content: () -> Content
    var body: some View { content() }
}

extension Formatter {
    @MainActor static let blockCoordinate: NumberFormatter = {
        let value = NumberFormatter()
        value.numberStyle = .decimal; value.usesGroupingSeparator = false
        value.minimum = NSNumber(value: WorldLimits.horizontal.lowerBound); value.maximum = NSNumber(value: WorldLimits.horizontal.upperBound)
        return value
    }()
}


private struct PastePlacementOptions: View {
    @Bindable var editing: EditingSession
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            Text(editing.pasteOptions.summary).font(Appearance.note).lineLimit(2)
                .frame(height: 28,alignment: .topLeading).hoverHint("Current paste options\n"+editing.pasteOptions.summary)
            HStack(spacing: 4) {
                Toggle("Include air",isOn: Binding(get: { editing.preview?.placement?.includeAir ?? editing.pasteOptions.includeAir },set: { value in
                    var options = editing.pasteOptions; options.includeAir = value
                    do { try editing.updatePasteOptions(options) } catch { editing.fail(error) }
                })).disabled(editing.preview?.placement?.blocks != true)
                Spacer(minLength: 0)
                Button("Options…") { shown = true }
                    .hintPopover(isPresented: $shown) { PasteOptionsEditor(editing: editing) { shown = false } }
                Button { editing.resetPasteOptions() } label: { Image(systemName: "arrow.counterclockwise") }
                    .frame(width: 28).accessibilityLabel("Reset paste options")
                    .hoverHint("Reset paste options\nRestore one complete copy, include air and both content types. The preview keeps its position and rotation.")
            }.disabled(editing.busy || editing.fileBusy)
        }
    }
}
