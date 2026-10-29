import Foundation
import WorldModel

package struct JigsawGraph: Sendable {
    package struct Node: Identifiable, Sendable {
        package enum Kind: Sendable { case part, pool, missingPart, missingPool, ending }
        package let id: String
        package let resource: String
        package let kind: Kind
        package let center: SIMD3<Double>
        package let size: SIMD3<Double>
        package let problems: Int
    }

    package struct Edge: Identifiable, Sendable {
        package let id: String
        package let from: String
        package let to: String
        package let label: String
        package let part: String?
        package let point: BlockPosition?
        package let pool: String?
        package let element: UUID?
        package let warning: Bool
        package var sourceOffset = SIMD3<Double>.zero
        package var direction: SIMD3<Double>?
    }

    package let nodes: [Node]
    package let edges: [Edge]
    package let findings: [JigsawFinding]
    package let omittedDependencies: Int
    package let radius: Double
    package let center: SIMD3<Double>

    package init(_ project: JigsawProject, check: () throws -> Void = {}) throws {
        try check()
        guard project.parts.count <= 256, project.pools.count <= 256,
            project.parts.allSatisfy({ $0.dimensions.count == 3 && $0.dimensions.allSatisfy { (1...128).contains($0) } }),
            project.parts.reduce(0, { $0 + $1.connectorCount }) <= 10_000,
            project.pools.reduce(0, { $0 + $1.elements.count }) <= 4096
        else {
            throw WorldError.invalid("The graph supports 256 parts, 256 pools and 10000 connectors")
        }
        findings = project.findings()
        let partProblems = Dictionary(grouping: findings.compactMap { $0.part }, by: { $0 }).mapValues(\.count)
        let poolProblems = Dictionary(grouping: findings.filter { $0.part == nil }, by: \.location).mapValues(\.count)
        let connectorProblems = Set(findings.compactMap { finding in finding.part.flatMap { part in finding.point.map { "\(part):\($0.x),\($0.y),\($0.z)" } } })
        var nodes: [Node] = []
        var edges: [Edge] = []
        var known = Set<String>()
        var omitted = Set<String>()
        func resource(_ value: String) -> String { (try? JigsawID.canonical(value)) ?? value }
        func add(_ id: String, kind: Node.Kind, size: SIMD3<Double> = SIMD3(repeating: 3)) -> String {
            let key = (kind == .part || kind == .missingPart ? "part:" : "pool:") + resource(id)
            guard known.insert(key).inserted else { return key }
            guard nodes.count < 1024 else {
                omitted.insert(key)
                return key
            }
            let index = nodes.count
            let columns = max(1, Int(ceil(sqrt(Double(max(1, project.parts.count))))))
            let center: SIMD3<Double>
            if kind == .part {
                let row = index / columns
                let column = index % columns
                center = SIMD3(Double(column) * 16, 0, Double(row) * 16)
            } else {
                let poolIndex = index - project.parts.count
                center = SIMD3(Double(poolIndex % columns) * 16, 20, Double(poolIndex / columns) * 16 - 8)
            }
            nodes.append(
                Node(
                    id: key, resource: resource(id), kind: kind, center: center, size: size,
                    problems: kind == .part ? partProblems[id] ?? 0 : poolProblems[id] ?? 0))
            return key
        }
        for part in project.parts {
            try check()
            let d = part.dimensions.map(Double.init)
            let scale = 7 / max(1, d.max() ?? 1)
            _ = add(part.id, kind: .part, size: SIMD3(max(1, d[0] * scale), max(1, d[1] * scale), max(1, d[2] * scale)))
        }
        for pool in project.pools { _ = add(pool.id, kind: .pool) }
        let parts = Set(project.parts.map(\.id))
        let pools = Set(project.pools.map(\.id))
        func poolNode(_ id: String) -> String {
            let id = resource(id)
            return add(id, kind: id == "minecraft:empty" ? .ending : pools.contains(id) ? .pool : .missingPool)
        }
        for part in project.parts {
            for connector in part.connectors {
                try check()
                let p = connector.point
                let warnings = connectorProblems.contains("\(part.id):\(p.x),\(p.y),\(p.z)")
                let dimensions = part.dimensions.map(Double.init)
                let scale = 7 / max(1, Double(part.dimensions.max() ?? 1))
                let size = SIMD3(max(1, dimensions[0] * scale), max(1, dimensions[1] * scale), max(1, dimensions[2] * scale))
                let offset =
                    SIMD3((Double(p.x) + 0.5) / dimensions[0] - 0.5, (Double(p.y) + 0.5) / dimensions[1] - 0.5, (Double(p.z) + 0.5) / dimensions[2] - 0.5)
                    * size
                edges.append(
                    Edge(
                        id: "connector:\(part.id):\(p.x),\(p.y),\(p.z)", from: "part:" + part.id, to: poolNode(connector.pool),
                        label: connector.target, part: part.id, point: p, pool: resource(connector.pool), element: nil, warning: warnings,
                        sourceOffset: offset, direction: connector.front))
            }
        }
        for pool in project.pools {
            for element in pool.elements {
                try check()
                guard element.opaque == nil else { continue }
                let destination = element.template.map { add($0, kind: parts.contains(resource($0)) ? .part : .missingPart) } ?? poolNode("minecraft:empty")
                edges.append(
                    Edge(
                        id: "element:" + pool.id + ":" + element.id.uuidString, from: "pool:" + pool.id, to: destination, label: "\(element.weight) ×",
                        part: element.template, point: nil, pool: pool.id, element: element.id,
                        warning: element.weight < 1 || element.weight > 150 || element.template.map { !parts.contains(resource($0)) } == true))
            }
            if pool.fallback != "minecraft:empty" {
                edges.append(
                    Edge(
                        id: "fallback:" + pool.id, from: "pool:" + pool.id, to: poolNode(pool.fallback), label: "Fallback",
                        part: nil, point: nil, pool: pool.id, element: nil, warning: !pools.contains(resource(pool.fallback))))
            }
        }
        try check()
        self.nodes = nodes
        self.edges = edges
        omittedDependencies = omitted.count
        let low = nodes.reduce(SIMD3<Double>(repeating: .infinity)) { SIMD3(min($0.x, $1.center.x), min($0.y, $1.center.y), min($0.z, $1.center.z)) }
        let high = nodes.reduce(SIMD3<Double>(repeating: -.infinity)) { SIMD3(max($0.x, $1.center.x), max($0.y, $1.center.y), max($0.z, $1.center.z)) }
        center = nodes.isEmpty ? .zero : (low + high) / 2
        radius = nodes.isEmpty ? 16 : max(16, sqrt((high - low).x * (high - low).x + (high - low).y * (high - low).y + (high - low).z * (high - low).z) / 2 + 8)
    }
}
