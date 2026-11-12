import Assets
import DataUI
import Document
import Editing
import MapsCore
import Meshing
import PixelUI
import Rendering
import SwiftUI
import Voxel
import WorldModel

struct SceneTargetLabels: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession

    var body: some View {
        GeometryReader { geometry in
            let captions = captions(size: geometry.size)
            ForEach(Array(captions.enumerated()), id: \.offset) { _, caption in
                HStack(alignment: .top, spacing: 4) {
                    let width = caption.rect.width - (caption.animation ? 32 : 0)
                    EntityStatusCard(
                        status: caption.status, materials: editing.exportMaterials, selected: caption.selected, availableWidth: width,
                        inspectEffect: { session.inspection.highlightedEffect = $0 }, retainTarget: { session.inspection.presentingDetails = $0 }
                    ).frame(width: width)
                    if caption.animation { SceneEntityAnimationButton(session: session, editing: editing) }
                }
                .frame(width: caption.rect.width, height: caption.rect.height).position(x: caption.rect.midX, y: caption.rect.midY)
            }
            if session.cursorMode, session.inspection.entity == nil, editing.brushModel.pointerTool == .select,
                !session.entityDrag.isDragging, editing.preview == nil, !editing.busy, let box = session.hoverBox
            {
                label(session.inspection.name, box: box, size: geometry.size, excluding: captions.flatMap { [$0.rect, $0.target] })
            }
        }.allowsHitTesting(session.cursorMode)
    }

    struct Caption {
        let status: EntityStatus
        let selected: Bool
        let animation: Bool
        let rect: CGRect
        let target: CGRect
    }

    func captions(size: CGSize) -> [Caption] {
        var targets: [(WorldEntity, Bool)] = []
        let selected = session.scenePlayer.selectedEntity ?? editing.sceneEntity ?? editing.selectedEntity
        if let selected { targets.append((selected, true)) }
        if session.cursorMode, editing.preview == nil, !editing.busy, !editing.isStamping, !session.entityDrag.isDragging,
            editing.brushModel.pointerTool == .select, let entity = session.inspection.entity,
            !MapMarkerLayout.same(entity, selected)
        {
            targets.append((entity, false))
        }
        let presented = session.cameraPresentation
        let camera = CameraSnapshot(
            position: presented.position, forward: presented.forward, aspect: Float(max(1, size.width) / max(1, size.height)), inputAt: nil)
        let bounds = session.sceneControlBounds(CGRect(origin: .zero, size: size))
        var occupied = session.sceneOverlayExclusions
        occupied.append(CGRect(x: bounds.maxX - 240, y: bounds.minY, width: 240, height: WorkspaceOverlays.compassSize + 124))
        let projected = targets.compactMap { entity, selected -> (WorldEntity, Bool, CGRect)? in
            if MapMarkerLayout.same(entity, session.scenePlayer.entity), !selected, !session.showsScenePlayerLabel { return nil }
            let shape = selected ? session.scenePlayer.selectedShape ?? editing.previewShape ?? editing.selectionModel.selectedShape : session.inspection.shape
            let box =
                shape.map { OutlineBox(lower: $0.lower, upper: $0.upper) }
                ?? EntityBounds.box(entity).map { OutlineBox(lower: $0.lower, upper: $0.upper) }
            guard let box, let rect = SceneTargetLabelLayout.project(box, camera: camera, size: size) else { return nil }
            return (entity, selected, rect)
        }
        var result: [Caption] = []
        for target in projected {
            let (entity, selected, box) = target
            let status = session.preparedEntityStatus(entity)
            let animation = selected && session.scenePlayer.selected == nil && editing.selectedEntity != nil
            guard let rect = EntityStatusPlacement.frame(target: box, status: status, in: bounds, excluding: occupied, accessoryWidth: animation ? 32 : 0)
            else { continue }
            result.append(Caption(status: status, selected: selected, animation: animation, rect: rect, target: box))
            occupied.append(rect.insetBy(dx: -4, dy: -4))
        }
        return result
    }

    @ViewBuilder private func label(_ name: String, box: OutlineBox, size: CGSize, excluding: [CGRect]) -> some View {
        let presented = session.cameraPresentation
        let camera = CameraSnapshot(
            position: presented.position, forward: presented.forward, aspect: Float(max(1, size.width) / max(1, size.height)), inputAt: nil)
        if let target = SceneTargetLabelLayout.project(box, camera: camera, size: size) {
            let width = min(380, max(1, size.width - 16), max(64, CGFloat(name.count) * 9 + 12))
            if let rect = EntityStatusPlacement.frame(
                target: target, size: CGSize(width: width, height: 24),
                in: session.sceneControlBounds(CGRect(origin: .zero, size: size)), excluding: session.sceneOverlayExclusions + excluding)
            {
                Text(name).font(Appearance.body).foregroundStyle(.white).lineLimit(1)
                    .modifier(SceneOutline())
                    .frame(width: width).position(x: rect.midX, y: rect.midY).allowsHitTesting(false)
            }
        }
    }
}

enum SceneTargetLabelLayout {
    static func project(_ box: OutlineBox, camera: CameraSnapshot, size: CGSize) -> CGRect? {
        var rect = CGRect.null
        for index in 0..<8 {
            let point = SIMD3(
                index & 1 == 0 ? box.lower.x : box.upper.x, index & 2 == 0 ? box.lower.y : box.upper.y, index & 4 == 0 ? box.lower.z : box.upper.z)
            guard let projected = camera.project(point), projected.x.isFinite, projected.y.isFinite else { continue }
            let pixel = CGPoint(x: CGFloat(projected.x + 1) * size.width / 2, y: CGFloat(1 - projected.y) * size.height / 2)
            rect = rect.union(CGRect(origin: pixel, size: CGSize(width: 1, height: 1)))
        }
        rect = rect.intersection(CGRect(origin: .zero, size: size))
        return rect.isNull || rect.isEmpty ? nil : rect
    }
}

extension DocumentSession {
    func preparedEntityStatus(_ entity: WorldEntity, name: String? = nil, surface: MapFrame? = nil) -> EntityStatus {
        let playerName = MapMarkerLayout.same(entity, scenePlayer.entity) ? scenePlayer.displayed?.name : nil
        let name = playerName ?? name ?? ObjectNames.label(entity)
        let prepared = entity == inspection.entity && inspection.name == name ? inspection.entityStatus : nil
        let status = prepared ?? EntityStatus(entity: entity, name: name, guide: editing?.exportMaterials?.guide)
        let depth: Int?
        if !isLocalWorkspace, let position = BlockPosition.containingIfValid(entity.position) {
            let marker = MapEntity(name: status.name, position: position, entity: entity)
            depth =
                surface.flatMap { MapMarkerLayout.heightBelowSurface(marker, frame: $0) }
                ?? maps.surfaceFrame.flatMap { MapMarkerLayout.heightBelowSurface(marker, frame: $0) }
        } else {
            depth = nil
        }
        return status.withDepth(depth)
    }

    var showsScenePlayerLabel: Bool {
        guard cursorMode, let entity = scenePlayer.entity, MapMarkerLayout.same(inspection.entity, entity) else { return false }
        let delta = entity.position - cameraPresentation.position
        return delta.x * delta.x + delta.y * delta.y + delta.z * delta.z <= 64 * 64
    }
}
