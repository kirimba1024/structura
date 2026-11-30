import Document
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class StructureBoundsEditor {
    package var snapshot: StructureBoundsSnapshot?
    var attemptedRevision: UInt64?
    package var failure: String?
    package private(set) var draft: BlockSelection?
    package private(set) var trimming = false
    package var bounds: BlockSelection? { draft ?? snapshot?.bounds }
    package var removesContents: Bool { draft.map { snapshot?.removesContents($0) == true } ?? false }
    package var outside: [BlockSelection] {
        guard removesContents, let draft, let snapshot else { return [] }
        return snapshot.outside(draft)
    }

    package func propose(_ bounds: BlockSelection) throws {
        guard let snapshot else { return }
        let extent = trimming ? bounds : snapshot.keepingContents(bounds)
        try extent.validateDocument()
        draft = extent == snapshot.bounds ? nil : extent
    }

    package func setTrimming(_ enabled: Bool) {
        trimming = enabled
        if let draft { try? propose(draft) }
    }

    package func cancel() { draft = nil }
}

extension EditingSession {
    package var structureBoundsUnavailable: String? {
        if let structure, structure.region == nil, case .compound(let regions)? = structure.root["Regions"], regions.count > 1 {
            return "Choose a named Litematic region before resizing its bounds"
        }
        return nil
    }
    package var currentStructureBounds: StructureBoundsSnapshot? {
        guard let snapshot = structureBoundsEditor.snapshot, snapshot.revision == documentRevision, snapshot.bounds == documentBounds else { return nil }
        return snapshot
    }

    package var expandBoundsToSelectionUnavailable: String? {
        if busy || fileBusy { return "Wait for the current operation to finish" }
        if preview != nil { return "Apply or cancel the current preview first" }
        guard let snapshot = currentStructureBounds else { return "Wait for structure bounds to finish loading" }
        guard let selection, selectedEntity == nil, selectedGroup == nil, virtualStructure == nil else { return "Select a region first" }
        return snapshot.bounds.union(selection) == snapshot.bounds ? "The selection is already inside this structure" : nil
    }

    package func expandStructureBoundsToSelection() {
        guard expandBoundsToSelectionUnavailable == nil, let snapshot = currentStructureBounds, let selection else { return }
        structureBoundsEditor.setTrimming(false)
        proposeStructureBounds(snapshot.bounds.union(selection), accepting: true)
    }

    package func prepareStructureBounds(retry: Bool = false) {
        guard !retired, !busy, !fileBusy, structure != nil, documentBounds != nil, structureBoundsUnavailable == nil, currentStructureBounds == nil,
            retry || structureBoundsEditor.attemptedRevision != documentRevision
        else { return }
        structureBoundsEditor.attemptedRevision = documentRevision
        structureBoundsEditor.failure = nil
        operations.start(kind: .preparation, command: "Structure bounds", screen: "Structure", revision: documentRevision) { document, _ in
            try await document.structureBoundsSnapshot()
        } completed: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let snapshot):
                guard snapshot.revision == documentRevision else { return }
                structureBoundsEditor.cancel()
                structureBoundsEditor.snapshot = snapshot
            case .failure(let error):
                if !(error is CancellationError) {
                    structureBoundsEditor.failure = error.localizedDescription
                    fail(error)
                }
            }
        }
    }

    package func proposeStructureBounds(_ extent: BlockSelection, accepting: Bool = false) {
        guard currentStructureBounds != nil, !busy, !fileBusy, preview == nil else { return }
        do {
            try structureBoundsEditor.propose(extent)
            if accepting, !structureBoundsEditor.removesContents { applyStructureBounds() }
        } catch { fail(error) }
    }

    package func applyStructureBounds() {
        guard let snapshot = currentStructureBounds, let extent = structureBoundsEditor.draft, !busy, !fileBusy, preview == nil else { return }
        let trimming = structureBoundsEditor.trimming
        let removesContents = structureBoundsEditor.removesContents
        perform(label: removesContents ? "Trim structure" : "Resize structure", selecting: removesContents ? .clear : .unchanged) {
            document, id in
            try await document.resizeStructure(to: extent, revision: snapshot.revision, trimming: trimming, id: id)
        }
    }
}
