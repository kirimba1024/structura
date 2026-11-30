import Assets
import Concurrency
import DataEditing
import Document
import Formats
import Meshing
import PixelUI
import SwiftUI
import WorldModel

package struct InventoryWorkspace: View {
    @Binding package var text: String
    package let entities: Bool
    package let dataVersion: Int
    package let gameVersion: Int
    package let materials: MaterialLibrary?
    package let worker: WorkPool
    package var copyBaseline: @MainActor () async throws -> NBT? = { nil }
    package var copyItem: (@MainActor (InventoryItemCopy) -> Bool)? = nil
    package var input: InventoryInputSession? = nil
    package var acceptance = InventoryGridPanel.documentAcceptance
    package var properties: NBTPropertiesInputSession? = nil
    package var tree: NBTTreeInput? = nil
    package var selectedObject = false
    @State private var targets: [InventoryTarget]?
    @State private var names: [String: String] = [:]
    @State private var chosen = ""
    @State private var message = ""
    @State private var localRoots = NBTRootSession()
    private var roots: NBTRootSession { input?.roots ?? tree?.roots ?? localRoots }
    private struct Request: Hashable {
        let text: NBTString
        let owner: ObjectIdentifier
        let entities: Bool
        let selectedObject: Bool
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let targets {
                if let target = targets.first(where: { $0.id == chosen }) {
                    if targets.count > 1 {
                        PixelPicker(title: "Inventory", selection: $chosen, values: targets.map(\.id), label: { names[$0] ?? $0 }).hoverHint(target.label)
                    }
                    InventoryGridPanel(
                        text: $text, dataVersion: dataVersion, gameVersion: gameVersion, key: target.key, materials: materials, acceptance: acceptance,
                        path: target.path,
                        copyBaseline: copyBaseline, copyItem: target.equipment ? nil : copyItem, input: input, entityEquipment: target.equipment,
                        properties: properties, tree: tree, roots: roots
                    ).id(target.id)
                } else {
                    PanelNote(message.isEmpty ? "This object has no supported inventory. Fields and Raw NBT keep all of its stored data available." : message)
                }
            } else {
                PanelNote("Reading inventory…")
            }
        }.task(id: Request(text: NBTString(text), owner: ObjectIdentifier(roots), entities: entities, selectedObject: selectedObject)) {
            let source = text
            do {
                let root = try await roots.read(source, worker: worker)
                let values = try await worker.runCancellable { check in
                    guard !selectedObject || !entities || root["Entities"]?.items.count == 1 else {
                        throw WorldError.invalid("Select one entity in the scene to edit its inventory")
                    }
                    let values = try InventoryTargets.read(root, entities: entities, includeEquipment: true, includingPassengers: !selectedObject, check: check)
                    return (values, Self.targetNames(values))
                }
                guard !Task.isCancelled, text.utf8.elementsEqual(source.utf8) else { return }
                targets = values.0
                names = values.1
                message = ""
                if !values.0.contains(where: { $0.id == chosen }) { chosen = values.0.first?.id ?? "" }
            } catch is CancellationError {} catch {
                if !Task.isCancelled, text.utf8.elementsEqual(source.utf8) {
                    targets = []
                    names = [:]
                    message = error.localizedDescription
                }
            }
        }
    }
    nonisolated private static func targetNames(_ values: [InventoryTarget]) -> [String: String] {
        let labels = values.map { target in
            (target, (target.owner.hasPrefix("minecraft:") ? ObjectNames.display(target.owner) : target.owner) + (target.equipment ? " · Equipment" : ""))
        }
        let counts = Dictionary(grouping: labels, by: { $0.1 }).mapValues { $0.count }
        return Dictionary(
            uniqueKeysWithValues: labels.map { target, name in
                guard counts[name, default: 0] > 1 else { return (target.id, name) }
                let path = NBTOutline.row(.compound([:]), path: target.equipment ? target.path : target.path + [.key(target.key)]).pathText
                return (target.id, path + " · " + name)
            })
    }
    package init(
        text: Binding<String>, entities: Bool, dataVersion: Int, gameVersion: Int? = nil, materials: MaterialLibrary?, worker: WorkPool,
        copyBaseline: @escaping @MainActor () async throws -> NBT? = { nil }, copyItem: (@MainActor (InventoryItemCopy) -> Bool)? = nil,
        input: InventoryInputSession? = nil, acceptance: String = InventoryGridPanel.documentAcceptance, properties: NBTPropertiesInputSession? = nil,
        tree: NBTTreeInput? = nil, selectedObject: Bool = false
    ) {
        self._text = text
        self.entities = entities
        self.dataVersion = dataVersion
        self.gameVersion = gameVersion ?? dataVersion
        self.materials = materials
        self.worker = worker
        self.copyBaseline = copyBaseline
        self.copyItem = copyItem
        self.input = input
        self.acceptance = acceptance
        self.properties = properties
        self.tree = tree
        self.selectedObject = selectedObject
    }
}
