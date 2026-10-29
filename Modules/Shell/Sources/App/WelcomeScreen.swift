import PixelUI
import SwiftUI

struct WelcomeScreen: View {
    @Bindable var session: DocumentSession
    private var opening: DocumentSession { session.workshop.opening ?? session }
    private var busy: Bool { opening.openingStage != nil || session.workshop.busy }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading,spacing: 24) {
                    VStack(alignment: .leading,spacing: 8) {
                        Text("Structura").font(Appearance.font(27))
                        Text("Create a structure or continue in a Minecraft world.").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                    }
                    if geometry.size.width >= 760 {
                        HStack(alignment: .top,spacing: 40) {
                            actions.frame(width: 280)
                            worlds
                        }
                    } else {
                        VStack(alignment: .leading,spacing: 24) { actions; worlds }
                    }
                }.frame(maxWidth: 880,alignment: .leading).padding(24)
                    .padding(.top,min(64,max(0,geometry.size.height*0.08)))
                    .frame(maxWidth: .infinity,alignment: .top)
            }.background(Appearance.paper)
        }
    }

    private var actions: some View {
        VStack(alignment: .leading,spacing: 12) {
            WelcomeAction(symbol: "plus.square",title: "New structure",key: "⌘N",detail: "Start an empty structure on a build grid.",primary: true) { session.workshop.createEmpty() }.disabled(busy)
            WelcomeAction(symbol: "folder",title: "Open…",key: "⌘O",detail: "Choose a world folder or a structure file.") { session.chooseWorld() }.disabled(busy)
            WelcomeAction(symbol: "square.grid.2x2",title: "Structure collection…",detail: "Browse and review your collection, then open one structure to edit.") { session.workshop.browseCollection() }.disabled(busy)
            if let editor = session.workshop.editor {
                Button { session.workshop.resume() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "cube.transparent").frame(width: 20)
                        Text(editor.documentContextTitle).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(.system(size: 10))
                    }.padding(.horizontal,8).frame(maxWidth: .infinity,minHeight: 36,alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(WelcomeWorldRowStyle()).disabled(busy)
                    .hoverHint("Edit structure\n"+editor.documentContextTitle+". Continue with its pending changes and history.")
            }
            if session.client == nil {
                Text("Minecraft textures are required. Choose an installed Java client to get started.")
                    .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false,vertical: true)
                WelcomeAction(symbol: "shippingbox",title: "Choose Minecraft client…",detail: "Use textures and models from an installed client JAR.") { session.chooseClient() }.disabled(busy)
            }
            if busy { OpeningProgressNotice(session: opening) }
            if let failure = session.openingFailure { OpeningFailureNotice(session: session,failure: failure) }
            if !session.issues.issues.isEmpty {
                Button { session.sheet = .issues } label: {
                    Label("Issues · \(session.issues.issues.count)",systemImage: "exclamationmark.triangle")
                }.buttonStyle(.plain).font(Appearance.note).hoverHint("Issues\nRead errors and recovery details for this session.")
            }
        }
    }

    private var worlds: some View {
        VStack(alignment: .leading,spacing: 4) {
            Text("Worlds").font(Appearance.title)
            Text("Recent and installed saves").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
            if session.catalog.worldShortcuts.isEmpty {
                VStack(alignment: .leading,spacing: 8) {
                    Image(systemName: "folder").font(.system(size: 24)).foregroundStyle(Appearance.secondaryInk)
                    Text(session.catalog.refreshing ? "Looking for worlds…" : "No worlds found yet").font(Appearance.body)
                    Text("Use Open to choose a world or structure, or create a new structure.").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                }.frame(maxWidth: .infinity,minHeight: 144,alignment: .leading)
            } else {
                ForEach(Array(session.catalog.worldShortcuts.prefix(8))) { world in
                    Button { session.chooseShortcut(world.url) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "folder").font(.system(size: 18)).frame(width: 24)
                            VStack(alignment: .leading,spacing: 3) {
                                Text(world.name).lineLimit(1)
                                Text(world.url.deletingLastPathComponent().path).font(.system(size: 11)).foregroundStyle(Appearance.secondaryInk).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.forward").font(.system(size: 10)).foregroundStyle(Appearance.secondaryInk)
                        }.padding(.horizontal,8).frame(maxWidth: .infinity,minHeight: 36,alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(WelcomeWorldRowStyle()).hoverHint("Open \(world.name)\n\(world.url.path)")
                        .accessibilityLabel("Open \(world.name)").accessibilityHint(world.url.path).disabled(busy)
                }
            }
        }.frame(maxWidth: .infinity,alignment: .topLeading)
    }
}

private struct WelcomeAction: View {
    let symbol: String
    let title: String
    var key = ""
    let detail: String
    var primary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 16,weight: .medium)).frame(width: 20)
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if !key.isEmpty { Text(key).font(Appearance.note).opacity(0.8) }
            }.padding(.horizontal,12).frame(maxWidth: .infinity,minHeight: 44)
                .foregroundStyle(primary ? Appearance.input : Appearance.ink)
        }.buttonStyle(WelcomeActionStyle(primary: primary)).hoverHint(title+"\n"+detail)
            .accessibilityLabel(title).accessibilityHint(detail)
    }
}

private struct WelcomeActionStyle: ButtonStyle {
    let primary: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(enabled ? 1 : 0.45).offset(y: enabled && configuration.isPressed ? 1 : 0).background(primary ? (configuration.isPressed ? Appearance.ink : Appearance.accent) : configuration.isPressed ? Appearance.pressed : hovered ? Appearance.hover : Appearance.input,in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(primary ? Appearance.accent : Appearance.muted.opacity(0.5)) }
            .onHover { hovered = $0 }
    }
}

private struct WelcomeWorldRowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.offset(y: enabled && configuration.isPressed ? 1 : 0)
            .background(enabled && configuration.isPressed ? Appearance.pressed : enabled && hovered ? Appearance.hover : .clear,in: RoundedRectangle(cornerRadius: 6))
            .opacity(enabled ? 1 : 0.45).onHover { hovered = $0 }
    }
}

struct OpeningProgressNotice: View {
    let session: DocumentSession
    var body: some View {
        TimelineView(.periodic(from: .now,by: 0.2)) { _ in
            let progress = session.loading?.snapshot
            VStack(alignment: .leading,spacing: 8) {
                Text("Opening "+session.openingName).font(Appearance.body).lineLimit(2)
                HStack {
                    Text(progress?.step.title ?? "Preparing structure…").font(Appearance.note).lineLimit(1)
                    Spacer(minLength: 4)
                    if let fraction = progress?.step.fraction { Text("\(Int(min(1,max(0,fraction))*100))%").font(Appearance.note).monospacedDigit() }
                    else { ProgressView().controlSize(.small) }
                }
                PixelProgressBar(value: progress?.step.fraction,height: 5)
                Button("Cancel · Esc") { session.cancelOpening() }.buttonStyle(.plain).font(Appearance.note)
                    .hoverHint("Cancel opening\nKeep the previous document and discard the pending opening.")
            }.padding(12).background(Appearance.input,in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
