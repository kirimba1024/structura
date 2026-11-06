import Editing
import Jigsaw
import PixelUI
import SwiftUI

struct JigsawStartView: View {
    let session: DocumentSession
    @Bindable private var workspace: JigsawWorkspace

    init(session: DocumentSession) {
        self.session = session
        workspace = session.application.jigsaw
    }

    private var creating: Bool { workspace.project == nil || workspace.creatingProject }
    private var busy: Bool { workspace.busy || session.application.jigsawCommandBusy || source?.editing?.busy == true }
    private var source: DocumentSession? { session.workshop.jigsawReturnDocument }
    private var captureTitle: String {
        if source?.editing?.isolation != nil { return "Use this structure" }
        return source?.editing?.selection == nil ? "Use open structure" : "Use this selection"
    }
    private var selection: String? {
        guard let editing = source?.editing, let area = editing.isolation ?? editing.selection ?? editing.documentBounds else { return nil }
        return area.description
    }

    var body: some View {
        if workspace.browsingMinecraftExamples { JigsawMinecraftExamplesView(session: session) } else { start }
    }

    private var start: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(creating ? "Jigsaw Project" : "Add your first part").font(Appearance.title)
                        Text(
                            creating
                                ? "Build from connected parts. A template is one Minecraft .nbt structure; import it as a named part, then connect more parts and export a datapack."
                                : "Start \(workspace.project?.title ?? "") with one NBT template. It becomes a part of this project; more parts can join it later."
                        )
                        .font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Text(creating ? "Project name" : "Part name").font(Appearance.body)
                            PanelHelp(
                                "Template: one Minecraft NBT file. Part: a named template used in this project. Building: the result assembled from parts. Jigsaw Project: the Structura working file with parts, pools and generation rules. Datapack: the Minecraft resources exported from the project."
                            )
                        }
                        TextField(
                            "", text: creating ? $workspace.newProjectName : $workspace.newPartName,
                            prompt: Text(creating ? "My castle" : "Entrance hall").foregroundStyle(Appearance.secondaryInk)
                        )
                        .modifier(PixelTextFieldAppearance()).accessibilityLabel(creating ? "Project name" : "Part name")
                        .onSubmit { if creating { session.newJigsawProject(name: workspace.newProjectName) } }
                        .disabled(busy)
                    }.frame(maxWidth: 400)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                        if creating {
                            card("Create project", detail: "Start with your own buildings.", picture: .building) {
                                session.newJigsawProject(name: workspace.newProjectName)
                            }
                            card("Try a ready example", detail: "Explore five rooms and their connections.", picture: .example) {
                                session.newJigsawProject(name: workspace.newProjectName, example: true)
                            }
                            card("Minecraft examples", detail: "Make your own copy of a village, bastion or another local example.", picture: .building) {
                                session.showMinecraftJigsawExamples()
                            }
                        } else {
                            card("Import a template…", detail: "Use one Minecraft .nbt file as an independent project part.", picture: .file) {
                                session.importNamedJigsawPart()
                            }
                            if let selection {
                                card(captureTitle, detail: selection + " from " + (source?.documentName ?? "your document"), picture: .selection) {
                                    session.captureNamedJigsawPart()
                                }
                            } else {
                                card("Choose blocks in your world", detail: "Select a building, then return here to add it.", picture: .selection) {
                                    session.workshop.returnToDocument()
                                }
                            }
                        }
                    }.disabled(busy)
                    HStack(spacing: 4) {
                        if creating {
                            action("Open a project…", symbol: "folder") { session.openJigsawProject() }
                            action("Import a datapack…", symbol: "tray.and.arrow.down") { session.importJigsawPack() }
                        } else {
                            action("New project", symbol: "plus") { session.showNewJigsawProject() }
                            action("Open a project…", symbol: "folder") { session.openJigsawProject() }
                        }
                    }.font(Appearance.body).buttonStyle(PixelButtonStyle()).frame(maxWidth: .infinity, alignment: .center).disabled(busy)
                    if workspace.creatingProject, workspace.project != nil {
                        Button("Keep current project") { workspace.creatingProject = false }.buttonStyle(PixelButtonStyle()).disabled(busy)
                    }
                    if busy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(workspace.message.isEmpty ? "Preparing your structure…" : workspace.message).font(Appearance.note)
                            if workspace.busy {
                                IconActionButton("stop", title: "Stop operation", detail: "Cancel preparation. Accepted file writes finish first.") {
                                    workspace.cancel()
                                }.disabled(workspace.writing)
                            }
                        }
                    }
                    if !workspace.error.isEmpty { PanelNote(workspace.error).foregroundStyle(.red).textSelection(.enabled) }
                }.padding(24).frame(maxWidth: 760).frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .top)
            }.background(Appearance.paper).foregroundStyle(Appearance.ink)
                .accessibilityElement(children: .contain).accessibilityLabel("Jigsaw start")
        }
    }

    private func action(_ title: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 4) {
                ActionIcon(symbol).font(.system(size: 16, weight: .medium)).frame(width: 20, height: 20)
                Text(title)
            }
        }.accessibilityLabel(title).hoverHint(title)
    }

    private func card(_ title: String, detail: String, picture: JigsawStartPicture.Kind, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                JigsawStartPicture(kind: picture).frame(height: 84).accessibilityHidden(true)
                HStack(spacing: 8) {
                    Text(title).font(Appearance.body).lineLimit(2)
                    Spacer(minLength: 0)
                    ActionIcon("arrow.right").font(.system(size: 14, weight: .medium))
                }
                Text(detail).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(12).frame(maxWidth: .infinity, minHeight: 160, alignment: .topLeading).contentShape(Rectangle())
        }.buttonStyle(JigsawStartCardStyle()).hoverHint(title + "\n" + detail).accessibilityLabel(title).accessibilityHint(detail)
    }
}

struct JigsawStartCardStyle: ButtonStyle {
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(enabled ? Appearance.ink : Appearance.secondaryInk)
            .offset(y: enabled && configuration.isPressed ? 1 : 0)
            .background(
                enabled && configuration.isPressed ? Appearance.pressed : enabled && hovered ? Appearance.hover : enabled ? Appearance.input : Appearance.paper
            )
            .border(enabled && hovered ? Appearance.accent : Appearance.muted, width: enabled && hovered ? 2 : 1)
            .onHover { hovered = enabled && $0 }
    }
}

private struct JigsawStartPicture: View {
    enum Kind { case building, example, file, selection }
    let kind: Kind

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 280, y: size.height / 84)
            func line(_ a: CGPoint, _ b: CGPoint) {
                var path = Path()
                path.move(to: a)
                path.addLine(to: b)
                context.stroke(path, with: .color(Appearance.accent), style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
            }
            func cube(_ x: CGFloat, _ y: CGFloat, width: CGFloat = 26, height: CGFloat = 25, color: Color = Appearance.accent) {
                let top = CGPoint(x: x, y: y - height)
                let right = CGPoint(x: x + width, y: y - height / 2)
                let front = CGPoint(x: x, y: y)
                let left = CGPoint(x: x - width, y: y - height / 2)
                for (points, opacity) in [
                    ([top, right, front, left], 0.28), ([left, front, CGPoint(x: x, y: y + height), CGPoint(x: x - width, y: y + height / 2)], 0.65),
                    ([front, right, CGPoint(x: x + width, y: y + height / 2), CGPoint(x: x, y: y + height)], 0.9),
                ] {
                    var path = Path()
                    path.addLines(points)
                    path.closeSubpath()
                    context.fill(path, with: .color(color.opacity(opacity)))
                    context.stroke(path, with: .color(Appearance.ink.opacity(0.6)), lineWidth: 1)
                }
            }
            if kind == .example {
                for x: CGFloat in [64, 116, 168] { line(CGPoint(x: x, y: 47), CGPoint(x: x + 52, y: 47)) }
                line(CGPoint(x: 142, y: 27), CGPoint(x: 142, y: 63))
                for (x, y) in [(CGFloat(60), CGFloat(45)), (115, 45), (170, 45), (225, 45), (142, 20)] {
                    cube(x, y, width: 19, height: 17, color: x == 60 ? Appearance.accent : Color(red: 0.65, green: 0.47, blue: 0.20))
                }
            } else {
                cube(140, 50, width: 39, height: 27)
                cube(115, 32, width: 15, height: 26)
                cube(165, 32, width: 15, height: 26)
                if kind == .selection {
                    var path = Path()
                    path.addRect(CGRect(x: 76, y: 4, width: 128, height: 76))
                    context.stroke(path, with: .color(Appearance.accent), style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
                } else if kind == .file {
                    var path = Path()
                    path.addRect(CGRect(x: 211, y: 23, width: 30, height: 39))
                    context.fill(path, with: .color(Appearance.input))
                    context.stroke(path, with: .color(Appearance.muted), lineWidth: 1.5)
                    context.draw(Text("NBT").font(Appearance.note).foregroundColor(Appearance.ink), at: CGPoint(x: 226, y: 43))
                    line(CGPoint(x: 204, y: 44), CGPoint(x: 185, y: 44))
                }
            }
        }
    }
}
