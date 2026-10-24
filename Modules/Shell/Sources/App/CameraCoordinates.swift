import Minecraft
import PixelUI
import SwiftUI

struct CameraCoordinates: View {
    let session: DocumentSession
    var body: some View {
        VStack(spacing: 2) {
            ForEach(0..<3,id: \.self) { axis in CameraCoordinateButton(session: session,axis: axis) }
        }
    }

    static func destination(_ text: String,axis: Int,position: SIMD3<Double>) -> SIMD3<Double>? {
        guard (0..<3).contains(axis),let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "−",with: "-").replacingOccurrences(of: ",",with: ".")) else { return nil }
        var result = position
        result[axis] = value
        return WorldLimits.contains(x: result.x,y: result.y,z: result.z) ? result : nil
    }
}

private struct CameraCoordinateButton: View {
    let session: DocumentSession
    let axis: Int
    @State private var shown = false
    @State private var text = ""
    @State private var problem = ""
    @FocusState private var focused: Bool
    private var name: String { ["X","Y","Z"][axis] }
    private var value: String { String(format: "%.1f",session.cameraPresentation.position[axis]) }

    var body: some View {
        Button {
            session.releaseInput()
            text = String(session.camera.position[axis]); problem = ""; shown = true
        } label: {
            Text(value).foregroundStyle(.white)
                .font(.system(size: 13,weight: .bold,design: .monospaced)).lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .shadow(color: .black,radius: 1).shadow(color: .black,radius: 0,x: 1,y: 1)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).hoverHint("Camera "+name+" · "+value+"\nClick to enter a new coordinate and teleport. The other two coordinates stay unchanged.")
            .accessibilityLabel("Camera "+name+", "+value).accessibilityHint("Enter a coordinate to teleport along this axis")
            .hintPopover(isPresented: $shown,arrowEdge: .bottom) {
                VStack(alignment: .leading,spacing: 8) {
                    Text("Camera · "+name).font(Appearance.body)
                    TextField("",text: $text).textFieldStyle(.roundedBorder).focused($focused).onSubmit { go() }
                        .accessibilityLabel("Camera "+name+" destination")
                    if !problem.isEmpty { Text(problem).font(Appearance.note).fixedSize(horizontal: false,vertical: true) }
                    HStack(spacing: 8) {
                        Button("Cancel") { shown = false }.keyboardShortcut(.cancelAction)
                        Spacer(minLength: 0)
                        Button("Go") { go() }.keyboardShortcut(.defaultAction)
                    }.buttonStyle(.bordered)
                }.padding(12).frame(width: 224).foregroundStyle(Appearance.ink).background(Appearance.paper)
                    .onAppear { focused = true }
                    .onExitCommand { shown = false }
            }
    }

    private func go() {
        guard let point = CameraCoordinates.destination(text,axis: axis,position: session.camera.position) else {
            problem = axis == 1 ? "Enter a number from −2048 to less than 2048." : "Enter a number within ±30,000,000."
            return
        }
        session.moveCamera(to: point); shown = false
    }
}
