import Concurrency
import Document
import Foundation
import Meshing
import WorldModel

package struct HistoryInspectionPresentation {
    package let entry: HistoryEntry
    package let revision: UInt64
    package let bounds: BlockSelection
    package let render: PreparedPreview?
}

extension EditingSession {
    @discardableResult package func closeHistoryInspection() -> Bool {
        let active = inspectedHistoryEntry != nil
        historyInspectionWork.cancel()
        inspectedHistoryEntry = nil
        historyInspection = nil
        historyInspectionDetail = ""
        return active
    }

    package func inspectHistory(_ entry: HistoryEntry, frame: @escaping @MainActor (BlockSelection) -> Void = { _ in }) {
        guard canNavigateHistory, !retired, entry.canInspect else { return }
        guard let identifier = entry.commandID, editHistory.presentation.entries.contains(where: { $0.commandID == identifier }) else {
            statusModel.message = "This history action is unavailable; choose it again"
            return
        }
        closeHistoryInspection()
        inspectedHistoryEntry = entry
        historyInspectionDetail = "Preparing read-only operation preview…"
        let revision = documentRevision
        let materials = exportMaterials
        let world = editHistory.worldCommand(entry)
        historyInspectionWork.start { [weak self] ticket in
            guard let self else { return }
            do {
                let bounds: BlockSelection
                var geometry: PreviewGeometry?
                var detail: String
                if let world {
                    let value = try await document.inspectHistory(world)
                    guard acceptsHistoryInspection(ticket, identifier: identifier, revision: revision), value.revision == revision else { return }
                    bounds = value.bounds
                    detail = value.detail
                    if let before = value.before, let after = value.after, let materials {
                        do {
                            geometry = try await previewPool.runCancellable { check in
                                try PreviewGeometry.build(
                                    before: before, after: after, origin: bounds.lower, materials: materials, repairNeighbors: false, check: check)
                            }
                        } catch is CancellationError { throw CancellationError() } catch { detail = "Bounds only · " + error.localizedDescription }
                    } else if value.before != nil {
                        detail = "Bounds only · model resources are unavailable"
                    }
                } else if let (before, after) = try editHistory.inspectPlayer(entry) {
                    let dimension = PlayerData.dimension(in: after.data)
                    guard PlayerData.dimension(in: before.data) == dimension else {
                        throw WorldError.invalid("This action changes dimensions. Inspect the player data for its positions")
                    }
                    guard try await document.referenceScope().dimension == dimension else {
                        throw WorldError.invalid("This player action belongs to another dimension. Open that dimension before inspecting its position.")
                    }
                    let a = try BlockPosition.containing(before.position)
                    let b = try BlockPosition.containing(after.position)
                    bounds = BlockSelection(a + SIMD3(-1, 0, -1), a + SIMD3(1, 2, 1)).union(BlockSelection(b + SIMD3(-1, 0, -1), b + SIMD3(1, 2, 1)))
                    detail = "Read-only player operation · \(a.x), \(a.y), \(a.z) → \(b.x), \(b.y), \(b.z) · Esc closes"
                    if let materials {
                        geometry = try await previewPool.runCancellable { check in
                            try EntityPreview.build(before: before, after: after, materials: materials, check: check).geometry
                        }
                    }
                } else {
                    throw WorldError.invalid("This action has no spatial preview")
                }
                guard acceptsHistoryInspection(ticket, identifier: identifier, revision: revision) else { return }
                let render = try await showPreview(geometry)
                let currentRevision = await document.revision
                guard currentRevision == revision, acceptsHistoryInspection(ticket, identifier: identifier, revision: revision) else { return }
                historyInspection = HistoryInspectionPresentation(entry: entry, revision: revision, bounds: bounds, render: render)
                historyInspectionDetail = detail
                frame(bounds)
            } catch is CancellationError {
            } catch {
                guard acceptsHistoryInspection(ticket, identifier: identifier, revision: revision) else { return }
                historyInspectionDetail = error.localizedDescription
                statusModel.message = error.localizedDescription
            }
        }
    }

    private func acceptsHistoryInspection(_ ticket: LatestTask.Ticket, identifier: UUID, revision: UInt64) -> Bool {
        !retired && historyInspectionWork.accepts(ticket) && inspectedHistoryEntry?.commandID == identifier && documentRevision == revision
    }
}
