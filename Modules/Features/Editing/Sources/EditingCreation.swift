import Analysis
import DataEditing
import Diagnostics
import Document
import Formats
import Foundation
import Meshing
import Minecraft
import Voxel
import WorldModel

extension EditingSession {
    package func previewIndividualState(_ state: BlockState, expected: BlockState, at point: BlockPosition, immediately: Bool? = nil) {
        guard !busy, !fileBusy, preview == nil, !objectModel.dataInput.isDirty, selectedEntity == nil, selection?.volume == 1, cornerA == point else { return }
        let immediately = immediately ?? brushModel.applyImmediately
        let files = files
        prepareAction("Preview block state") { document, _ in
            let raw = try await document.readSelection(BlockSelection(point, point)).withoutEntities
            guard raw.state(.zero) == expected else { throw WorldError.invalid("The block changed; inspect it again before changing its state") }
            guard state.name == expected.name || raw.objects.isEmpty else {
                throw WorldError.invalid("Use Edit a copy to change the type of a block with stored data")
            }
            let template = IndividualTemplate(
                kind: .block, state: state, text: try await files.run { try raw.objects.first.map { try SNBT.encode($0.data) } ?? "" },
                dataVersion: raw.dataVersion, baseline: raw.objects.first?.data)
            let value = try await files.run { try template.clipboard() }
            return EditProposal.edit(RegionEdit(selection: BlockSelection(point, point), pasting: value), label: "Change block state")
        } receive: { proposal in
            guard self.cornerA == point, self.selectedEntity == nil else { return }
            _ = self.submit(proposal, immediately: immediately)
        }
    }

    package func placeIndividual(_ value: BlockClipboard, stamping: Bool = false) throws {
        try placeCopy(value, blocks: !value.isEntityOnly, creatures: value.isEntityOnly, stamping: stamping)
    }

    package func placeCopy(_ value: BlockClipboard, blocks: Bool, creatures: Bool, anchor: BlockPosition = .zero, stamping: Bool = false) throws {
        guard !retired, !busy, !fileBusy, preview == nil, !brushModel.strokeActive else {
            throw WorldError.invalid("Apply or cancel the current action before placing an individual")
        }
        if stamping {
            let stamp = try StampPlacement.prepareCopy(value, blocks: blocks, creatures: creatures, anchor: anchor)
            blockTransform.cancel()
            installStamp(stamp, blocks: blocks, creatures: creatures)
            return
        }
        let origin = (cornerA ?? documentBounds?.lower ?? .zero) - anchor
        let proposal = EditProposal.placement(PlacementPlan(clipboard: value, origin: origin, blocks: blocks, creatures: creatures, label: "Place"))
        _ = try proposal.validatedEdits()
        placement.stopStamping()
        blockTransform.cancel()
        _ = placement.setContents(blocks: blocks, creatures: creatures)
        placement.anchor = anchor
        replacePreview(proposal, accepting: previewDataInput)
        placement.followsCursor = true
        statusModel.message =
            brushModel.applyImmediately
            ? "Move the copy, then click to place · Undo reverses the placement" : "Move the copy, click to choose its position, then Apply"
    }

    package func createEntity(_ creation: EntityCreation, at position: SIMD3<Double>) {
        guard !busy, !fileBusy, preview == nil else { return }
        do {
            guard position.x.isFinite, position.y.isFinite, position.z.isFinite,
                abs(position.x) <= Double(WorldLimits.horizontal.upperBound), abs(position.z) <= Double(WorldLimits.horizontal.upperBound),
                position.y >= Double(height.minimum), position.y < Double(height.maximum)
            else {
                throw WorldError.invalid("Choose a position inside the document height and world border")
            }
            let point = BlockPosition(x: Int(floor(position.x)), y: Int(floor(position.y)), z: Int(floor(position.z)))
            if let documentBounds, !documentBounds.contains(point) { throw WorldError.invalid("Grow the structure before adding an entity outside its bounds") }
            let region = BlockSelection(point, point)
            let immediate = brushModel.applyImmediately
            prepareClipboard("Adding \(creation.kind.rawValue.lowercased())", region: region) { source, _ in
                let entity = try creation.build(at: position - point.vector, dataVersion: source.dataVersion)
                return BlockClipboard(
                    dataVersion: source.dataVersion, size: SIMD3(1, 1, 1), palette: [BlockState.air], indices: [BlockClipboard.omitted], objects: [],
                    entities: [entity], entityScope: .entity)
            } receive: { value in
                self.placement.freezeStamping()
                self.submit(
                    .edit(
                        RegionEdit(selection: region, pasting: value, preserveEntityIDs: true, blocks: false),
                        label: "Add \(creation.kind.rawValue.lowercased())"), immediately: immediate)
            }
        } catch { fail(error) }
    }
}
