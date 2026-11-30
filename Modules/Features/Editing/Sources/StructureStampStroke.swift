import Document
import Foundation
import Meshing
import Voxel
import WorldModel

package struct StructureStampStroke: Sendable {
    package let stamp: StampPlacement
    package let spacing: Int
    package let blocks: Bool
    package let creatures: Bool
    package private(set) var edits: [RegionEdit] = []
    private var lastSample: SIMD3<Double>?
    private var lastPlacement: SIMD3<Double>?
    private var visited: Set<BlockPosition> = []

    func entityPreview(check: () throws -> Void) throws -> EntityStrokePreview? {
        guard let first = edits.first else { return nil }
        var preview = EntityStrokePreview(origin: first.selection.lower)
        for edit in edits {
            try check()
            guard let clipboard = edit.clipboard, let entities = clipboard.entities else { continue }
            for entity in try WorldEntity.read(.list(type: 10, entities), dataVersion: clipboard.dataVersion) {
                try check()
                preview.append(entity, translatedBy: edit.selection.lower.vector)
            }
        }
        return preview.totalCount == 0 ? nil : preview
    }

    package mutating func append(_ point: SIMD3<Double>, check: () throws -> Void = {}) throws {
        let previous = lastSample ?? point
        let delta = point - previous
        let distance = max(abs(delta.x), max(abs(delta.y), abs(delta.z)))
        guard distance.isFinite, distance <= Double(EditLimits.gestureCopies * max(1, spacing)) else {
            throw WorldError.invalid("Keep one structure stroke within \(EditLimits.gestureCopies) copies")
        }
        let steps = max(1, Int(ceil(distance)))
        for index in (lastSample == nil ? 0 : 1)...steps {
            if index & 31 == 0 { try check() }
            let value = previous + delta * (Double(index) / Double(steps))
            let cell = try BlockPosition.containing(value)
            let target = stamp.isEntityOnly ? value : cell.vector
            if visited.contains(cell) { continue }
            if let lastPlacement {
                let offset = target - lastPlacement
                if max(abs(offset.x), max(abs(offset.y), abs(offset.z))) < Double(max(1, spacing)) { continue }
            }
            guard edits.count < EditLimits.gestureCopies else {
                throw WorldError.invalid("One structure stroke supports up to \(EditLimits.gestureCopies) copies")
            }
            let edit = try stamp.edit(at: target, blocks: blocks, creatures: creatures)
            _ = try EditLimits.validate(edits + [edit])
            edits.append(edit)
            visited.insert(cell)
            lastPlacement = target
        }
        lastSample = point
    }
}
