import Minecraft
import PixelUI
import SwiftUI

struct CameraCoordinates: View {
    let session: DocumentSession
    @State private var active: CameraValue?
    var body: some View {
        VStack(alignment: .center, spacing: 3) {
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { CameraValueField(session: session, target: .position($0), active: $active) }
            }
            HStack(spacing: 6) {
                CameraValueField(session: session, target: .yaw, active: $active)
                CameraValueField(session: session, target: .pitch, active: $active)
            }
            if session.isFlying {
                VStack(spacing: 3) {
                    Text("Fly · \(session.flightSpeed.formatted(.number.precision(.fractionLength(0)))) blocks/s").monospacedDigit()
                        .accessibilityLabel("Flight speed").accessibilityValue("\(session.flightSpeed.formatted()) blocks per second")
                    Text("Tab: pointer · Esc: menu")
                }.font(Appearance.note).fixedSize().allowsHitTesting(false)
            }
        }.frame(maxWidth: .infinity, alignment: .center).modifier(SceneReadoutAppearance())
    }

    nonisolated static func destination(_ text: String, axis: Int, position: SIMD3<Double>) -> SIMD3<Double>? {
        guard (0..<3).contains(axis), let value = number(text) else { return nil }
        let valid =
            if axis == 1 {
                value >= Double(WorldLimits.height.lowerBound) && value < Double(WorldLimits.height.upperBound)
            } else {
                value >= Double(WorldLimits.horizontal.lowerBound) && value <= Double(WorldLimits.horizontal.upperBound)
            }
        guard valid else { return nil }
        var result = position
        result[axis] = value
        return result.x.isFinite && result.y.isFinite && result.z.isFinite ? result : nil
    }

    nonisolated static func rotation(_ text: String, axis: Int, yaw: Double, pitch: Double) -> SIMD2<Double>? {
        guard (0..<2).contains(axis), let value = number(text), axis == 0 || (-90...90).contains(value) else { return nil }
        return axis == 0 ? SIMD2(heading(value), pitch) : SIMD2(yaw, value)
    }

    nonisolated static func heading(_ value: Double) -> Double {
        let result = value.truncatingRemainder(dividingBy: 360)
        return result >= 180 ? result - 360 : result < -180 ? result + 360 : result
    }

    nonisolated private static func number(_ text: String) -> Double? {
        guard
            let value = Double(
                text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: ",", with: ".")),
            value.isFinite
        else { return nil }
        return value
    }
}

enum CameraValue: Equatable {
    case position(Int)
    case yaw, pitch
    var name: String {
        switch self {
        case .position(let axis): AxisPresentation.names[axis]
        case .yaw: "Yaw"
        case .pitch: "Pitch"
        }
    }
    var axis: Int {
        switch self {
        case .position(let axis): axis
        case .yaw: 1
        case .pitch: 0
        }
    }
    var isPosition: Bool { if case .position = self { true } else { false } }
    var color: Color { isPosition ? Appearance.axes[axis] : self == .yaw ? AnglePresentation.yaw : AnglePresentation.pitch }
    func value(_ camera: CameraPresentation) -> Double {
        switch self {
        case .position(let axis): camera.position[axis]
        case .yaw: CameraCoordinates.heading(camera.yaw)
        case .pitch: camera.pitch
        }
    }
    @MainActor func rotate(_ value: Double, in session: DocumentSession) {
        if self == .yaw {
            session.rotateCamera(to: SIMD2(CameraCoordinates.heading(value), session.camera.pitch))
        } else if self == .pitch {
            session.rotateCamera(to: SIMD2(session.camera.yaw, min(90, max(-90, value))))
        }
    }
    @MainActor func drag(from start: Double, translation: CGSize, in session: DocumentSession) {
        guard !isPosition else { return }
        let movement = self == .yaw ? translation.width : translation.height
        rotate(start + Double(movement) * 0.25, in: session)
    }
}

struct CameraValueField: View {
    let session: DocumentSession
    let target: CameraValue
    @Binding var active: CameraValue?
    @State private var text = ""
    @State private var problem = ""
    @State private var dragStart: (angle: Double, revision: UInt64)?
    @GestureState private var dragging = false
    private var title: String { (session.isLocalWorkspace ? "Local camera " : "Camera ") + target.name }
    @FocusState private var focused: Bool
    private var value: String { String(format: "%.1f", target.value(session.cameraPresentation)) + (target.isPosition ? "" : "°") }
    private var editing: Bool { active == target }
    private var detail: String {
        if target.isPosition {
            (target.axis == 1
                ? "Range: \(WorldLimits.height.lowerBound) ≤ Y < \(WorldLimits.height.upperBound) blocks. "
                : "Range: \(WorldLimits.horizontal.lowerBound)…\(WorldLimits.horizontal.upperBound) blocks. ")
                + "Click to enter a coordinate. Enter or click away to move; Esc cancels. Other coordinates stay unchanged."
        } else {
            (target == .yaw ? "Drag left or right to turn." : "Drag up to look up or down to look down.")
                + " Click to enter degrees here; Enter accepts and Esc cancels. Position and the other angle stay unchanged."
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            if target.isPosition {
                Rectangle().fill(problem.isEmpty ? target.color : .red).frame(width: 2, height: 12)
            } else {
                Image(systemName: target == .yaw ? "arrow.left.and.right" : "arrow.up.and.down").font(.system(size: 9, weight: .bold)).foregroundStyle(
                    problem.isEmpty ? target.color : .red)
            }
            if editing {
                Text(text.isEmpty ? "0" : text).lineLimit(1).hidden().overlay {
                    TextField("", text: $text).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                        .focused($focused).onSubmit { accept() }.onExitCommand { active = nil }
                        .accessibilityLabel(title)
                        .onAppear {
                            if text.isEmpty { text = String(target.value(session.cameraPresentation)) }
                            focused = true
                        }
                }
            } else {
                Text(value).lineLimit(1).minimumScaleFactor(0.65)
            }
        }.frame(height: 24, alignment: .trailing).contentShape(Rectangle())
            .onTapGesture { if !editing { begin() } }
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($dragging) { _, value, _ in value = true }
                    .onChanged { gesture in
                        guard !target.isPosition, !editing, session.acceptsSceneInput else { return }
                        if dragStart == nil {
                            session.releaseInput()
                            dragStart = (target.value(session.cameraPresentation), session.sceneInputRevision)
                        }
                        if let dragStart, dragStart.revision == session.sceneInputRevision {
                            target.drag(from: dragStart.angle, translation: gesture.translation, in: session)
                        }
                    }.onEnded { _ in dragStart = nil }, including: target.isPosition || editing ? .subviews : .all
            )
            .onChange(of: dragging) { _, value in if !value { dragStart = nil } }
            .hoverHint(title + " · " + value + "\n" + (problem.isEmpty ? detail : problem))
            .accessibilityLabel(title + ", " + value)
            .accessibilityAction { begin() }
            .onChange(of: focused) { _, focused in if !focused, editing { accept() } }
            .onChange(of: active) { _, active in
                if active != target {
                    focused = false
                    problem = ""
                }
            }
    }

    private func begin() {
        session.releaseInput()
        text = String(target.value(session.cameraPresentation))
        problem = ""
        active = target
    }

    private func accept() {
        if case .position(let axis) = target {
            guard let point = CameraCoordinates.destination(text, axis: axis, position: session.camera.position) else {
                problem = axis == 1 ? "Enter a number from −2048 to less than 2048." : "Enter a number within ±30,000,000."
                return
            }
            session.moveCamera(to: point)
        } else {
            guard let angles = CameraCoordinates.rotation(text, axis: target.axis == 1 ? 0 : 1, yaw: session.camera.yaw, pitch: session.camera.pitch) else {
                problem = target.axis == 0 ? "Enter degrees from −90 to 90." : "Enter a finite angle in degrees."
                return
            }
            session.rotateCamera(to: angles)
        }
        active = nil
    }
}
