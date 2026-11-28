import PixelUI
import SwiftUI

struct WelcomeScreen: View {
    @Bindable var session: DocumentSession
    private var opening: DocumentSession { session.workshop.opening ?? session }
    private var busy: Bool { opening.openingStage != nil || session.workshop.busy }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Structura").font(Appearance.font(27))
                        Text("Create a structure or continue in a Minecraft world.").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                    }
                    HStack(spacing: Appearance.grid) {
                        TextActionButton("Open world…", symbol: CommandIcon.open.symbol, detail: "Open a Minecraft world folder or level.dat. ⌘O") {
                            session.chooseWorld()
                        }
                        .accessibilityIdentifier("welcome.open-world")
                        TextActionButton("Open structure…", symbol: CommandIcon.openStructure.symbol, detail: "Open a structure file in any supported format.")
                        {
                            session.workshop.openFile()
                        }
                        .accessibilityIdentifier("welcome.open-structure")
                        TextActionButton("Open Jigsaw…", symbol: CommandIcon.jigsaw.symbol, detail: "Open a prepared pack and explore its variations.") {
                            session.openJigsawProject()
                        }.accessibilityIdentifier("welcome.open-jigsaw")
                    }.disabled(busy)
                    if geometry.size.width >= 760 {
                        HStack(alignment: .top, spacing: 40) {
                            actions.frame(width: 280)
                            worlds
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 24) {
                            actions
                            worlds
                        }
                    }
                }.frame(maxWidth: 880, alignment: .leading).padding(24)
                    .frame(maxWidth: .infinity, alignment: .top)
            }.background(Appearance.paper)
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextActionButton("New structure", symbol: CommandIcon.newStructure.symbol, detail: "Start an empty structure on a build grid. ⌘N") {
                session.workshop.createEmpty()
            }.disabled(busy).accessibilityIdentifier("welcome.new-structure")
            if let editor = session.workshop.editor {
                Button {
                    session.workshop.resume()
                } label: {
                    HStack(spacing: 10) {
                        ActionIcon("cube.transparent").frame(width: 20)
                        Text(editor.documentContextTitle).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        ActionIcon("arrow.up.right").font(.system(size: 10))
                    }.padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(WelcomeWorldRowStyle()).disabled(busy)
                    .hoverHint("Edit structure\n" + editor.documentContextTitle + ". Continue with its pending changes and history.")
            }
            if session.client == nil {
                Text("Minecraft textures are required. Choose an installed Java client to get started.")
                    .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
                TextActionButton("Choose Minecraft client…", symbol: CommandIcon.open.symbol, detail: "Use textures and models from an installed client JAR.") {
                    session.chooseClient()
                }.disabled(busy)
            }
            if busy { OpeningProgressNotice(session: opening) }
            if let failure = session.openingFailure { OpeningFailureNotice(session: session, failure: failure) }
            if !session.issues.issues.isEmpty {
                IconActionButton(
                    CommandIcon.issues.symbol, title: "Issues",
                    detail: "\(session.issues.issues.count) recorded issues. Read errors and recovery details for this session."
                ) {
                    session.sheet = .issues
                }
            }
        }
    }

    private var worlds: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Worlds").font(Appearance.title)
            Text("Recent and installed saves").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
            if session.catalog.worldShortcuts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ActionIcon("folder").font(.system(size: 24)).foregroundStyle(Appearance.secondaryInk)
                    Text(session.catalog.refreshing ? "Looking for worlds…" : "No worlds found yet").font(Appearance.body)
                    Text("Open a world or structure, or create a new structure.").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                }.frame(maxWidth: .infinity, minHeight: 144, alignment: .leading)
            } else {
                ForEach(Array(session.catalog.worldShortcuts.prefix(8))) { world in
                    Button {
                        session.chooseShortcut(world.url, available: world.available)
                    } label: {
                        HStack(spacing: 12) {
                            ActionIcon("folder").font(.system(size: 18)).frame(width: 24)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(world.name).lineLimit(1)
                                Text(world.available ? world.url.deletingLastPathComponent().path : "Unavailable · Choose a new location")
                                    .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 0)
                            ActionIcon("arrow.up.forward").font(.system(size: 10)).foregroundStyle(Appearance.secondaryInk)
                        }.padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(WelcomeWorldRowStyle()).hoverHint("\(world.available ? "Open" : "Locate") \(world.name)\n\(world.url.path)")
                        .accessibilityLabel("\(world.available ? "Open" : "Locate") \(world.name)").accessibilityHint(world.url.path).disabled(busy)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct WelcomeWorldRowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.offset(y: enabled && configuration.isPressed ? 1 : 0)
            .background(
                enabled && configuration.isPressed ? Appearance.pressed : enabled && hovered ? Appearance.hover : .clear, in: RoundedRectangle(cornerRadius: 6)
            )
            .opacity(enabled ? 1 : 0.45).onHover { hovered = $0 }
    }
}

struct OpeningProgressNotice: View {
    let session: DocumentSession
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            let progress = session.loading?.snapshot
            VStack(alignment: .leading, spacing: 8) {
                Text("Opening " + session.openingName).font(Appearance.body).lineLimit(2)
                HStack {
                    Text(progress?.step.title ?? "Preparing structure…").font(Appearance.note).lineLimit(1)
                    Spacer(minLength: 4)
                    if let fraction = progress?.step.fraction {
                        Text("\(Int(min(1,max(0,fraction))*100))%").font(Appearance.note).monospacedDigit()
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                PixelProgressBar(value: progress?.step.fraction, height: 5)
                IconActionButton(CommandIcon.stop.symbol, title: "Cancel opening · Esc", detail: "Keep the previous document and discard the pending opening.")
                {
                    session.cancelOpening()
                }
            }.padding(12).background(Appearance.input, in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
