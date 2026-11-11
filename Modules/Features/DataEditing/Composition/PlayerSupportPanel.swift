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
    @State private var death: PlayerDestination?
    @State private var deathNote = "Reading the last death location…"
    @State private var message = ""
    @State private var inputOwner: PlayerSupportRequest?

    init(session: DocumentSession, players: PlayerSession, id: String) {
        self.session = session
        self.players = players
        self.id = id
        _inputOwner = State(initialValue: players.supportRequest(for: id))
        if let player = players.draftSource(for: id), let position = player.position {
            _coordinates = State(initialValue: [position.x, position.y, position.z].map { String($0) })
            _dimension = State(initialValue: player.dimension)
        }
    }

    private var request: PlayerSupportRequest { players.supportRequest(for: id) }
    private var unavailable: Bool {
        session.dataWork.accepting || players.busy || players.chosen != id || session.editing?.busy != false || session.editing?.fileBusy != false
            || session.editing?.preview != nil || session.editing?.playerPreview == true
    }
    private var readOnly: Bool { players.draftSource(for: id)?.canSave != true }
    private var dimensions: [String] {
        Array(Set(session.dimensions.map(\.id) + ["minecraft:overworld", "minecraft:the_nether", "minecraft:the_end", dimension])).sorted()
    }

    var body: some View {
        PixelActionGroup {
            IconActionButton(
                "move.3d", title: "Move player",
                detail: "Choose a destination in a fixed form, then accept it in this profile's memory. Save player writes the profile.", enabled: !readOnly
            ) { expanded.toggle() }.frame(width: Appearance.controlHeight)
                .hintPopover(isPresented: $expanded) { controls.padding(8).frame(width: 304).background(Appearance.paper).font(Appearance.note) }
            IconActionButton(
                "location", title: "Go to last death", detail: "Move the camera to the saved death location and open its dimension.\n" + deathNote,
                disabledReason: death == nil ? deathNote : nil
            ) { Task { await session.goToLastDeath(id: id) } }.frame(width: Appearance.controlHeight)
            IconActionButton(
                "clock.arrow.circlepath", title: "Restore items from backup",
                detail:
                    "Choose a player file, world folder or ZIP with the same DataVersion. Replaces these items in the draft; Undo is available. Save player writes the profile.",
                enabled: !readOnly
            ) {
                session.restorePlayerInventory(id: id)
            }.frame(width: Appearance.controlHeight)

        }.font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading).disabled(unavailable)
            .task(id: request) { await refresh() }
    }

    var controls: AnyView { AnyView(movementControls) }

    private var movementControls: some View {
        VStack(alignment: .leading, spacing: 4) {
            PixelPicker(
                title: "Destination dimension",
                selection: Binding(
                    get: { dimension },
                    set: {
                        dimension = $0
                        markEntered()
                    }), values: dimensions, label: { $0.hasPrefix("minecraft:") ? ObjectNames.display($0) : $0 }
            ).hoverHint("Destination dimension\nChoose the dimension for this move. Apply move accepts the destination in the profile; Save player writes it.")
            HStack(spacing: Appearance.grid) {
                ForEach(0..<3, id: \.self) { axis in
                    TextField(
                        "",
                        text: Binding(
                            get: { coordinates[axis] },
                            set: {
                                coordinates[axis] = $0
                                markEntered()
                            })
                    )
                    .modifier(
                        PixelTextFieldAppearance(
                            axis: axis, title: "Destination",
                            detail: "Set the player's destination in the selected dimension. Apply move accepts it in memory; Save player writes the profile."))
                }
            }
            PixelActionGroup {
                IconActionButton(
                    "camera", title: "Use camera",
                    detail: "Fill the destination from the current camera position and dimension. The player stays unchanged until Apply move."
                ) { setDestination(PlayerDestination(position: session.camera.position, dimension: session.dimensionID)) }.frame(
                    width: Appearance.controlHeight)
                IconActionButton(
                    "clock.arrow.circlepath", title: "Use last death",
                    detail: "Fill the destination from this player's saved last death location. The player stays unchanged until Apply move.",
                    disabledReason: death == nil ? deathNote : nil
                ) { if let death { setDestination(death) } }.frame(width: Appearance.controlHeight)
                IconActionButton(
                    "checkmark", title: "Apply move",
                    detail: "Change the profile's position and dimension in memory. Undo is available; Save player writes it.", enabled: !readOnly
                ) { move() }.frame(width: Appearance.controlHeight)
            }
            if !message.isEmpty { Text(message).font(Appearance.note).lineLimit(2).hoverHint(message).frame(maxWidth: .infinity, alignment: .topLeading) }
        }.font(Appearance.body).frame(maxWidth: .infinity, alignment: .leading).disabled(unavailable)
    }

    private func refresh() async {
        guard !Task.isCancelled else { return }
        let request = self.request
        if inputOwner?.scope != request.scope || inputOwner?.playerID != request.playerID {
            entered = false
            message = ""
            inputOwner = request
            let player = players.draftSource(for: id)
            coordinates = player?.position.map { [$0.x, $0.y, $0.z].map { String($0) } } ?? ["", "", ""]
            dimension = player?.dimension ?? "minecraft:overworld"
        }
        death = nil
        deathNote = "Reading the last death location…"
        do {
            let snapshot = try await players.supportSnapshot(request)
            guard !Task.isCancelled, players.chosen == id, self.request == request else { return }
            death = snapshot.death
            deathNote =
                snapshot.death.map {
                    "Last death · \(ObjectNames.display($0.dimension)) · \(Int($0.position.x)), \(Int($0.position.y)), \(Int($0.position.z))"
                } ?? snapshot.deathIssue ?? "No last death location is saved in this profile"
            if !entered, let position = snapshot.position, let currentDimension = snapshot.dimension {
                coordinates = [position.x, position.y, position.z].map { String($0) }
                dimension = currentDimension
            }
        } catch is CancellationError {} catch {
            guard !Task.isCancelled, players.chosen == id, self.request == request else { return }
            death = nil
            deathNote = error.localizedDescription
        }
    }

    private func setDestination(_ destination: PlayerDestination) {
        coordinates = [destination.position.x, destination.position.y, destination.position.z].map { String($0) }
        dimension = destination.dimension
        markEntered()
    }

    private func markEntered() {
        inputOwner = request
        entered = true
    }

    private func move() {
        do {
            let target = try PlayerSupport.destination(x: coordinates[0], y: coordinates[1], z: coordinates[2], dimension: dimension)
            message = ""
            session.requestPlayerSupport(.move(target), id: id) { applied in
                if applied { entered = false } else { message = players.status }
            }
        } catch { message = error.localizedDescription }
    }
}
