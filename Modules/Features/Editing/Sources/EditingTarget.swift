import Analysis
import DataEditing
import Document
import Foundation
import Meshing
import Voxel
import WorldModel

package enum EditingTarget: Sendable {
    case virtual(VirtualStructure)
    case selection(SelectionRequest)

    package var origin: BlockPosition? {
        switch self {
        case .virtual(let structure): return structure.origin
        case .selection(let request): return request.selection.lower
        }
    }

    package var name: String {
        switch self {
        case .virtual(let structure): return structure.name
        case .selection: return "Building"
        }
    }
}

extension EditingSession {
    package func prepareTarget<Value: Sendable>(
        _ label: String,
        work: @escaping @Sendable (BlockClipboard, BlockPosition, @Sendable () throws -> Void) throws -> Value,
        receive: @escaping @MainActor (Value, EditingTarget) throws -> Void
    ) {
        prepareTarget(label, preflight: { () }, work: { source, origin, _, _, check in try work(source, origin, check) }, receive: receive)
    }

    package func prepareTarget<Input: Sendable, Value: Sendable>(
        _ label: String, preflight: @escaping @Sendable () async throws -> Input,
        work: @escaping @Sendable (BlockClipboard, BlockPosition, Input, UInt64?, @Sendable () throws -> Void) throws -> Value,
        receive: @escaping @MainActor (Value, EditingTarget) throws -> Void
    ) {
        guard !busy, preview == nil else { return }
        let target: EditingTarget
        if let virtualStructure { target = .virtual(virtualStructure) } else if let selectionRequest { target = .selection(selectionRequest) } else { return }
        let files = files
        prepareAction(label) { document, _ in
            let input = try await preflight()
            let source: BlockClipboard
            let captured: CapturedSelection?
            switch target {
            case .virtual(let structure):
                source = structure.value
                captured = nil
            case .selection(let request):
                let selection = try await document.readSelection(request)
                source = selection.value
                captured = selection
            }
            let result = try await files.runCancellable { check in
                try work(source, target.origin ?? BlockPosition.zero, input, captured?.revision, check)
            }
            if let captured, case .selection(let request) = target {
                guard await document.matches(captured.dependencies, in: request.dependencyBounds) else { throw CancellationError() }
            }
            return result
        } receive: { [self] result in
            switch target {
            case .virtual(let structure):
                guard virtualStructure?.id == structure.id else { throw CancellationError() }
            case .selection(let request):
                guard virtualStructure == nil, selectionRequest == request else { throw CancellationError() }
            }
            try receive(result, target)
        }
    }

    package func acceptTarget(_ value: BlockClipboard, target: EditingTarget, label: String) {
        switch target {
        case .virtual:
            showVirtual(value, name: target.name, origin: target.origin)
        case .selection(let request):
            acceptProposal(
                .edit(
                    RegionEdit(
                        selection: request.selection, pasting: value.withoutEntities, shape: request.shape, cells: request.cells, thickness: request.thickness),
                    label: label))
        }
    }
}
