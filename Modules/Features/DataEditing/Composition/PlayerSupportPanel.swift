import DataEditing
import DataUI
import Document
import Formats
import Observation
import PixelUI
import SwiftUI
import WorldModel

@Observable @MainActor final class PlayerMoveInput {
    var expanded = false
    var coordinates = ["", "", ""]
    var dimension = "minecraft:overworld"
    var entered = false
    var message = ""
    var owner: PlayerSupportRequest?

    func reset(from player: PlayerData?) {
        coordinates = player?.position.map { [String($0.x), String($0.y), String($0.z)] } ?? ["", "", ""]
        dimension = player?.dimension ?? "minecraft:overworld"
        entered = false
        message = ""
    }
}

struct PlayerSupportPanel: View {
    @Bindable var session: DocumentSession
    @ObservedObject var players: PlayerSession
    let id: String
    @State private var input: PlayerMoveInput
    @State private var death: PlayerDestination?
    @State private var deathNote = "Reading the last death location…"

    init(session: DocumentSession, players: PlayerSession, id: String, input: PlayerMoveInput? = nil) {
        self.session = session
        self.players = players
        self.id = id
        if let input {
            _input = State(initialValue: input)
        } else {
            let input = PlayerMoveInput()
            input.owner = players.supportRequest(for: id)
            input.reset(from: players.documentData(for: id))
            _input = State(initialValue: input)
        }
    }

    private var request: PlayerSupportRequest { players.supportRequest(for: id) }
    private var unavailable: Bool {
        session.dataWork.accepting || players.busy || players.chosen != id || session.editing?.busy != false || session.editing?.fileBusy != false
            || session.editing?.preview != nil || session.editing?.playerPreview == true
    }
    private var readOnly: Bool { players.documentData(for: id)?.canSave != true }
    private var dimensions: [String] {
        Array(Set(session.dimensions.map(\.id) + ["minecraft:overworld", "minecraft:the_nether", "minecraft:the_end", input.dimension])).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Appearance.grid) {
            PixelActionGroup {
                TextActionButton(
                    "Move player", symbol: "move.3d",
                    detail: "Open or close the destination fields here. Apply move accepts the destination. Save player writes the profile.",
                    disabledReason: readOnly ? "This profile is read only" : nil
                ) {
                    input.expanded.toggle()
                    if !input.expanded { input.reset(from: players.documentData(for: id)) }
                }
                IconActionButton(
                    CommandIcon.goTo.symbol, title: "Go to last death",
                    detail: "Frame the saved death location. A different dimension opens its terrain.\n" + deathNote,
                    disabledReason: death == nil ? deathNote : nil
                ) { Task { await session.goToLastDeath(id: id) } }.frame(width: Appearance.controlHeight)
            }
            if input.expanded { movementControls }
        }.font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading).disabled(unavailable)
            .task(id: request) { await refresh() }
    }

    var controls: AnyView { AnyView(movementControls) }

    private var movementControls: some View {
        VStack(alignment: .leading, spacing: 4) {
            PixelPicker(
                title: "Destination dimension",
                selection: Binding(
                    get: { input.dimension },
                    set: {
                        input.dimension = $0
                        markEntered()
                    }), values: dimensions, label: { $0.hasPrefix("minecraft:") ? ObjectNames.display($0) : $0 }
            ).hoverHint("Destination dimension\nChoose the dimension for this move. Apply move accepts the destination in the profile; Save player writes it.")
            PositionTextFields(
                title: "Destination",
                values: { axis in
                    Binding(
                        get: { input.coordinates[axis] },
                        set: {
                            input.coordinates[axis] = $0
                            markEntered()
                        })
                },
                detail: { axis in
                    NBTFieldRule.player([.key("Pos"), .index(axis)])!.hint
                        + " blocks. Use a decimal point. Apply move accepts this destination in memory; Save player writes the profile."
                })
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
                TextActionButton(
                    "Apply move", symbol: "checkmark",
                    detail: "Change the profile's position and dimension in memory. Undo is available; Save player writes it.",
                    disabledReason: readOnly ? "This profile is read only" : nil
                ) { move() }
            }
            if !input.message.isEmpty {
                Text(input.message).font(Appearance.note).lineLimit(2).hoverHint(input.message).frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }.font(Appearance.body).frame(maxWidth: .infinity, alignment: .leading).disabled(unavailable)
    }

    private func refresh() async {
        guard !Task.isCancelled else { return }
        let request = self.request
        if input.owner?.scope != request.scope || input.owner?.playerID != request.playerID {
            input.expanded = false
            input.owner = request
            input.reset(from: players.documentData(for: id))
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
            if !input.entered, let position = snapshot.position, let currentDimension = snapshot.dimension {
                input.coordinates = [position.x, position.y, position.z].map { String($0) }
                input.dimension = currentDimension
            }
        } catch is CancellationError {} catch {
            guard !Task.isCancelled, players.chosen == id, self.request == request else { return }
            death = nil
            deathNote = error.localizedDescription
        }
    }

    private func setDestination(_ destination: PlayerDestination) {
        input.coordinates = [destination.position.x, destination.position.y, destination.position.z].map { String($0) }
        input.dimension = destination.dimension
        markEntered()
    }

    private func markEntered() {
        input.owner = request
        input.entered = true
    }

    private func move() {
        do {
            let target = try PlayerSupport.destination(
                x: input.coordinates[0], y: input.coordinates[1], z: input.coordinates[2], dimension: input.dimension)
            input.message = ""
            let owner = input.owner
            session.requestPlayerSupport(.move(target), id: id) { applied in
                guard input.owner == owner else { return }
                if applied { input.entered = false } else { input.message = players.status }
            }
        } catch { input.message = error.localizedDescription }
    }
}
