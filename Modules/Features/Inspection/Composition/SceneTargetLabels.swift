import Assets
import DataUI
import Document
import Editing
import MapsCore
import Meshing
import PixelUI
import QuartzCore
import Rendering
import SwiftUI
import Voxel
import WorldModel

struct SceneTargetLabels: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let targets = targets()
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !session.modelPlayback.isAnimating(in: editing))) { _ in
            GeometryReader { geometry in
                let captions = captions(size: geometry.size, targets: targets, at: CACurrentMediaTime())
                ForEach(Array(captions.enumerated()), id: \.offset) { _, caption in
                    HStack(alignment: .bottom, spacing: 4) {
                        let width = caption.rect.width - (caption.animation ? 32 : 0)
                        EntityStatusCard(
                            status: caption.status, materials: editing.exportMaterials, selected: caption.selected, availableWidth: width,
                            presentation: caption.compact ? .name : .scene,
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
        .task(id: reduceMotion ? nil : SceneEntityAnimation.Request(editing)) {
            if reduceMotion {
                session.sceneAnimation.reset()
                session.modelPlayback.select(.still)
                return
            }
            session.sceneAnimation.prepare(in: session)
            await session.sceneAnimation.work.wait()
            if session.modelPlayback.target != nil, session.modelPlayback.entityKey(in: editing) != session.sceneAnimation.target?.key {
                session.modelPlayback.select(.still)
            }
        }
        .onDisappear {
            session.sceneAnimation.reset()
            if session.modelPlayback.target != nil { session.modelPlayback.select(.still) }
        }
    }

    struct Caption {
        let status: EntityStatus
        let selected: Bool
        let animation: Bool
        let compact: Bool
        let rect: CGRect
        let nameRect: CGRect
        let target: CGRect
    }

    private struct Target {
        let entity: WorldEntity
        let selected: Bool
        let shape: EntityShape?
        let status: EntityStatus
        let animation: Bool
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
            if selected, session.scenePlayer.selected == nil, editing.presentedPreview == nil, editing.selectionModel.preparingEntityShape { return nil }
            return Target(
                entity: entity, selected: selected, shape: selected ? session.scenePlayer.selectedShape ?? editing.sceneEntityShape : session.inspection.shape,
                status: session.preparedEntityStatus(entity), animation: selected && session.scenePlayer.selected == nil && editing.selectedEntity != nil)
        }
    }

    func captions(size: CGSize, at now: Double = CACurrentMediaTime()) -> [Caption] {
        captions(size: size, targets: targets(), at: now)
    }

    private func captions(size: CGSize, targets: [Target], at now: Double) -> [Caption] {
        let presented = session.cameraPresentation
        let camera = CameraSnapshot(
            position: presented.position, forward: presented.forward, aspect: Float(max(1, size.width) / max(1, size.height)), inputAt: nil)
        let bounds = session.sceneControlBounds(CGRect(origin: .zero, size: size))
        var occupied = session.sceneOverlayExclusions
        occupied.append(CGRect(x: bounds.maxX - 240, y: bounds.minY, width: 240, height: WorkspaceOverlays.compassSize + 124))
        var result: [Caption] = []
        for target in targets {
            let entity = target.entity
            let selected = target.selected
            let shape = target.shape
            let box =
                shape.map { OutlineBox(lower: $0.lower, upper: $0.upper) }
                ?? EntityBounds.box(entity).map { OutlineBox(lower: $0.lower, upper: $0.upper) }
            guard let box else { continue }
            let animated = !reduceMotion && selected && session.sceneAnimation.animation(in: editing, playback: session.modelPlayback) != nil
            let point =
                shape?.labelPosition(
                    at: animated ? session.modelPlayback.time(at: now) : 0,
                    clip: animated ? session.modelPlayback.clip : .still,
                    clipTime: animated ? session.modelPlayback.position(at: now) : nil)
                ?? SIMD3((box.lower.x + box.upper.x) / 2, box.upper.y, (box.lower.z + box.upper.z) / 2)
            guard let anchor = SceneTargetLabelLayout.project(point, camera: camera, size: size) else { continue }
            let status = target.status
            let animation = target.animation
            guard let placement = SceneTargetLabelLayout.place(anchor, status: status, animation: animation, in: bounds, excluding: occupied) else { continue }
            let target = SceneTargetLabelLayout.project(box, camera: camera, size: size) ?? CGRect(origin: anchor, size: CGSize(width: 1, height: 1))
            result.append(
                Caption(
                    status: status, selected: selected, animation: placement.animation, compact: placement.compact,
                    rect: placement.rect, nameRect: placement.nameRect, target: target))
            occupied.append(placement.rect.insetBy(dx: -4, dy: -4))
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
    struct Placement {
        let rect: CGRect
        let nameRect: CGRect
        let animation: Bool
        let compact: Bool
    }

    static func project(_ point: SIMD3<Double>, camera: CameraSnapshot, size: CGSize) -> CGPoint? {
        guard let projected = camera.project(point), projected.x.isFinite, projected.y.isFinite,
            abs(projected.x) <= 1, abs(projected.y) <= 1
        else { return nil }
        return CGPoint(x: CGFloat(projected.x + 1) * size.width / 2, y: CGFloat(1 - projected.y) * size.height / 2)
    }

    @MainActor static func place(_ anchor: CGPoint, status: EntityStatus, animation: Bool, in bounds: CGRect, excluding obstacles: [CGRect]) -> Placement? {
        let area = bounds.insetBy(dx: 8, dy: 8)
        func fits(_ rect: CGRect) -> Bool { area.contains(rect) && !obstacles.contains { $0.intersects(rect) } }
        for width in [EntityStatusLayout.preferredWidth(status), EntityStatusLayout.minimumWidth(status)] {
            let layout = EntityStatusLayout(status, width: width)
            let name = CGRect(x: anchor.x - layout.nameWidth / 2, y: anchor.y - 30, width: layout.nameWidth, height: 24)
            let height = max(layout.height, animation ? 28 : 0)
            let rect = CGRect(x: name.minX, y: anchor.y - 6 - height, width: width + (animation ? 32 : 0), height: height)
            if fits(rect) { return Placement(rect: rect, nameRect: name, animation: animation, compact: false) }
        }
        let width = min(EntityStatusLayout.preferredName(status), 2 * min(anchor.x - area.minX, area.maxX - anchor.x))
        guard width >= 24 else { return nil }
        let name = CGRect(x: anchor.x - width / 2, y: anchor.y - 30, width: width, height: 24)
        guard fits(name) else { return nil }
        if animation {
            let rect = CGRect(x: name.minX, y: anchor.y - 34, width: width + 32, height: 28)
            if fits(rect) { return Placement(rect: rect, nameRect: name, animation: true, compact: true) }
        }
        return Placement(rect: name, nameRect: name, animation: false, compact: true)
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
