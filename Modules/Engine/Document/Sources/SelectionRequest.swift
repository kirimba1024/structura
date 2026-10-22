import Voxel
import Formats
import WorldModel
import Foundation

package final class SelectionEntity: Equatable, Sendable {
    package let value: WorldEntity

    package init(_ value: WorldEntity) { self.value = value }
    package static func == (lhs: SelectionEntity,rhs: SelectionEntity) -> Bool { lhs.value == rhs.value }
}

package struct SelectionRequest: Equatable, Sendable {
    package let selection: BlockSelection
    package var shape: SelectionShape = .box
    package var cells: Set<BlockPosition>? = nil
    package var thickness = 1
    private var target: SelectionEntity?
    package var entity: WorldEntity? {
        get { target?.value }
        set { target = newValue.map(SelectionEntity.init) }
    }

    package init(selection: BlockSelection,shape: SelectionShape = .box,cells: Set<BlockPosition>? = nil,thickness: Int = 1,entity: WorldEntity? = nil) {
        self.selection = selection; self.shape = shape; self.cells = cells; self.thickness = thickness
        target = entity.map(SelectionEntity.init)
    }
}

package final class CapturedSelection: Sendable {
    package let revision: UInt64
    package let value: BlockClipboard
    package let dependencies: DocumentDependencies

    package init(revision: UInt64,value: BlockClipboard,dependencies: DocumentDependencies) {
        self.revision = revision; self.value = value; self.dependencies = dependencies
    }
}

extension WorldDocument {
    package func readSelection(_ request: SelectionRequest) async throws -> CapturedSelection {
        let revision = view.revision
        let dependencies = view.dependencies(in: request.selection)
        let value: BlockClipboard
        if let entity = request.entity {
            let point = try EntityTree.block(entity.data)
            guard let column = try await column(point.column),let current = column.entities.first(where: {
                if let identity = EntityIdentity(entity.data) { return EntityIdentity($0.data) == identity }
                return $0 == entity
            }) else { throw WorldError.invalid("The selected entity is no longer here; select it again") }
            value = try BlockClipboard(dataVersion: column.dataVersion,size: request.selection.dimensions,palette: [BlockState.air],
                indices: [UInt32](repeating: BlockClipboard.omitted,count: request.selection.volume),objects: [],
                entities: EntityTree.translated([current.data],by: -request.selection.lower.vector,dataVersion: column.dataVersion,scope: .entity),entityScope: .entity)
        } else {
            let raw = try await readSelection(request.selection)
            value = try await compute.runCancellable { check in
                try raw.filtered(in: request.selection,shape: request.shape,cells: request.cells,thickness: request.thickness,check: check)
            }
        }
        try Task.checkCancellation()
        guard matches(dependencies,in: request.selection) else { throw CancellationError() }
        return CapturedSelection(revision: revision,value: value,dependencies: dependencies)
    }
}
