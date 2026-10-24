import Minecraft
import PixelUI
import SwiftUI

struct CameraCoordinates: View {
    let session: DocumentSession
    var body: some View {
        VStack(alignment: .trailing,spacing: 3) {
            HStack(spacing: 8) {
                ForEach(0..<3,id: \.self) { CameraValueButton(session: session,target: .position($0)) }
            }
            HStack(spacing: 8) {
                CameraValueButton(session: session,target: .yaw)
                CameraValueButton(session: session,target: .pitch)
            }
        }.frame(maxWidth: .infinity,alignment: .trailing).modifier(SceneReadoutAppearance())
    }

    nonisolated static func destination(_ text: String,axis: Int,position: SIMD3<Double>) -> SIMD3<Double>? {
        guard (0..<3).contains(axis),let value = number(text) else { return nil }
        var result = position
        result[axis] = value
        return WorldLimits.contains(x: result.x,y: result.y,z: result.z) ? result : nil
    }

    nonisolated static func rotation(_ text: String,axis: Int,yaw: Double,pitch: Double) -> SIMD2<Double>? {
        guard (0..<2).contains(axis),let value = number(text),axis == 0 || (-90...90).contains(value) else { return nil }
        return axis == 0 ? SIMD2(heading(value),pitch) : SIMD2(yaw,value)
    }

    nonisolated static func heading(_ value: Double) -> Double {
        let result = value.truncatingRemainder(dividingBy: 360)
        return result >= 180 ? result-360 : result < -180 ? result+360 : result
    }

    nonisolated private static func number(_ text: String) -> Double? {
        guard let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "−",with: "-").replacingOccurrences(of: ",",with: ".")),value.isFinite else { return nil }
        return value
    }
}

private enum CameraValue {
    case position(Int),yaw,pitch
    var name: String { switch self { case .position(let axis): AxisPresentation.names[axis]; case .yaw: "Yaw"; case .pitch: "Pitch" } }
    var axis: Int { switch self { case .position(let axis): axis; case .yaw: 1; case .pitch: 0 } }
    var isPosition: Bool { if case .position = self { true } else { false } }
    func value(_ camera: CameraPresentation) -> Double {
        switch self { case .position(let axis): camera.position[axis]; case .yaw: CameraCoordinates.heading(camera.yaw); case .pitch: camera.pitch }
    }
}

private struct CameraValueButton: View {
    let session: DocumentSession
    let target: CameraValue
    @State private var shown = false
    @State private var text = ""
    @State private var problem = ""
    @FocusState private var focused: Bool
    private var value: String { String(format: "%.1f",target.value(session.cameraPresentation))+(target.isPosition ? "" : "°") }

    var body: some View {
        Button {
            session.releaseInput()
            text = String(target.value(session.cameraPresentation)); problem = ""; shown = true
        } label: {
            HStack(spacing: 3) {
                if target.isPosition { Rectangle().fill(Appearance.axes[target.axis]).frame(width: 3,height: 12) }
                else { Image(systemName: target.axis == 1 ? "arrow.left.and.right" : "arrow.up.and.down").font(.system(size: 9,weight: .bold)).foregroundStyle((target.axis == 1 ? AnglePresentation.yaw : AnglePresentation.pitch)) }
                Text(value).lineLimit(1).minimumScaleFactor(0.65)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).hoverHint("Camera "+target.name+" · "+value+"\n"+(target.isPosition ? "Enter a coordinate to teleport along this axis. Other coordinates stay unchanged." : "Enter degrees to change this angle. Position and the other angle stay unchanged."))
            .accessibilityLabel("Camera "+target.name+", "+value)
            .hintPopover(isPresented: $shown,arrowEdge: .bottom) {
                VStack(alignment: .leading,spacing: 4) {
                    HStack(spacing: 4) {
                        TextField("",text: $text).modifier(CameraInputAppearance(target: target))
                            .frame(width: 120).focused($focused).onSubmit { accept() }.accessibilityLabel("Camera "+target.name)
                        IconActionButton("checkmark",title: target.isPosition ? "Move camera" : "Rotate camera",detail: "Use this value and close the input.") { accept() }
                        IconActionButton("xmark",title: "Cancel",detail: "Keep the current camera value.") { shown = false }.keyboardShortcut(.cancelAction)
                    }
                    if !problem.isEmpty { Text(problem).font(Appearance.note).fixedSize(horizontal: false,vertical: true) }
                }.padding(8).foregroundStyle(Appearance.ink).background(Appearance.paper)
                    .onAppear { focused = true }.onExitCommand { shown = false }
            }
    }

    private func accept() {
        if case .position(let axis) = target {
            guard let point = CameraCoordinates.destination(text,axis: axis,position: session.camera.position) else {
                problem = axis == 1 ? "Enter a number from −2048 to less than 2048." : "Enter a number within ±30,000,000."; return
            }
            session.moveCamera(to: point)
        } else {
            guard let angles = CameraCoordinates.rotation(text,axis: target.axis == 1 ? 0 : 1,yaw: session.camera.yaw,pitch: session.camera.pitch) else {
                problem = target.axis == 0 ? "Enter degrees from −90 to 90." : "Enter a finite angle in degrees."; return
            }
            session.rotateCamera(to: angles)
        }
        shown = false
    }
}

private struct CameraInputAppearance: ViewModifier {
    let target: CameraValue
    @ViewBuilder func body(content: Content) -> some View {
        if target.isPosition { content.modifier(PixelTextFieldAppearance(axis: target.axis,title: "Camera "+target.name)) }
        else { content.modifier(PixelAngleFieldAppearance(pitch: target.axis == 0,title: "Camera "+target.name,detail: "Set this camera angle in degrees.")) }
    }
}
