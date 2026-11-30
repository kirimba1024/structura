import Formats
import Foundation
import Voxel
import WorldModel

package final class SelectionEntity: Equatable, Sendable {
    package let value: WorldEntity

    package init(_ value: WorldEntity) { self.value = value }
    package static func == (lhs: SelectionEntity, rhs: SelectionEntity) -> Bool { lhs.value == rhs.value }
}

package struct SelectionRequest: Equatable, Sendable {
    package let selection: BlockSelection
    package var shape: SelectionShape = .box
    package var cells: Set<BlockPosition>? = nil
    package var thickness = 1
    private var target: SelectionEntity?
    package var group: EntitySelection?
    package var isEntityTarget: Bool { entity != nil || group != nil }
    package var entity: WorldEntity? {
        get { target?.value }
        set { target = newValue.map(SelectionEntity.init) }
    }
    package var dependencyBounds: BlockSelection { group?.storageBounds ?? entity?.storageBounds(for: selection) ?? selection }

    package init(
        selection: BlockSelection, shape: SelectionShape = .box, cells: Set<BlockPosition>? = nil, thickness: Int = 1, entity: WorldEntity? = nil,
        group: EntitySelection? = nil
    ) {
        self.selection = selection
        self.shape = shape
        self.cells = cells
        self.thickness = thickness
        target = entity.map(SelectionEntity.init)
        self.group = group
    }
}

package final class CapturedSelection: Sendable {
    package let revision: UInt64
    package let value: BlockClipboard
    package let dependencies: DocumentDependencies
    package let request: SelectionRequest?
    package let sourceRequirement: DocumentSourceRequirement?

    package init(
        revision: UInt64, value: BlockClipboard, dependencies: DocumentDependencies, request: SelectionRequest? = nil,
        sourceRequirement: DocumentSourceRequirement? = nil
    ) {
        self.revision = revision
        self.value = value
        self.dependencies = dependencies
        self.request = request
        self.sourceRequirement = sourceRequirement
    }
}

package final class CapturedEntities: Sendable {
    package let revision: UInt64
    package let dataVersion: Int
    package let entities: [NBT]
    package let anchorScope: ObjectAnchors.Scope
    package let dependencies: DocumentDependencies
    package let sourceRequirement: DocumentSourceRequirement

    init(
        revision: UInt64, dataVersion: Int, entities: [NBT], anchorScope: ObjectAnchors.Scope, dependencies: DocumentDependencies,
        sourceRequirement: DocumentSourceRequirement
    ) {
        self.revision = revision
        self.dataVersion = dataVersion
        self.entities = entities
        self.anchorScope = anchorScope
        self.dependencies = dependencies
        self.sourceRequirement = sourceRequirement
    }
}

extension WorldDocument {
    package func readSelection(
        _ request: SelectionRequest, includingEntities: Bool = true, retainingSource: Bool = true
    ) async throws -> CapturedSelection {
        try await captureSelection(request, operation: nil, includingEntities: includingEntities, retainingSource: retainingSource)
    }

    package func copy(_ request: SelectionRequest, id: UUID, retainingSource: Bool = true) async throws -> CapturedSelection {
        try begin(id)
        defer { finishOperation(id) }
        return try await captureSelection(request, operation: id, includingEntities: true, retainingSource: retainingSource)
    }

    private func captureSelection(
        _ request: SelectionRequest, operation id: UUID?, includingEntities: Bool, retainingSource: Bool = true
    ) async throws -> CapturedSelection {
        try request.selection.validateEdit()
        let revision = view.revision
        let dependencies = view.dependencies(in: request.dependencyBounds)
        let value: BlockClipboard
        let sourceRequirement: DocumentSourceRequirement
        var sourceRequest = request
        if request.isEntityTarget {
            let captured = try await readEntities(request)
            sourceRequirement = captured.sourceRequirement
            value = BlockClipboard(
                dataVersion: captured.dataVersion, size: request.selection.dimensions, palette: [BlockState.air],
                indices: [UInt32](repeating: BlockClipboard.omitted, count: request.selection.volume), objects: [],
                entities: captured.entities,
                entityScope: .entity)
        } else {
            let captured = try await capture(
                request.selection, operation: id, shape: request.shape, cells: request.cells, thickness: request.thickness,
                includingEntities: includingEntities)
            let raw = includingEntities ? captured.value : captured.value.withoutEntities
            let result = try await compute.runCancellable { check in
                let value = try raw.filtered(in: request.selection, shape: request.shape, cells: request.cells, thickness: request.thickness, check: check)
                try check()
                return (value, retainingSource ? try value.sparsePositions(at: request.selection.lower, check: check) : nil)
            }
            value = result.0
            sourceRequest.cells = result.1
            sourceRequirement = DocumentSourceRequirement(
                document: preparationIdentity, selection: request.dependencyBounds, dependencies: dependencies, sources: captured.sources)
        }
        try Task.checkCancellation()
        if let id { try check(id) }
        guard matches(dependencies, in: request.dependencyBounds) else { throw CancellationError() }
        return CapturedSelection(
            revision: revision, value: value, dependencies: dependencies, request: retainingSource ? sourceRequest : nil,
            sourceRequirement: retainingSource ? sourceRequirement : nil)
    }
}
