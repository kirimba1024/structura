import Assets
import Concurrency
import Diagnostics
import Document
import Formats
import Foundation
import Meshing
import Observation
import Voxel
import WorldModel

@Observable @MainActor package final class SceneInspection {
    nonisolated package static let updateInterval = Duration.milliseconds(33)

    package init(waitForUpdate: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: SceneInspection.updateInterval) }) {
        self.waitForUpdate = waitForUpdate
    }

    package private(set) var label = ""
    package private(set) var name = ""
    package private(set) var entity: WorldEntity?
    package private(set) var entityStatus: EntityStatus?
    package private(set) var state: BlockState?
    package private(set) var facts: [ResourceKnowledge.Fact] = []
    package var highlightedEffect: EntityStatus.Effect?
    package var presentingDetails = false
    package private(set) var shape: EntityShape?
    package private(set) var block: BlockPosition?
    package private(set) var outline: OutlineBox?
    package let preview = CursorPreview()
    @ObservationIgnored package weak var issues: (any IssueSink)? { didSet { preview.issues = issues } }
    package var targetChanged: @MainActor (BlockRay.Target?) -> Void = { _ in }
    private var materials: MaterialLibrary?
    private var document: WorldDocument?
    private var pendingRay: BlockRay?
    private var displayedBlock: (revision: UInt64, content: BlockClipboard)?
    private var entities = true
    private var placing: Bool?
    private var planeY: Int?
    private let work = LatestTask()
    private let waitForUpdate: @Sendable () async throws -> Void

    package func connect(_ document: WorldDocument?, materials: MaterialLibrary? = nil) {
        clear()
        preview.reset()
        self.document = document
        self.materials = materials
    }

    package func update(_ ray: BlockRay?, entities: Bool = true, placing: Bool? = nil, planeY: Int? = nil) {
        if self.entities != entities || self.placing != placing || self.planeY != planeY {
            clear()
            self.entities = entities
            self.placing = placing
            self.planeY = planeY
        }
        guard let ray, let document else {
            clear()
            return
        }
        pendingRay = ray
        guard !work.running else { return }
        work.start { [self] ticket in
            while let ray = pendingRay, work.accepts(ticket) {
                pendingRay = nil
                do {
                    let result = try await InspectionTarget.read(ray, document: document, entities: entities, placing: placing, planeY: planeY)
                    let currentRevision = await document.revision
                    guard work.accepts(ticket) else { return }
                    guard pendingRay == nil else { continue }
                    guard currentRevision == result.revision else {
                        pendingRay = ray
                        continue
                    }
                    show(result, document: document)
                } catch is CancellationError {
                    guard work.accepts(ticket) else { return }
                    guard pendingRay == nil else { continue }
                    clearTarget()
                } catch WorldError.notGenerated {
                    guard work.accepts(ticket) else { return }
                    guard pendingRay == nil else { continue }
                    showUnavailable("Minecraft has not finished generating this area")
                } catch is BlockRay.UnavailableColumn {
                    guard work.accepts(ticket) else { return }
                    guard pendingRay == nil else { continue }
                    showUnavailable("Terrain is unavailable here")
                } catch {
                    guard work.accepts(ticket) else { return }
                    guard pendingRay == nil else { continue }
                    showUnavailable("Unable to inspect target: " + error.localizedDescription, report: true)
                }
                try? await waitForUpdate()
            }
        }
    }

    private func showUnavailable(_ message: String, report: Bool = false) {
        guard label != message else { return }
        clearTarget()
        label = message
        if report { issues?.report(message, code: "inspection.read", operation: nil) }
    }

    private func show(_ result: InspectionTarget, document: WorldDocument) {
        let revision = result.revision
        switch result.target {
        case .entity(let entity):
            displayedBlock = nil
            if shape !== result.shape { shape = result.shape }
            if self.entity != entity {
                highlightedEffect = nil
                self.entity = entity
                name = ObjectNames.label(entity)
                entityStatus = EntityStatus(entity: entity, name: name, guide: materials?.guide)
                state = nil
                facts = ResourceKnowledge.entity(entity).facts
                block = nil
                outline = EntityBounds.box(entity).map { OutlineBox(lower: $0.lower, upper: $0.upper) }
                let point = entity.position
                label = String(format: "Pointing at %@ · %.1f, %.1f, %.1f", name, point.x, point.y, point.z)
            }
            if let materials, let p = try? EntityTree.block(entity.data) {
                preview.update(SelectionRequest(selection: BlockSelection(p, p), entity: entity), revision: revision, document: document, materials: materials)
            }
            targetChanged(.entity(entity))
        case .block(let hit):
            guard let prepared = result.blockPreview, let state = prepared.state(.zero) else {
                clearTarget()
                return
            }
            let p = hit.position
            if let displayedBlock, displayedBlock.revision == revision, block == p, displayedBlock.content.dataVersion == prepared.dataVersion,
                self.state == state, displayedBlock.content.objects == prepared.objects
            {
                targetChanged(.block(hit))
                return
            }
            displayedBlock = (revision, prepared)
            entity = nil
            shape = nil
            entityStatus = nil
            highlightedEffect = nil
            self.state = state
            var details = state.properties.keys.sorted().map {
                ResourceKnowledge.Fact(title: $0.replacingOccurrences(of: "_", with: " "), text: state.properties[$0] ?? "")
            }
            if let object = prepared.objects.first?.data {
                let items = object["Items"]?.items ?? object["items"]?.items
                if let items { details.insert(.init(title: "Contents", text: "\(items.count) saved stacks"), at: 0) }
                if let name = object["LootTable"]?.text { details.insert(.init(title: "Loot table", text: name), at: 0) }
            }
            facts = details
            block = p
            outline = OutlineBox(BlockSelection(p, p))
            name = ObjectNames.display(state.name)
            if let materials {
                preview.update(
                    SelectionRequest(selection: BlockSelection(p, p)), revision: revision, document: document, materials: materials, prepared: prepared)
            }
            label = "Pointing at \(name) · \(p.x), \(p.y), \(p.z)"
            targetChanged(.block(hit))
        case nil: clearTarget()
        }
    }

    package func clear() {
        if work.running { work.cancel() }
        pendingRay = nil
        clearTarget()
    }

    package func waitUntilIdle() async {
        await work.wait()
        await preview.waitUntilIdle()
    }

    private func clearTarget() {
        let hadTarget = block != nil || entity != nil
        guard hadTarget || !label.isEmpty || highlightedEffect != nil || presentingDetails else { return }
        displayedBlock = nil
        preview.clear()
        presentingDetails = false
        block = nil
        outline = nil
        entity = nil
        entityStatus = nil
        state = nil
        facts = []
        highlightedEffect = nil
        shape = nil
        name = ""
        if hadTarget { targetChanged(nil) }
        if !label.isEmpty { label = "" }
    }
}
