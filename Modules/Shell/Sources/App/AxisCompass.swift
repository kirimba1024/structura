import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel
import simd

struct CompassAxis {
    enum Mark { case letter, toward, away }
    let index: Int
    let direction: SIMD2<Double>
    let depth: Double
    let point: SIMD2<Double>
    var mark: Mark { abs(depth) > 0.96 ? (depth < 0 ? .toward : .away) : .letter }
}

enum CompassLayout {
    static func axes(camera: FlightCamera) -> [CompassAxis] {
        axes(camera: CameraPresentation(camera))
    }
    static func axes(camera: CameraPresentation) -> [CompassAxis] {
        let yaw = camera.yaw * .pi / 180
        let forward = SIMD3<Double>(camera.forward)
        let right = SIMD3(-cos(yaw), 0, -sin(yaw))
        let up = simd_cross(right, forward)
        let directions = [SIMD3<Double>(1, 0, 0), SIMD3<Double>(0, 1, 0), SIMD3<Double>(0, 0, 1)]
        return directions.enumerated().map { index, axis in
            let direction = SIMD2(simd_dot(axis, right), -simd_dot(axis, up))
            return CompassAxis(index: index, direction: direction, depth: simd_dot(axis, forward), point: direction * 36)
        }.sorted { $0.depth > $1.depth }
    }
}

struct AxisCompass: View {
    let camera: CameraPresentation
    let align: (BlockAxis, Bool) -> Void
    init(camera: FlightCamera, align: @escaping (BlockAxis, Bool) -> Void = { _, _ in }) { self.init(camera: CameraPresentation(camera), align: align) }
    init(camera: CameraPresentation, align: @escaping (BlockAxis, Bool) -> Void = { _, _ in }) {
        self.camera = camera
        self.align = align
    }

    var body: some View {
        ZStack {
            Canvas { context, size in
                let origin = CGPoint(x: size.width / 2, y: size.height / 2)
                let disk = Path(ellipseIn: CGRect(x: origin.x - 56, y: origin.y - 56, width: 112, height: 112))
                context.fill(disk, with: .color(.black.opacity(0.38)))
                context.stroke(disk, with: .color(.white.opacity(0.16)), lineWidth: 1)
                let axes = CompassLayout.axes(camera: camera)
                for axis in axes where axis.mark == .letter {
                    let end = CGPoint(x: origin.x - axis.direction.x * 28, y: origin.y - axis.direction.y * 28)
                    var line = Path()
                    line.move(to: origin)
                    line.addLine(to: end)
                    context.stroke(line, with: .color(Appearance.sceneAxes[axis.index].opacity(0.4)), style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                    let circle = Path(ellipseIn: CGRect(x: end.x - 4, y: end.y - 4, width: 8, height: 8))
                    context.fill(circle, with: .color(.black.opacity(0.65)))
                    context.stroke(circle, with: .color(Appearance.sceneAxes[axis.index].opacity(0.65)), lineWidth: 1.5)
                }
                for axis in axes where axis.mark == .letter {
                    let end = CGPoint(x: origin.x + axis.point.x, y: origin.y + axis.point.y)
                    let color = Appearance.sceneAxes[axis.index]
                    var line = Path()
                    line.move(to: origin)
                    line.addLine(to: end)
                    context.stroke(line, with: .color(.black.opacity(0.8)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
                for axis in axes {
                    let end = CGPoint(x: origin.x + axis.point.x, y: origin.y + axis.point.y)
                    let color = Appearance.sceneAxes[axis.index]
                    let circle = Path(ellipseIn: CGRect(x: end.x - 11, y: end.y - 11, width: 22, height: 22))
                    context.fill(circle, with: .color(.black.opacity(0.85)))
                    context.stroke(circle, with: .color(color), lineWidth: 2)
                    let text = Text(["X", "Y", "Z"][axis.index]).font(.system(size: 14, weight: .bold, design: .monospaced)).foregroundStyle(color)
                    context.draw(text, at: end)
                    let badge = CGPoint(x: end.x + 9, y: end.y + 9)
                    if axis.mark != .letter {
                        let ring = Path(ellipseIn: CGRect(x: badge.x - 5, y: badge.y - 5, width: 10, height: 10))
                        context.fill(ring, with: .color(.black))
                        context.stroke(ring, with: .color(color), lineWidth: 1)
                    }
                    switch axis.mark {
                    case .letter: break
                    case .toward:
                        context.fill(Path(ellipseIn: CGRect(x: badge.x - 2, y: badge.y - 2, width: 4, height: 4)), with: .color(color))
                    case .away:
                        var cross = Path()
                        cross.move(to: CGPoint(x: badge.x - 2, y: badge.y - 2))
                        cross.addLine(to: CGPoint(x: badge.x + 2, y: badge.y + 2))
                        cross.move(to: CGPoint(x: badge.x - 2, y: badge.y + 2))
                        cross.addLine(to: CGPoint(x: badge.x + 2, y: badge.y - 2))
                        context.stroke(cross, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    }
                }
            }.allowsHitTesting(false)
            ForEach(CompassLayout.axes(camera: camera), id: \.index) { axis in
                Button {
                    align(BlockAxis.allCases[axis.index], true)
                } label: {
                    Color.clear.frame(width: 24, height: 24).contentShape(Circle())
                }
                .buttonStyle(.plain).offset(x: axis.point.x, y: axis.point.y)
                .accessibilityLabel("Align \(["X","Y","Z"][axis.index]) axis; click again to reverse")
                .hoverHint("Align camera to +\(["X","Y","Z"][axis.index])\nClick again when aligned to look from the opposite side.")
                if axis.mark == .letter {
                    Button {
                        align(BlockAxis.allCases[axis.index], false)
                    } label: {
                        Color.clear.frame(width: 16, height: 16).contentShape(Circle())
                    }
                    .buttonStyle(.plain).offset(x: -axis.direction.x * 28, y: -axis.direction.y * 28)
                    .accessibilityLabel("Look from −\(["X","Y","Z"][axis.index])")
                    .hoverHint("Align camera to −\(["X","Y","Z"][axis.index])\nClick again when aligned to look from the opposite side.")
                }
            }
        }.accessibilityElement(children: .contain)
    }
}

struct WorkspaceCompass: View {
    let session: DocumentSession
    var body: some View {
        AxisCompass(camera: session.cameraPresentation) { axis, positive in
            session.camera.align(to: axis, positive: positive, toggle: true, time: ProcessInfo.processInfo.systemUptime)
        }
    }
}
