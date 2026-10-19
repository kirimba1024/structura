import DataEditing
import DataUI
import Document
import Formats
import PixelUI
import SwiftUI
import WorldModel

struct PlayerSupportPanel: View {
    @Bindable var session: DocumentSession
    @ObservedObject var players: PlayerSession
    let id: String
    @State private var expanded = false
    @State private var coordinates = ["", "", ""]
    @State private var dimension = "minecraft:overworld"
    @State private var entered = false
    @State private var working = false
    @State private var death: PlayerDestination?
    @State private var deathNote = "Reading the last death location…"
    @State private var message = ""

    init(session: DocumentSession, players: PlayerSession, id: String, initiallyExpanded: Bool = false) {
        self.session = session
        self.players = players
        self.id = id
        _expanded = State(initialValue: initiallyExpanded)
    }

    private var text: String { players.draftText(for: id) ?? "" }
    private var unavailable: Bool {
        working || players.busy || players.chosen != id || session.editing?.busy != false || session.editing?.fileBusy != false
            || session.editing?.preview != nil || session.editing?.playerPreview == true
    }
    private var readOnly: Bool { players.draftSource(for: id)?.canSave != true }
    private var dimensions: [String] {
        Array(Set(session.dimensions.map(\.id) + ["minecraft:overworld", "minecraft:the_nether", "minecraft:the_end", dimension])).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup("Move player", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker(
                        "Dimension",
                        selection: Binding(
                            get: { dimension },
                            set: {
                                dimension = $0
                                entered = true
                            })
                    ) {
                        ForEach(dimensions, id: \.self) { value in Text(value.hasPrefix("minecraft:") ? ObjectNames.display(value) : value).tag(value) }
                    }.pickerStyle(.menu)
                    HStack(spacing: 8) {
                        ForEach(0..<3, id: \.self) { axis in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(["X", "Y", "Z"][axis])
                                TextField(
                                    ["X", "Y", "Z"][axis],
                                    text: Binding(
                                        get: { coordinates[axis] },
                                        set: {
                                            coordinates[axis] = $0
                                            entered = true
                                        })
                                )
                                .modifier(PixelTextFieldAppearance()).accessibilityLabel("Destination " + ["X", "Y", "Z"][axis])
                            }.frame(maxWidth: .infinity)
                        }
                    }
                    HStack(spacing: 8) {
                        Button("Use camera") { setDestination(PlayerDestination(position: session.camera.position, dimension: session.dimensionID)) }
                        Button("Use last death") { if let death { setDestination(death) } }.disabled(death == nil)
                            .hoverHint(death == nil ? deathNote : "Fill the destination from this player's saved last death location.")
                    }
                    Button("Apply move") { move() }.disabled(readOnly)
                        .hoverHint("Move player\nChange the profile's position and dimension in memory. Undo is available; Save player writes it.")
                    if !message.isEmpty { PanelNote(message) }
                }.padding(.top, 8)
            }
            Button("Go to last death") { Task { await session.goToLastDeath(id: id) } }.disabled(death == nil)
                .hoverHint("Go to last death\nMove the camera to the saved death location and open its dimension.\n" + deathNote)
            PanelNote(deathNote)
            Button("Restore inventory from backup…") {
                session.restorePlayerInventory(id: id)
            }.disabled(readOnly)
                .hoverHint(
                    "Restore items from backup\nChoose a player file, world folder or ZIP with the same DataVersion. Replaces these items in the draft; Undo is available. Save player writes the profile."
                )
        }.font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading).disabled(unavailable)
            .task(id: text) { await refresh() }
    }

    private func refresh() async {
        let source = text
        do {
            let player = players.draftSource(for: id)
            let (position, currentDimension, location, note) = try await players.worker.runCancellable { check in
                let root = try SNBT.decode(source, check: check)
                let current = player?.replacing(root)
                do {
                    let death = try PlayerSupport.deathLocation(root)
                    return (
                        current?.position, current?.dimension, Optional(death),
                        "Last death · \(ObjectNames.display(death.dimension)) · \(Int(death.position.x)), \(Int(death.position.y)), \(Int(death.position.z))"
                    )
                } catch { return (current?.position, current?.dimension, nil, error.localizedDescription) }
            }
            guard !Task.isCancelled, text == source else { return }
            death = location
            deathNote = note
            if !entered, let position, let currentDimension {
                coordinates = [position.x, position.y, position.z].map { String($0) }
                dimension = currentDimension
            }
        } catch {
            guard !Task.isCancelled, text == source else { return }
            death = nil
            deathNote = error.localizedDescription
        }
    }

    private func setDestination(_ destination: PlayerDestination) {
        coordinates = [destination.position.x, destination.position.y, destination.position.z].map { String($0) }
        dimension = destination.dimension
        entered = true
    }

    private func move() {
        do {
            let target = try PlayerSupport.destination(x: coordinates[0], y: coordinates[1], z: coordinates[2], dimension: dimension)
            message = ""
            working = true
            Task {
                let applied = await session.applyPlayerSupport(.move(target), id: id)
                working = false
                if applied { entered = false } else { message = players.status }
            }
        } catch { message = error.localizedDescription }
    }
}
