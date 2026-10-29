import Jigsaw
import JigsawCore
import PixelUI
import SwiftUI

struct JigsawGraphPanel: View {
    let session: DocumentSession
    var expanded = false
    @Bindable private var workspace: JigsawWorkspace
    @State private var drag: GraphDrag?
    @State private var magnification: Double?
    @State private var hovered: String?
    @State private var matchesShown = false

    init(session: DocumentSession, expanded: Bool = false) {
        self.session = session
        self.expanded = expanded
        workspace = session.application.jigsaw
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "point.3.connected.trianglepath.dotted").frame(width: 28, height: 28).hoverHint(
                    "Connection graph\nParts are cyan volumes; pools are amber diamonds. Arrows show direction, dashed links are fallback or empty endings, dotted cyan links are static connector matches."
                ).accessibilityLabel("Connection graph")
                Spacer(minLength: 0)
                IconActionButton(
                    "scope", title: "Focus neighbours", detail: "Show the selected part or pool and its direct links. Select a node or connector first.",
                    enabled: workspace.graphSelection != nil, selected: workspace.graphNeighboursOnly
                ) {
                    workspace.graphNeighboursOnly.toggle()
                    workspace.fitGraph()
                }
                IconActionButton(
                    "viewfinder", title: "Fit graph", detail: "Fit the project and restore its viewing angle. Part data and node arrangement stay unchanged."
                ) { workspace.fitGraph() }
                IconActionButton("minus.magnifyingglass", title: "Zoom graph out", detail: "See more of the connection graph.") {
                    workspace.graphCamera.magnify(0.8)
                }
                IconActionButton("plus.magnifyingglass", title: "Zoom graph in", detail: "Inspect graph nodes and links.") {
                    workspace.graphCamera.magnify(1.25)
                }
                IconActionButton(
                    expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right.square",
                    title: expanded ? "Return to part" : "Expand graph",
                    detail: "Switch between the project graph and the part scene. Selection, camera and edits stay in place.",
                    enabled: !expanded || session.editsJigsawPart
                ) { workspace.graphExpanded = !expanded }
            }.padding(.horizontal, 8).frame(height: 36)
            GeometryReader { geometry in
                if let graph = workspace.graph, !graph.nodes.isEmpty {
                    let projection = GraphProjection(graph: graph, camera: workspace.graphCamera, offsets: workspace.graphOffsets, size: geometry.size)
                    let selected = graph.edges.first { $0.id == workspace.graphSelection }
                    let focus = selected.map { Set([$0.from, $0.to]) } ?? Set([workspace.graphSelection].compactMap { $0 })
                    let edges = graph.edges.filter { !workspace.graphNeighboursOnly || focus.isEmpty || focus.contains($0.from) || focus.contains($0.to) }
                    let related = edges.filter { focus.contains($0.from) || focus.contains($0.to) }
                    let unrelated = edges.filter { !focus.contains($0.from) && !focus.contains($0.to) }
                    let shown = Array((related + unrelated).prefix(2048))
                    Canvas { context, size in
                        drawGrid(&context, projection)
                        for edge in shown { drawEdge(edge, &context, projection) }
                        if let selected, let part = selected.part, selected.point != nil {
                            for match in workspace.connectionMatches {
                                if let a = projection.node("part:" + part), let b = projection.node("part:" + match.part) {
                                    var path = Path()
                                    path.move(to: a)
                                    path.addLine(to: b)
                                    context.stroke(path, with: .color(.cyan.opacity(0.65)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 5]))
                                }
                            }
                        }
                        let neighbours = Set(shown.flatMap { [$0.from, $0.to] }).union(focus)
                        for node in graph.nodes.sorted(by: { projection.depth($0) < projection.depth($1) }) {
                            let dimmed = workspace.graphNeighboursOnly && !focus.isEmpty && !neighbours.contains(node.id)
                            drawNode(node, &context, projection, dimmed: dimmed)
                        }
                        for edge in shown where edge.point != nil { drawPort(edge, &context, projection) }
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onChanged { value in
                            if drag == nil {
                                let node = projection.hitNode(value.startLocation)
                                drag = GraphDrag(camera: workspace.graphCamera, node: node, offset: node.flatMap { workspace.graphOffsets[$0] } ?? .zero)
                            }
                            guard let drag else { return }
                            let delta = SIMD2(Double(value.translation.width), Double(value.translation.height))
                            if let node = drag.node {
                                workspace.graphOffsets[node] = drag.offset + drag.camera.displacement(delta, scale: projection.scale)
                            } else {
                                var camera = drag.camera
                                camera.orbit(delta)
                                workspace.graphCamera = camera
                            }
                        }.onEnded { value in
                            if hypot(value.translation.width, value.translation.height) < 4 {
                                if let id = projection.hitPort(value.location, edges: shown) ?? projection.hitNode(value.location)
                                    ?? projection.hitEdge(value.location, edges: shown)
                                {
                                    session.activateJigsawGraphItem(id)
                                }
                            }
                            drag = nil
                        }
                    )
                    .simultaneousGesture(
                        MagnificationGesture().onChanged { value in
                            if magnification == nil { magnification = workspace.graphCamera.zoom }
                            var camera = workspace.graphCamera
                            camera.zoom = magnification ?? 1
                            camera.magnify(value)
                            workspace.graphCamera = camera
                        }.onEnded { _ in magnification = nil }
                    )
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point):
                            hovered = projection.hitPort(point, edges: shown) ?? projection.hitNode(point) ?? projection.hitEdge(point, edges: shown)
                        case .ended: hovered = nil
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("3D jigsaw connection graph")
                    .accessibilityChildren {
                        ForEach(graph.nodes) { node in Button(node.resource) { session.activateJigsawGraphItem(node.id) } }
                        ForEach(shown) { edge in Button(edge.label + " · " + edge.from + " → " + edge.to) { session.activateJigsawGraphItem(edge.id) } }
                    }
                } else {
                    Image(systemName: "puzzlepiece.extension").font(.system(size: 36, weight: .light)).foregroundStyle(.cyan)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .hoverHint("Empty connection graph\nCreate or open a project, then capture the source selection or import a structure template.")
                        .accessibilityLabel("Empty connection graph")
                }
                if workspace.graphRevision != workspace.revision, workspace.project?.parts.isEmpty == false {
                    ProgressView().controlSize(.small).padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }.background(
                LinearGradient(
                    colors: [Color(red: 0.055, green: 0.095, blue: 0.13), Color(red: 0.10, green: 0.16, blue: 0.20)], startPoint: .top, endPoint: .bottom))
            graphDetails.frame(height: 72, alignment: .topLeading).clipped()
        }.background(Appearance.paper)
            .task(id: workspace.revision) { workspace.refreshGraph() }
    }

    private var graphDetails: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(contextTitle).font(Appearance.body).lineLimit(1).textSelection(.enabled).hoverHint(contextTitle)
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 24)
            HStack(spacing: 4) {
                IconActionButton("square.grid.3x3", title: "Arrange graph", detail: "Restore the automatic node arrangement. Project data stays unchanged.") {
                    workspace.graphOffsets = [:]
                    workspace.fitGraph()
                }
                IconActionButton(
                    "link", title: "Matching connectors",
                    detail:
                        "Inspect static name and orientation matches for the selected connector. Minecraft placement and collisions require runtime testing. Select a connector with matches first.",
                    enabled: selectedConnector != nil && !workspace.connectionMatches.isEmpty && !workspace.busy, selected: matchesShown
                ) { matchesShown.toggle() }
                .hintPopover(isPresented: $matchesShown) { matches }
                PanelHelp(
                    "Drag empty space to orbit; pinch or use the magnifiers to zoom. Drag a node to arrange it. Select a part to edit it, a pin to edit its connector, or a weighted link to adjust the pool. Cyan volumes are parts; amber diamonds are pools; flags are empty endings. Arrows show direction; dashed links are fallback or endings; dots show static matches. Save stores project data; node positions and the viewing angle stay in this session."
                )
                Spacer(minLength: 0)
                count("cube.fill", workspace.project?.parts.count ?? 0, "Structure parts")
                count("square.stack.3d.up.fill", workspace.project?.pools.count ?? 0, "Template pools")
                count("arrow.triangle.branch", workspace.graph?.edges.count ?? 0, "Directed links")
                if let graph = workspace.graph, !graph.findings.isEmpty || graph.omittedDependencies > 0 || graph.edges.count > 2048 {
                    IconActionButton(
                        "exclamationmark.triangle", title: "Connection issues",
                        detail:
                            "\(graph.findings.count) findings; \(graph.omittedDependencies) missing resources beyond the node display budget. Up to 2048 links are drawn, with the current selection first; Focus neighbours narrows the view. Open Checks for all findings.",
                        enabled: !workspace.busy
                    ) {
                        workspace.section = .checks
                        workspace.checkProject()
                    }
                }
            }
        }.padding(.horizontal, 8).padding(.vertical, 4)
    }

    private var contextTitle: String {
        guard let graph = workspace.graph else { return workspace.project?.id ?? "" }
        let item = hovered ?? workspace.graphSelection
        if let node = graph.nodes.first(where: { $0.id == item }) { return node.resource }
        if let edge = graph.edges.first(where: { $0.id == item }) {
            let from = String(edge.from.dropFirst(5))
            let to = String(edge.to.dropFirst(5))
            return from + " → " + to + " · " + edge.label
        }
        return workspace.project?.id ?? ""
    }

    private var selectedConnector: JigsawGraph.Edge? {
        workspace.graph?.edges.first { $0.id == workspace.graphSelection && $0.point != nil }
    }

    private func count(_ symbol: String, _ value: Int, _ title: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 12))
            Text(String(value)).font(Appearance.body)
        }
        .hoverHint(title + "\n" + String(value)).accessibilityLabel(title).accessibilityValue(String(value))
    }

    private var matches: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(workspace.connectionMatches) { match in
                    Button(match.part + " · " + match.quarterTurns.map { "\($0 * 90)°" }.joined(separator: ", ")) {
                        session.editJigsawPart(match.part, point: match.point)
                        matchesShown = false
                    }
                    .buttonStyle(PixelButtonStyle(expands: true)).disabled(workspace.hasPendingInput)
                }
            }.padding(8)
        }.frame(width: 304, height: min(224, CGFloat(workspace.connectionMatches.count) * 32 + 16)).background(Appearance.paper)
    }

    private func drawGrid(_ context: inout GraphicsContext, _ p: GraphProjection) {
        var path = Path()
        let span = max(32, ceil(p.graph.radius / 8) * 8)
        for index in -8...8 {
            let d = Double(index) * span / 8
            path.move(to: p.project(SIMD3(d, -5, -span) + p.graph.center))
            path.addLine(to: p.project(SIMD3(d, -5, span) + p.graph.center))
            path.move(to: p.project(SIMD3(-span, -5, d) + p.graph.center))
            path.addLine(to: p.project(SIMD3(span, -5, d) + p.graph.center))
        }
        context.stroke(path, with: .color(.white.opacity(0.065)), lineWidth: 0.5)
    }

    private func drawEdge(_ edge: JigsawGraph.Edge, _ context: inout GraphicsContext, _ p: GraphProjection) {
        guard let a = p.start(edge), let b = p.node(edge.to) else { return }
        let selected = workspace.graphSelection == edge.id || hovered == edge.id
        let related = selected || workspace.graphSelection == edge.from || workspace.graphSelection == edge.to || hovered == edge.from || hovered == edge.to
        let ending = edge.to == "pool:minecraft:empty"
        let fallback = edge.point == nil && edge.element == nil
        let color: Color = edge.warning ? .orange : ending ? .mint : edge.point != nil ? .cyan : Color(red: 0.96, green: 0.78, blue: 0.4)
        var path = Path()
        path.move(to: a)
        path.addLine(to: b)
        if selected { context.stroke(path, with: .color(color.opacity(0.16)), lineWidth: 9) }
        context.stroke(
            path, with: .color(color.opacity(selected ? 1 : related ? 0.75 : 0.20)),
            style: StrokeStyle(lineWidth: selected ? 2.5 : related ? 1.5 : 0.75, dash: edge.warning || fallback || ending ? [5, 4] : []))
        let dx = b.x - a.x
        let dy = b.y - a.y
        let length = max(1, hypot(dx, dy))
        let tip = CGPoint(x: a.x + dx * 0.66, y: a.y + dy * 0.66)
        let u = CGPoint(x: dx / length, y: dy / length)
        var arrow = Path()
        arrow.move(to: tip)
        arrow.addLine(to: CGPoint(x: tip.x - u.x * 7 - u.y * 3, y: tip.y - u.y * 7 + u.x * 3))
        arrow.addLine(to: CGPoint(x: tip.x - u.x * 7 + u.y * 3, y: tip.y - u.y * 7 - u.x * 3))
        arrow.closeSubpath()
        context.fill(arrow, with: .color(color.opacity(related ? 0.9 : 0.35)))
        if selected || related && edge.element != nil {
            let text =
                Text(
                    edge.warning
                        ? Image(systemName: "exclamationmark.triangle.fill")
                        : Image(systemName: edge.element != nil ? "scalemass" : fallback ? "arrow.turn.down.right" : ending ? "flag.checkered" : "link"))
                + Text(" " + edge.label)
            drawBadge(text, at: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - 10), color: color, context: &context)
        }
    }

    private func drawPort(_ edge: JigsawGraph.Edge, _ context: inout GraphicsContext, _ p: GraphProjection) {
        guard let center = p.centers[edge.from], let direction = edge.direction else { return }
        let selected = workspace.graphSelection == edge.id || hovered == edge.id
        let source = center + edge.sourceOffset
        let a = p.project(source)
        let b = p.project(source + direction * 2)
        let color: Color = edge.warning ? .orange : .cyan
        let radius: Double = selected ? 4 : 2
        context.fill(
            Path(ellipseIn: CGRect(x: a.x - radius, y: a.y - radius, width: radius * 2, height: radius * 2)), with: .color(color.opacity(selected ? 1 : 0.7)))
        if selected || edge.part == session.jigsawPartID {
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            let dx = b.x - a.x
            let dy = b.y - a.y
            let length = max(1, hypot(dx, dy))
            let u = CGPoint(x: dx / length, y: dy / length)
            var arrow = Path()
            arrow.move(to: CGPoint(x: b.x - u.x * 4 - u.y * 3, y: b.y - u.y * 4 + u.x * 3))
            arrow.addLine(to: b)
            arrow.addLine(to: CGPoint(x: b.x - u.x * 4 + u.y * 3, y: b.y - u.y * 4 - u.x * 3))
            context.stroke(arrow, with: .color(color), lineWidth: 1.5)
        }
    }

    private func drawNode(_ node: JigsawGraph.Node, _ context: inout GraphicsContext, _ p: GraphProjection, dimmed: Bool) {
        let selected = workspace.graphSelection == node.id || hovered == node.id || node.id == "part:" + (session.jigsawPartID ?? "")
        let missing = node.kind == .missingPart || node.kind == .missingPool
        let color: Color =
            missing || node.problems > 0 ? .orange : node.kind == .ending ? .mint : node.kind == .pool ? Color(red: 0.96, green: 0.78, blue: 0.4) : .cyan
        var layer = context
        layer.opacity = dimmed ? 0.2 : 1
        let center = node.center + (workspace.graphOffsets[node.id] ?? .zero)
        let corners = (0..<8).map { i in
            center + SIMD3((i & 1 == 0 ? -0.5 : 0.5) * node.size.x, (i & 2 == 0 ? -0.5 : 0.5) * node.size.y, (i & 4 == 0 ? -0.5 : 0.5) * node.size.z)
        }
        if node.kind == .part || node.kind == .missingPart {
            let faces = [[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]]
            for face in faces.sorted(by: { a, b in a.reduce(0) { $0 + p.camera.project(corners[$1]).z } < b.reduce(0) { $0 + p.camera.project(corners[$1]).z } }
            ) {
                var path = Path()
                path.move(to: p.project(corners[face[0]]))
                for i in face.dropFirst() { path.addLine(to: p.project(corners[i])) }
                path.closeSubpath()
                layer.fill(path, with: .color(Color(red: 0.10, green: 0.20, blue: 0.25)))
                layer.fill(path, with: .color(color.opacity(selected ? 0.40 : 0.18)))
                layer.stroke(
                    path, with: .color(color.opacity(selected ? 1 : 0.65)), style: StrokeStyle(lineWidth: selected ? 1.8 : 0.8, dash: missing ? [3, 2] : []))
            }
        } else {
            let screen = p.project(center)
            let r = max(10, node.size.x * p.scale)
            var path = Path()
            if node.kind == .ending {
                path.addEllipse(in: CGRect(x: screen.x - r, y: screen.y - r, width: 2 * r, height: 2 * r))
            } else {
                path.move(to: CGPoint(x: screen.x, y: screen.y - r))
                path.addLine(to: CGPoint(x: screen.x + r, y: screen.y))
                path.addLine(to: CGPoint(x: screen.x, y: screen.y + r))
                path.addLine(to: CGPoint(x: screen.x - r, y: screen.y))
                path.closeSubpath()
            }
            layer.fill(path, with: .color(Color(red: 0.13, green: 0.19, blue: 0.22)))
            layer.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: selected ? 2 : 1, dash: missing ? [3, 2] : []))
        }
        let screen = p.project(center)
        let symbol =
            missing || node.problems > 0
            ? "exclamationmark.triangle.fill" : node.kind == .pool ? "square.stack.3d.up.fill" : node.kind == .ending ? "flag.checkered" : "cube.fill"
        if selected || node.kind != .part {
            layer.draw(Text(Image(systemName: symbol)).font(.system(size: 10, weight: .semibold)).foregroundColor(color), at: screen)
        }
        let name = String(node.resource.split(separator: ":").last ?? "")
        if p.graph.nodes.count <= 24 || selected || p.camera.zoom >= 2.5 {
            layer.draw(
                Text(name).font(Appearance.body).foregroundColor(.white.opacity(selected ? 1 : 0.8)),
                at: CGPoint(x: screen.x, y: screen.y + max(15, node.size.y * p.scale / 2 + 8)))
        }
    }

    private func drawBadge(_ text: Text, at point: CGPoint, color: Color, context: inout GraphicsContext) {
        let resolved = context.resolve(text.font(Appearance.body).foregroundColor(Appearance.ink))
        let size = resolved.measure(in: CGSize(width: 200, height: 20))
        let rect = CGRect(x: point.x - size.width / 2 - 5, y: point.y - 10, width: size.width + 10, height: 20)
        context.fill(Path(rect), with: .color(Appearance.paper))
        context.stroke(Path(rect), with: .color(color.opacity(0.5)), lineWidth: 0.5)
        context.draw(resolved, at: point)
    }
}

private struct GraphDrag {
    let camera: JigsawGraphCamera
    let node: String?
    let offset: SIMD3<Double>
}

private struct GraphProjection {
    let graph: JigsawGraph
    let camera: JigsawGraphCamera
    let offsets: [String: SIMD3<Double>]
    let size: CGSize
    let centers: [String: SIMD3<Double>]
    var scale: Double { Double(min(size.width, size.height)) / ((camera.radius ?? graph.radius) * 2) * camera.zoom * 0.82 }

    init(graph: JigsawGraph, camera: JigsawGraphCamera, offsets: [String: SIMD3<Double>], size: CGSize) {
        self.graph = graph
        self.camera = camera
        self.offsets = offsets
        self.size = size
        centers = Dictionary(graph.nodes.map { ($0.id, $0.center + (offsets[$0.id] ?? .zero)) }, uniquingKeysWith: { first, _ in first })
    }

    func project(_ point: SIMD3<Double>) -> CGPoint {
        let p = camera.project(point - (camera.center ?? graph.center))
        return CGPoint(x: size.width / 2 + p.x * scale, y: size.height / 2 - p.y * scale)
    }

    func node(_ id: String) -> CGPoint? { centers[id].map(project) }
    func start(_ edge: JigsawGraph.Edge) -> CGPoint? { centers[edge.from].map { project($0 + edge.sourceOffset) } }
    func depth(_ node: JigsawGraph.Node) -> Double { camera.project(node.center + (offsets[node.id] ?? .zero)).z }

    func hitNode(_ point: CGPoint) -> String? {
        graph.nodes.sorted { depth($0) > depth($1) }.first { node in
            let p = project(node.center + (offsets[node.id] ?? .zero))
            return hypot(p.x - point.x, p.y - point.y) < max(14, max(node.size.x, node.size.y) * scale / 2 + 5)
        }?.id
    }

    func hitPort(_ point: CGPoint, edges: [JigsawGraph.Edge]) -> String? {
        edges.filter { $0.point != nil }.compactMap { edge -> (String, Double)? in
            guard let p = start(edge) else { return nil }
            return (edge.id, hypot(p.x - point.x, p.y - point.y))
        }.filter { $0.1 < 6 }.min { $0.1 < $1.1 }?.0
    }

    func hitEdge(_ point: CGPoint, edges: [JigsawGraph.Edge]) -> String? {
        edges.map { edge -> (String, Double) in
            guard let a = start(edge), let b = node(edge.to) else { return (edge.id, .infinity) }
            let dx = b.x - a.x
            let dy = b.y - a.y
            let t = min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / max(1, dx * dx + dy * dy)))
            return (edge.id, hypot(point.x - a.x - t * dx, point.y - a.y - t * dy))
        }.filter { $0.1 < 7 }.min { $0.1 < $1.1 }?.0
    }
}
