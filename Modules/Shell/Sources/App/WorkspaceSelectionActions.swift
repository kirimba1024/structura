import DataUI
import Document
import Editing
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct SelectionActionsContext {
    let id = UUID()
    let target: SelectionInspectorTarget
    let origin: CGPoint
    var showsTransform = false
}

enum SelectionActionsLayout {
    static func fitted(_ rect: CGRect, in bounds: CGRect) -> CGRect {
        let width = min(rect.width, bounds.width)
        let height = min(rect.height, bounds.height)
        return CGRect(
            x: max(bounds.minX, min(rect.minX, bounds.maxX - width)),
            y: max(bounds.minY, min(rect.minY, bounds.maxY - height)), width: width, height: height)
    }

    static func frame(near target: CGRect?, size: CGSize, in bounds: CGRect, excluding: [CGRect]) -> CGRect {
        let target = target ?? CGRect(x: bounds.midX, y: bounds.midY, width: 0, height: 0)
        let candidates = [
            CGRect(x: target.maxX + 8, y: target.minY, width: size.width, height: size.height),
            CGRect(x: target.minX - size.width - 8, y: target.minY, width: size.width, height: size.height),
            CGRect(x: target.midX - size.width / 2, y: target.maxY + 8, width: size.width, height: size.height),
            CGRect(x: target.midX - size.width / 2, y: target.minY - size.height - 8, width: size.width, height: size.height),
        ].map { fitted($0, in: bounds) }
        func score(_ rect: CGRect) -> CGFloat {
            func area(_ other: CGRect) -> CGFloat {
                let overlap = rect.intersection(other)
                return overlap.isNull ? 0 : overlap.width * overlap.height
            }
            return area(target) * 4 + excluding.reduce(0) { $0 + area($1) }
        }
        return candidates.min { score($0) < score($1) } ?? fitted(CGRect(origin: bounds.origin, size: size), in: bounds)
    }
}

extension DocumentSession {
    var selectionActionsWidth: CGFloat {
        guard let editing else { return 236 }
        if editing.selectedEntity != nil || editing.selectedGroup != nil || scenePlayer.selected != nil { return 300 }
        return editing.virtualStructure == nil ? 236 : 172
    }

    var selectionActionsTarget: SelectionInspectorTarget? {
        guard acceptsSceneInput, canPickScene, !isFlying, dataEditor == nil, toolWorkspace == nil, hasSelection, let editing else { return nil }
        return SelectionInspectorTarget(editing: editing, player: scenePlayer.selected?.id)
    }

    var currentSelectionActions: SelectionActionsContext? {
        guard let selectionActions, selectionActions.target == selectionActionsTarget else { return nil }
        return selectionActions
    }

    func selectionActionsProjection(size: CGSize) -> CGRect? {
        guard let editing else { return nil }
        let box: OutlineBox?
        if let shape = scenePlayer.selectedShape ?? editing.previewShape ?? editing.selectionModel.selectedShape,
            scenePlayer.selected != nil || editing.selectedEntity != nil
        {
            box = OutlineBox(lower: shape.lower, upper: shape.upper)
        } else if let entity = scenePlayer.selectedEntity ?? editing.sceneEntity ?? editing.selectedEntity {
            box = EntityBounds.box(entity).map { OutlineBox(lower: $0.lower, upper: $0.upper) }
        } else {
            let virtual = editing.virtualStructure.flatMap { value in value.origin.map { value.value.selection(at: $0) } }
            box = (editing.presentedPreview?.proposal.extent ?? editing.displayedGroup?.bounds ?? virtual ?? editing.selection).map {
                OutlineBox(lower: $0.lower.vector, upper: $0.upper.vector + SIMD3(repeating: 1))
            }
        }
        guard let box else { return nil }
        let presented = cameraPresentation
        let camera = CameraSnapshot(
            position: presented.position, forward: presented.forward, aspect: Float(max(1, size.width) / max(1, size.height)), inputAt: nil)
        return SceneTargetLabelLayout.project(box, camera: camera, size: size)
    }

    func toggleSelectionActions() {
        if currentSelectionActions != nil {
            closeSelectionActions()
            return
        }
        guard let target = selectionActionsTarget else {
            editing?.statusModel.message = "Select a block, region or entity, then right-click or press I for selection actions."
            return
        }
        let bounds = sceneControlBounds(CGRect(origin: .zero, size: sceneViewportSize))
        let frame = SelectionActionsLayout.frame(
            near: selectionActionsProjection(size: sceneViewportSize), size: CGSize(width: selectionActionsWidth, height: 220), in: bounds,
            excluding: sceneOverlayFrames.filter { !$0.key.hasPrefix("overlay.selection-actions") }.map(\.value))
        selectionActions = SelectionActionsContext(target: target, origin: frame.origin)
    }

    func closeSelectionActions() { selectionActions = nil }
}

struct WorkspaceSelectionActions: View {
    @Bindable var session: DocumentSession
    let editing: EditingSession
    @State private var panelHeight: CGFloat = 220

    var body: some View {
        GeometryReader { geometry in
            let bounds = session.sceneControlBounds(CGRect(origin: .zero, size: geometry.size))
            let selection = session.selectionActionsTarget
            let target = selection == nil ? nil : session.selectionActionsProjection(size: geometry.size)
            if selection != nil, let target {
                let button = SelectionActionsLayout.frame(
                    near: target, size: CGSize(width: 28, height: 28), in: bounds,
                    excluding: session.sceneOverlayFrames.filter { $0.key != "overlay.selection-actions.button" }.map(\.value))
                Button {
                    session.toggleSelectionActions()
                } label: {
                    ActionIcon("list.bullet").font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white).shadow(color: .black, radius: 1)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Selection actions").accessibilityValue(session.currentSelectionActions == nil ? "Closed" : "Open")
                    .hoverHint("Selection actions · I\nOpen actions and exact values for this selection. Right-click opens the same menu.")
                    .workspaceToolFrame("overlay.selection-actions.button")
                    .position(x: button.midX, y: button.midY)
            }
            if let context = session.currentSelectionActions, context.showsTransform {
                let availableHeight = max(44, bounds.maxY - max(bounds.minY, context.origin.y))
                let frame = SelectionActionsLayout.fitted(
                    CGRect(origin: context.origin, size: CGSize(width: session.selectionActionsWidth, height: min(panelHeight, availableHeight))), in: bounds)
                if let target {
                    let end = CGPoint(x: max(frame.minX, min(target.midX, frame.maxX)), y: max(frame.minY, min(target.midY, frame.maxY)))
                    let start = CGPoint(x: max(target.minX, min(end.x, target.maxX)), y: max(target.minY, min(end.y, target.maxY)))
                    Path { path in
                        path.move(to: start)
                        path.addLine(to: end)
                    }.stroke(Appearance.muted, lineWidth: 1).allowsHitTesting(false)
                }
                SelectionPositionPanel(session: session, editing: editing, target: context.target, maximumHeight: availableHeight)
                    .id(context.target).frame(width: min(session.selectionActionsWidth, bounds.width)).fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { panelHeight = $0 }
                    .background(Appearance.paper).border(Appearance.muted).contentShape(Rectangle())
                    .workspaceToolFrame("overlay.selection-actions.panel")
                    .position(x: frame.midX, y: frame.midY)
            } else if let context = session.currentSelectionActions {
                SelectionMenuPresenter(session: session, context: context)
                    .frame(width: 1, height: 1).position(context.origin).allowsHitTesting(false)
            }
        }.environment(\.pixelOverlayControls, true)
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { session.sceneViewportSize = $0 }
            .onChange(of: session.selectionActionsTarget) { _, target in
                if session.selectionActions?.target != target { session.closeSelectionActions() }
            }
            .onDisappear { session.closeSelectionActions() }
    }
}

struct SelectionPositionPanel: View {
    let session: DocumentSession
    let editing: EditingSession
    let target: SelectionInspectorTarget
    let maximumHeight: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(editing.selectedGroup == nil ? "Position and rotation" : "Group position").font(Appearance.note)
                Spacer(minLength: 4)
                IconActionButton("xmark", title: "Close position controls", detail: "Keep the selected object and its pending changes.") {
                    session.closeSelectionActions()
                }
            }.padding(8)
            ContentSizedScrollView(maximumHeight: max(28, maximumHeight - 44)) {
                if editing.selectedGroup != nil {
                    EntityGroupPanel(editing: editing, session: session, target: target, compact: true).padding(8)
                } else {
                    EntityTransformPanel(session: session, compact: true, target: target).padding(8)
                }
            }
        }.disabled(session.selectionActionsTarget != target)
            .environment(\.workspaceToolFrameScope, "overlay.selection-actions.controls.")
            .accessibilityElement(children: .contain).accessibilityLabel("Selection position")
    }
}
