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
        let targets = targets()
        GeometryReader { geometry in
            let captions = captions(size: geometry.size, targets: targets)
            ForEach(Array(captions.enumerated()), id: \.offset) { _, caption in
                EntityStatusCard(
                    status: caption.status, materials: editing.exportMaterials, selected: caption.selected, availableWidth: caption.rect.width,
                    presentation: caption.presentation,
                    inspectEffect: { session.inspection.highlightedEffect = $0 }, retainTarget: { session.inspection.presentingDetails = $0 }
                )
                .frame(width: caption.rect.width, height: caption.rect.height)
                .position(x: caption.rect.midX, y: caption.rect.midY)
                .zIndex(caption.selected ? 1 : 0)
            }
            if session.cursorMode, session.inspection.entity == nil, editing.brushModel.pointerTool == .select,
                !session.entityDrag.isDragging, editing.preview == nil, !editing.busy, let box = session.hoverBox
            {
                label(session.inspection.name, box: box, size: geometry.size)
            }
        }.allowsHitTesting(session.cursorMode)
    }

    struct Caption {
        let status: EntityStatus
        let selected: Bool
        let presentation: EntityStatusCard.Presentation
        let rect: CGRect
        let nameRect: CGRect
    }

    private struct Target {
        let entity: WorldEntity
        let selected: Bool
        let shape: EntityShape?
        let status: EntityStatus
    }

    private func targets() -> [Target] {
        var targets: [(WorldEntity, Bool)] = []
        let selected = session.scenePlayer.selectedEntity ?? editing.sceneEntity ?? editing.selectedEntity
        if let selected { targets.append((selected, true)) }
        if session.cursorMode, editing.preview == nil, !editing.busy, !editing.isStamping, !session.entityDrag.isDragging,
            editing.brushModel.pointerTool == .select, let entity = session.inspection.entity, !MapMarkerLayout.same(entity, selected)
        {
            targets.append((entity, false))
        }
        return targets.compactMap { entity, selected in
            if MapMarkerLayout.same(entity, session.scenePlayer.entity), !selected, !session.showsScenePlayerLabel { return nil }
            let shape = selected ? session.scenePlayer.selectedShape ?? editing.sceneEntityShape : session.inspection.shape
            let inspected = MapMarkerLayout.same(entity, session.inspection.entity) ? session.inspection.shape : nil
            return Target(
                entity: entity, selected: selected, shape: shape ?? inspected,
                status: session.preparedEntityStatus(entity))
        }
    }

    func captions(size: CGSize) -> [Caption] {
        captions(size: size, targets: targets())
    }

    private func captions(size: CGSize, targets: [Target]) -> [Caption] {
        let presented = session.cameraPresentation
        let camera = CameraSnapshot(
            position: presented.position, forward: presented.forward, aspect: Float(max(1, size.width) / max(1, size.height)), inputAt: nil)
        return targets.compactMap { target in
            let entity = target.entity
            let point =
                target.shape?.labelPosition()
                ?? EntityBounds.box(entity).map {
                    SIMD3(($0.lower.x + $0.upper.x) / 2, $0.upper.y, ($0.lower.z + $0.upper.z) / 2)
                }
            guard let point, let anchor = SceneTargetLabelLayout.project(point, camera: camera, size: size) else { return nil }
            let presentation: EntityStatusCard.Presentation = target.selected ? .selectedSceneCaption : .caption
            let placement = SceneTargetLabelLayout.place(anchor, status: target.status, width: size.width, presentation: presentation)
            return Caption(status: target.status, selected: target.selected, presentation: presentation, rect: placement.rect, nameRect: placement.nameRect)
        }
    }

    @ViewBuilder private func label(_ name: String, box: OutlineBox, size: CGSize) -> some View {
        let presented = session.cameraPresentation
        let camera = CameraSnapshot(
            position: presented.position, forward: presented.forward, aspect: Float(max(1, size.width) / max(1, size.height)), inputAt: nil)
        let top = SIMD3((box.lower.x + box.upper.x) / 2, box.upper.y, (box.lower.z + box.upper.z) / 2)
        if let anchor = SceneTargetLabelLayout.project(top, camera: camera, size: size) {
            let width = min(380, max(1, size.width - 16), max(64, CGFloat(name.count) * 9 + 12))
            Text(name).font(Appearance.body).foregroundStyle(.white).lineLimit(1)
                .modifier(SceneOutline())
                .frame(width: width, height: EntityStatusLayout.nameHeight)
                .position(x: anchor.x, y: anchor.y - SceneTargetLabelLayout.gap - EntityStatusLayout.nameHeight / 2)
                .allowsHitTesting(false)
        }
    }
}

enum SceneTargetLabelLayout {
    static let gap: CGFloat = 6

    static func project(_ point: SIMD3<Double>, camera: CameraSnapshot, size: CGSize) -> CGPoint? {
        guard let projected = camera.project(point), projected.x.isFinite, projected.y.isFinite,
            abs(projected.x) <= 1, abs(projected.y) <= 1
        else { return nil }
        return CGPoint(x: CGFloat(projected.x + 1) * size.width / 2, y: CGFloat(1 - projected.y) * size.height / 2)
    }

    @MainActor static func place(
        _ anchor: CGPoint, status: EntityStatus, width: CGFloat, presentation: EntityStatusCard.Presentation = .caption
    ) -> EntityStatusPlacement {
        EntityStatusPlacement(anchor: CGPoint(x: anchor.x, y: anchor.y - gap), status: status, availableWidth: width, presentation: presentation)
    }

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
