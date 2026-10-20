import PixelUI
import Voxel
import Meshing
import MapsCore
import Minecraft
import SwiftUI

enum WorkspaceSheet: String, Identifiable {
    case goTo, controls, issues, exit, players, reference, nearby, drafts
    var id: String { rawValue }
}

struct GoToSheet: View {
    let session: DocumentSession
    @Environment(\.dismiss) private var dismiss
    @State private var x: String
    @State private var y: String
    @State private var z: String
    @State private var problem = ""

    init(session: DocumentSession) {
        self.session = session
        let p = session.camera.position
        _x = State(initialValue: String(Int(floor(p.x))))
        _y = State(initialValue: String(Int(floor(p.y))))
        _z = State(initialValue: String(Int(floor(p.z))))
    }

    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            Text("Go to coordinates").font(Appearance.title)
            HStack {
                ForEach([("X",$x),("Y",$y),("Z",$z)],id: \.0) { label,value in
                    Text(label)
                    TextField(label,text: value).modifier(PixelTextFieldAppearance())
                }
            }
            if !problem.isEmpty { Text(problem).fixedSize(horizontal: false,vertical: true) }
            PanelNote("The camera moves to this block; terrain around it loads while you look around.")
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Go") { go() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 400).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }

    private func go() {
        func number(_ text: String) -> Int? { Int(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−",with: "-")) }
        guard let x = number(x),let y = number(y),let z = number(z),WorldLimits.contains(x: x,y: y,z: z) else {
            problem = "Enter whole numbers: X and Z within ±30,000,000, Y from −2048 to 2047."
            return
        }
        session.moveCamera(to: SIMD3(Double(x)+0.5,Double(y)+0.5,Double(z)+0.5))
        dismiss()
    }
}

struct ControlsSheet: View {
    @Environment(\.dismiss) private var dismiss
    private static let rows: [(key: String,action: String)] = [
        ("W A S D or arrows","Fly; forward follows the view"),
        ("E or Space / Q","Fly up / down"),
        ("Shift","Fly four times faster"),
        ("+ / −","Double / halve the flight speed"),
        ("Mouse / Tab","Free look starts on opening; Tab switches to the pointer"),
        ("Tab / Shift-Tab in a form","Move to the next / previous field"),
        ("Hold the right button","Look temporarily while in pointer mode"),
        ("Shift + `","Return focus to the scene and look around"),
        ("Mouse wheel while looking","Double / halve the flight speed; trackpad scrolling does not"),
        ("Hold Option while looking","Show the pointer for a moment"),
        ("Click / Shift-click","Select one block / extend from the selection anchor"),
        ("1 / 2","Set corner A / B at the camera position"),
        ("Click a creature","Select it and show its data; the outline shows what the pointer is on"),
        ("I / U","Open Individual / Structure"),
        ("Middle button","Use the block under the pointer as the material"),
        ("Return","Apply the ready preview"),
        ("Escape","Cancel the current gesture or preview, close a panel, then return to look"),
        ("⌘Q / close window","Review unsaved changes and quit"),
        ("⌘Z / ⇧⌘Z","Undo / Redo; Cancel while a preview is open"),
        ("⌘S","Save the world or structure; in a player editor, save that profile"),
        ("M","Open or close the full workspace map"),
        ("F","Frame the selection or structure; center the open map"),
        ("Map click / double-click","Select a block / go there and close the map"),
        ("Drag in the 3D view","Turn the selection; hold to pause the rotation")
    ]

    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            Text("Controls and keys").font(Appearance.title)
            Grid(alignment: .leading,horizontalSpacing: 16,verticalSpacing: 6) {
                ForEach(Self.rows,id: \.key) { row in
                    GridRow {
                        Text(row.key)
                        Text(row.action).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                    }
                }
            }
            PanelNote("Keys follow their position on the keyboard, so they also work with other input languages.")
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 560).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }
}
