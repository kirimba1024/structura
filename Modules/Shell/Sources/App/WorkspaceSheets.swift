import MapsCore
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import Voxel

enum WorkspaceSheet: String, Identifiable {
    case goTo, controls, issues, exit, players, findFiles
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
        VStack(alignment: .leading, spacing: 12) {
            Text("Go to coordinates").font(Appearance.title)
            HStack {
                ForEach(0..<3, id: \.self) { axis in
                    TextField("", text: [$x, $y, $z][axis]).modifier(
                        PixelTextFieldAppearance(
                            axis: axis, title: "Camera destination",
                            detail:
                                "Range: \(axis == 1 ? WorldLimits.height.lowerBound : WorldLimits.horizontal.lowerBound)…\(axis == 1 ? WorldLimits.height.upperBound - 1 : WorldLimits.horizontal.upperBound) blocks. Move the camera to this block. Terrain around it loads while you look around. World contents stay unchanged."
                        ))
                }
                Text("blocks").font(Appearance.note)
            }
            if !problem.isEmpty { Text(problem).fixedSize(horizontal: false, vertical: true) }
            PixelActionGroup {
                IconActionButton(CommandIcon.cancel.symbol, title: "Cancel", detail: "Close the destination form and keep the current camera and document.") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                IconActionButton(
                    CommandIcon.goTo.symbol, title: "Go", detail: "Move the camera to the entered destination. This does not move or edit world objects."
                ) {
                    go()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 400).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }

    private func go() {
        func number(_ text: String) -> Int? { Int(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−", with: "-")) }
        guard let x = number(x), let y = number(y), let z = number(z), WorldLimits.contains(x: x, y: y, z: z) else {
            problem = "Enter whole numbers: X and Z within ±30,000,000, Y from −2048 to 2047."
            return
        }
        session.moveCamera(to: SIMD3(Double(x) + 0.5, Double(y) + 0.5, Double(z) + 0.5))
        dismiss()
    }
}

struct ControlsSheet: View {
    @Environment(\.dismiss) private var dismiss
    private static let groups: [(title: String, rows: [(key: String, action: String)])] = [
        (
            "Fly",
            [
                ("W A S D or arrows", "Fly; forward follows the view"),
                ("E or Space / Q", "Fly up / down"),
                ("Shift", "Fly four times faster"),
                ("+ / −", "Double / halve the flight speed"),
                ("Mouse / Tab", "Free look starts on opening; Tab switches to the pointer"),
                ("Hold the right button", "Look temporarily while in pointer mode"),
                ("Shift + `", "Return focus to the scene and look around"),
                ("Mouse wheel while looking", "Double / halve the flight speed; trackpad scrolling does not"),
                ("Hold Option while looking", "Show the pointer for a moment"),
            ]
        ),
        (
            "Select",
            [
                ("Click / Shift-click", "Select one block / extend from the selection anchor"),
                ("Triple-click", "Select and frame the target in the scene"),
                ("1 / 2", "Set corner A / B at the camera position"),
                ("Click a creature", "Select it and show its data; the outline shows what the pointer is on"),
                ("⌘A in Isolate", "Select the entire volume inside the current bounds"),
                ("⇧⌘A", "Deselect"),
                ("Arrows with a selected handle", "Adjust a selection boundary by one block; hold Shift for ten"),
                ("Page Up / Page Down with a handle", "Adjust the selected boundary vertically"),
            ]
        ),
        (
            "Edit",
            [
                ("Right-click / I / i", "Selection actions near the selected object"),
                ("U", "Open Isolate"),
                ("B", "Open Paint and the material catalogue"),
                ("R / Shift-R", "Rotate blocks or a placement preview around Y; Shift reverses the direction"),
                ("Trackpad rotate", "Turn a block selection or placement preview in quarter turns"),
                ("Delete / Backspace", "Delete the selection; dismiss a virtual structure"),
                ("⌘C / ⌘X / ⌘V", "Copy / Move / Paste the selection"),
                ("Return", "Apply the ready preview"),
                ("⌘Z / ⇧⌘Z", "Undo / Redo accepted changes; focused text uses its own history"),
                ("Cancel / Esc", "Discard the current preview and keep accepted changes"),
                ("⌘S", "Save the world or structure; in a player editor, save that profile"),
            ]
        ),
        (
            "View",
            [
                ("Tab / Shift-Tab in a form", "Move to the next / previous field"),
                ("⌘\\", "Hide or show the inspector and maps"),
                ("Escape", "Cancel or return to look; press again to review quitting"),
                ("⌘Q / close window", "Review unsaved changes and quit"),
                ("Drag in the small object preview", "Turn the preview; manual dragging pauses its rotation"),
                ("Right-drag in a structure or Isolate", "Orbit the scene; wheel or pinch zooms"),
            ]
        ),
        (
            "Map",
            [
                ("M", "Open or close the full workspace map"),
                ("F", "Frame the selection or structure; center the open map"),
                ("Click on a flat map", "Select terrain or a visible marker"),
                ("Double-click on the map", "Go to the target in 3D"),
            ]
        ),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Controls and keys").font(Appearance.title)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(Self.groups, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.title).font(Appearance.body).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                                ForEach(group.rows, id: \.key) { row in
                                    GridRow(alignment: .top) {
                                        Text(row.key).font(Appearance.note).frame(width: 180, alignment: .leading)
                                        Text(row.action).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
            }.frame(height: 300)
            PanelNote("Keys follow their position on the keyboard, so they also work with other input languages.")
            PixelActionGroup {
                IconActionButton(
                    CommandIcon.cancel.symbol, title: "Done", detail: "Close the controls reference and return to the editor. Data stays unchanged."
                ) { dismiss() }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 560).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }
}
