import Formats
import Foundation
import Voxel
import WorldModel

package struct PlacementContent: Sendable {
    private struct TransformSource: Sendable {
        let clipboard: BlockClipboard
        let transform: BlockTransform
        let blocks: Bool
        let creatures: Bool
    }

    package let clipboard: BlockClipboard
    private var transformSource: TransformSource?
    package var sourceClipboard: BlockClipboard { transformSource?.clipboard ?? clipboard }
    package var isEntityOnly: Bool { sourceClipboard.isEntityOnly }

    package init(_ clipboard: BlockClipboard) { self.clipboard = clipboard }

    package func needsContents(blocks: Bool, creatures: Bool) -> Bool {
        guard let transformSource else { return false }
        return blocks && !transformSource.blocks || creatures && !transformSource.creatures
    }

    func prepared(
        _ next: BlockTransform?, blocks: Bool, creatures: Bool, allowed: [String: [String: Set<String>]], check: @Sendable () throws -> Void
    ) throws -> Self {
        guard next != nil || needsContents(blocks: blocks, creatures: creatures) else { return self }
        let transform: BlockTransform
        if let previous = transformSource?.transform, let next {
            let orientation = next.orientation.composed(with: previous.orientation)
            transform = BlockTransform(orientation: orientation, allowLoss: previous.allowLoss || next.allowLoss)
        } else if let value = next ?? transformSource?.transform {
            transform = value
        } else {
            return self
        }
        let source = sourceClipboard
        if transform.orientation == .identity { return Self(source) }
        let hasBlocks = blocks || source.isEntityOnly
        let hasCreatures = creatures || source.entities?.isEmpty != false
        let value = try source.transformed(transform, allowed: allowed, blocks: hasBlocks, creatures: hasCreatures, check: check)
        var result = Self(value)
        if !hasBlocks || !hasCreatures {
            result.transformSource = TransformSource(clipboard: source, transform: transform, blocks: hasBlocks, creatures: hasCreatures)
        }
        return result
    }
}

package struct PlacementPlan: Sendable {
    package enum Action: Equatable, Sendable {
        case paste, move, rotate, moveAndRotate, mirror, expand

        package init(orientation: GridOrientation, moved: Bool = false) {
            if orientation.reflected { self = .mirror } else if orientation == .identity { self = .move } else { self = moved ? .moveAndRotate : .rotate }
        }

        package var title: String {
            switch self {
            case .paste: "Paste"
            case .move: "Move"
            case .rotate: "Rotate"
            case .moveAndRotate: "Move and rotate"
            case .mirror: "Mirror"
            case .expand: "Expand"
            }
        }
    }

    package struct Tail: Sendable {
        fileprivate let content: PlacementContent
        package var clipboard: BlockClipboard { content.clipboard }
        package let offset: SIMD3<Int>
        package init(clipboard: BlockClipboard, offset: SIMD3<Int>) {
            self.init(content: PlacementContent(clipboard), offset: offset)
        }
        fileprivate init(content: PlacementContent, offset: SIMD3<Int>) {
            self.content = content
            self.offset = offset
        }
    }
    package private(set) var contentID = UUID()
    package private(set) var content: PlacementContent { didSet { contentID = UUID() } }
    package var clipboard: BlockClipboard {
        get { content.clipboard }
        set { content = PlacementContent(newValue) }
    }
    package var isEntityOnly: Bool { content.isEntityOnly }
    package var needsContents: Bool {
        content.needsContents(blocks: blocks, creatures: creatures) || tail?.content.needsContents(blocks: blocks, creatures: creatures) == true
    }
    package var origin: BlockPosition
    package var sourceCapture: CapturedSelection? = nil {
        didSet {
            contentID = UUID()
        }
    }
    package var source: SelectionRequest? { sourceCapture?.request }
    package var sourceEntities: [NBT]? { sourceCapture?.value.entities }
    package var predicate: BlockPredicate = .any
    package var includeAir = true
    package var repeatCount = 1
    package var step: SIMD3<Int> = .zero
    package var blocks = true
    package var creatures = true
    package var action: Action
    package var actionLabel: String?
    package var isExpansion: Bool { action == .expand }
    package var tail: Tail?

    package var selection: BlockSelection {
        let part = fragment(0)
        return part.clipboard.selection(at: part.origin)
    }
    package var position: SIMD3<Double> {
        guard isEntityOnly, let first = clipboard.entities?.first, let offset = try? EntityTree.position(first) else { return origin.vector }
        return origin.vector + offset
    }

    package func transformed(_ transform: BlockTransform? = nil, allowed: [String: [String: Set<String>]] = [:], check: @Sendable () throws -> Void = {}) throws
        -> Self
    {
        try check()
        let transform = transform.flatMap { $0.orientation == .identity ? nil : $0 }
        guard transform != nil || needsContents else { return self }
        var result = self
        result.content = try content.prepared(transform, blocks: blocks, creatures: creatures, allowed: allowed, check: check)
        if let tail {
            var offset = tail.offset
            if let transform {
                let first = transform.point(BlockPosition.zero + offset, size: clipboard.size)
                let last = transform.point(BlockPosition.zero + (offset &+ tail.clipboard.size &- SIMD3(repeating: 1)), size: clipboard.size)
                offset = SIMD3(min(first.x, last.x), min(first.y, last.y), min(first.z, last.z))
            }
            let content = try tail.content.prepared(transform, blocks: blocks, creatures: creatures, allowed: allowed, check: check)
            result.tail = Tail(content: content, offset: offset)
        }
        return result
    }

    package func repeating(_ count: Int, step: SIMD3<Int>) -> Self {
        var result = self
        if count != repeatCount || step != self.step {
            result.tail = nil
            if isExpansion {
                result.action = source == nil ? .paste : .move
                result.actionLabel = nil
            }
        }
        result.repeatCount = count
        result.step = step
        return result
    }

    package func movingEntity(to point: SIMD3<Double>) throws -> Self {
        var placed = self
        let origin = try BlockPosition.containing(point)
        placed.clipboard.entities = try EntityTree.translated(
            clipboard.entities ?? [], by: point - origin.vector - (position - self.origin.vector), dataVersion: clipboard.dataVersion, scope: .entity)
        placed.origin = origin
        return placed
    }

    package var label: String { actionLabel ?? action.title }
    package var extent: BlockSelection {
        let last = fragment(max(0, repeatCount - 1))
        let end = last.clipboard.selection(at: last.origin)
        return BlockSelection(
            BlockPosition(x: min(selection.lower.x, end.lower.x), y: min(selection.lower.y, end.lower.y), z: min(selection.lower.z, end.lower.z)),
            BlockPosition(x: max(selection.upper.x, end.upper.x), y: max(selection.upper.y, end.upper.y), z: max(selection.upper.z, end.upper.z)))
    }

    private func fragment(_ index: Int) -> (clipboard: BlockClipboard, origin: BlockPosition) {
        let tail = index == repeatCount - 1 ? tail : nil
        let offset = step &* SIMD3(repeating: index) &+ (tail?.offset ?? .zero)
        return (tail?.clipboard ?? clipboard, origin + offset)
    }

    package func edits() throws -> [RegionEdit] {
        guard !needsContents else { throw WorldError.invalid("Prepare the enabled placement contents first") }
        guard (1...EditLimits.copies).contains(repeatCount) else {
            throw WorldError.invalid("One placement supports 1–\(EditLimits.copies) copies")
        }
        var result: [RegionEdit] = []
        if let sourceCapture {
            guard let source = sourceCapture.request, let requirement = sourceCapture.sourceRequirement else {
                throw WorldError.invalid("Capture this selection again before moving it")
            }
            if creatures, let selected = source.entity {
                let part = fragment(0)
                let roots = try EntityTree.translated(
                    part.clipboard.entities ?? [], by: part.origin.vector, dataVersion: part.clipboard.dataVersion, scope: .entity)
                guard roots.count == 1,
                    let after = try WorldEntity.read(.list(type: 10, roots), dataVersion: part.clipboard.dataVersion).first
                else { throw WorldError.invalid("Move needs one selected entity") }
                let before = selected.withVersion(.known(sourceCapture.value.dataVersion))
                result += try EntityTransformPlan(before: before, after: after, label: label).edits().map { $0.requiringSource(requirement) }
            } else {
                result.append(
                    try RegionEdit(selection: source.selection, clearingBlocks: blocks, removingEntities: creatures && source.entity == nil)
                        .selecting(source.selection, shape: source.shape, cells: source.cells, thickness: source.thickness)
                        .requiringSource(requirement))
            }
        }
        for i in 0..<repeatCount {
            if i == 0, creatures, source?.entity != nil { continue }
            let part = fragment(i)
            let placed = creatures ? part.clipboard : part.clipboard.withoutEntities
            result.append(
                RegionEdit(
                    selection: placed.selection(at: part.origin), pasting: placed, predicate: predicate, includeAir: includeAir,
                    preserveEntityIDs: source != nil && i == 0, blocks: blocks))
        }
        return result
    }
    package init(
        clipboard: BlockClipboard, origin: BlockPosition, source: CapturedSelection? = nil, predicate: BlockPredicate = .any, includeAir: Bool = true,
        repeatCount: Int = 1, step: SIMD3<Int> = .zero, blocks: Bool = true, creatures: Bool = true, label: String? = nil
    ) {
        self.init(
            content: PlacementContent(clipboard), origin: origin, source: source, predicate: predicate, includeAir: includeAir,
            repeatCount: repeatCount, step: step, blocks: blocks, creatures: creatures, label: label)
    }

    package init(
        content: PlacementContent, origin: BlockPosition, source: CapturedSelection? = nil, predicate: BlockPredicate = .any, includeAir: Bool = true,
        repeatCount: Int = 1, step: SIMD3<Int> = .zero, blocks: Bool = true, creatures: Bool = true, label: String? = nil
    ) {
        self.content = content
        self.origin = origin
        sourceCapture = source
        self.predicate = predicate
        self.includeAir = includeAir
        self.repeatCount = repeatCount
        self.step = step
        self.blocks = blocks
        self.creatures = creatures
        action = source == nil ? .paste : .move
        actionLabel = label
    }
}
