import Foundation

extension SpatialReport {
    package var text: String {
        let a = aesthetics
        let lines =
            [
                "Structura geometry report",
                "Size: \(size.map(String.init).joined(separator: " × "))",
                "Known cells: \(knownCells); omitted: \(omittedCells); occupied: \(occupiedCells)",
                "Exposed faces: \(exposedFaces)",
                "Components: \(connectedComponents); largest: \(largestComponent)",
                "Enclosed air volumes: \(enclosedAirVolumes.map(String.init).joined(separator: ", "))",
                "Entities: \(entityRoots); block entities: \(blockEntities)",
                "Connectivity: \(connectivity)",
                "Support: \(VoxelSupport.definition)",
                "Bounding box fill: \(a.boundingBoxFill)",
                "Roof levels: \(a.roofLevels); longest run: \(a.longestRun); run P95: \(a.runP95)",
                "Flat wall share: \(a.flatWallShare); floating share: \(a.floatingShare)",
                "Flags: \(a.flags.joined(separator: ", "))",
                "Materials:",
            ] + materials.keys.sorted().map { "  \($0): \(materials[$0]!)" }
        return lines.joined(separator: "\n") + "\n"
    }
}
