import Foundation

enum RecoveryChoice: String, CaseIterable, Sendable {
    case requireAgreement = "Check conflicts"
    case keepWorld = "Keep world values"
    case useDraft = "Use draft values"
}

struct RecoveryConflicts: Sendable {
    var blocks = 0
    var creatures = 0
    var total: Int { blocks+creatures }
}

struct RecoveryGrowth: Sendable {
    let selection: BlockSelection
    let created: [ColumnAddress: Int]
    let extent: StructureExtentChange?
}

struct RecoveryPlan: Sendable {
    let edits: [RegionEdit]
    let growth: RecoveryGrowth?
    let conflicts: RecoveryConflicts
    let choice: RecoveryChoice
    var sources: [ColumnAddress: Data] = [:]

    var selection: BlockSelection {
        let boxes = edits.map(\.selection)+(growth.map { [$0.selection] } ?? [])
        return BlockSelection(boxes.dropFirst().reduce(boxes[0].lower) { p,box in
            BlockPosition(x: min(p.x,box.lower.x),y: min(p.y,box.lower.y),z: min(p.z,box.lower.z))
        },boxes.dropFirst().reduce(boxes[0].upper) { p,box in
            BlockPosition(x: max(p.x,box.upper.x),y: max(p.y,box.upper.y),z: max(p.z,box.upper.z))
        })
    }
}
