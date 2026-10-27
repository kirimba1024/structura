import Editing
import JigsawCore
import PixelUI
import Rendering
import SwiftUI
import WorldModel

struct JigsawConnectorOverlay: View {
    let session: DocumentSession
    let editing: EditingSession

    var body: some View {
        if session.editsJigsawPart, session.application.jigsaw.shown {
            let workspace = session.application.jigsaw
            let part = workspace.project?.parts.first { $0.id == session.jigsawPartID }
            let origin = editing.documentBounds?.lower ?? .zero
            let current = workspace.cachedPart == session.jigsawPartID && workspace.cachedPartRevision == editing.documentRevision
            let stored = editing.statusModel.isDirty && !current ? [] : part?.connectors ?? []
            let input = workspace.connectorPart == session.jigsawPartID ? workspace.connectorInput : nil
            Canvas { context, size in
                let camera = session.cameraPresentation
                let view = CameraSnapshot(
                    position: camera.position, forward: camera.forward, aspect: Float(max(1, size.width) / max(1, size.height)), inputAt: nil)
                func project(_ value: SIMD3<Double>) -> CGPoint? {
                    guard let p = view.project(value), abs(p.x) <= 1.2, abs(p.y) <= 1.2 else { return nil }
                    return CGPoint(x: Double(p.x + 1) * size.width / 2, y: Double(1 - p.y) * size.height / 2)
                }
                func arrow(_ connector: JigsawConnector, origin: BlockPosition, selected: Bool) {
                    let p = connector.point
                    let center = SIMD3(Double(origin.x + p.x) + 0.5, Double(origin.y + p.y) + 0.5, Double(origin.z + p.z) + 0.5)
                    guard let a = project(center), let b = project(center + connector.front * 1.8) else { return }
                    var path = Path()
                    path.move(to: a)
                    path.addLine(to: b)
                    let dx = b.x - a.x
                    let dy = b.y - a.y
                    let length = hypot(dx, dy)
                    if length > 1 {
                        let u = CGPoint(x: dx / length, y: dy / length)
                        path.move(to: CGPoint(x: b.x - u.x * 9 - u.y * 5, y: b.y - u.y * 9 + u.x * 5))
                        path.addLine(to: b)
                        path.addLine(to: CGPoint(x: b.x - u.x * 9 + u.y * 5, y: b.y - u.y * 9 - u.x * 5))
                    }
                    context.stroke(path, with: .color(.black.opacity(0.8)), lineWidth: selected ? 6 : 4)
                    context.stroke(path, with: .color(selected ? .cyan : .yellow), lineWidth: selected ? 3 : 2)
                    if selected, let top = project(center + connector.top * 0.9) {
                        var axis = Path()
                        axis.move(to: a)
                        axis.addLine(to: top)
                        context.stroke(axis, with: .color(.blue), lineWidth: 2)
                    }
                }
                for connector in stored {
                    if let input,
                        input.point == BlockPosition(x: origin.x + connector.point.x, y: origin.y + connector.point.y, z: origin.z + connector.point.z)
                    {
                        continue
                    }
                    arrow(connector, origin: origin, selected: false)
                }
                if let input { arrow(input, origin: .zero, selected: true) }
            }.allowsHitTesting(false)
        }
    }
}
