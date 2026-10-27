import WorldModel

package struct JigsawConnection: Equatable, Sendable, Identifiable {
    package let part: String
    package let point: BlockPosition
    package let quarterTurns: [Int]
    package var id: String { part + ":\(point.x),\(point.y),\(point.z)" }
}

extension JigsawConnector {
    package var front: SIMD3<Double> { Self.direction(String(orientation.split(separator: "_").first ?? "")) }
    package var top: SIMD3<Double> { Self.direction(String(orientation.split(separator: "_").last ?? "")) }

    package func rotatedY(_ quarterTurns: Int) -> Self {
        func rotate(_ value: Substring) -> String {
            BlockDirection(rawValue: String(value))?.rotatedY(quarterTurns).rawValue ?? String(value)
        }
        var result = self
        result.orientation = orientation.split(separator: "_").map(rotate).joined(separator: "_")
        return result
    }

    private static func direction(_ value: String) -> SIMD3<Double> {
        BlockDirection(rawValue: value).map { SIMD3<Double>($0.vector) } ?? .zero
    }
}

extension JigsawProject {
    package func connections(for connector: JigsawConnector, check: () throws -> Void = {}) throws -> [JigsawConnection] {
        try connector.validate()
        let lookup = Dictionary(pools.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var pending = [try JigsawID.canonical(connector.pool)]
        var visited = Set<String>()
        var templates = Set<String>()
        while let id = pending.popLast(), visited.count < 256 {
            try check()
            guard visited.insert(id).inserted, let pool = lookup[id] else { continue }
            templates.formUnion(pool.elements.compactMap(\.template))
            if pool.fallback != "minecraft:empty" { pending.append(pool.fallback) }
        }
        var result: [JigsawConnection] = []
        for part in parts where templates.contains(part.id) {
            for child in part.connectors {
                try check()
                let rotations = (0..<4).filter { connector.matches(child.rotatedY($0)) }
                if !rotations.isEmpty { result.append(JigsawConnection(part: part.id, point: child.point, quarterTurns: rotations)) }
            }
        }
        return result
    }
}
