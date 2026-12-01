import Jigsaw
import JigsawCore
import Meshing
import PixelUI
import SwiftUI
import WorldModel

struct JigsawAssemblyOverlay: View {
    let session: DocumentSession
    private var workspace: JigsawWorkspace { session.application.jigsaw }

    var body: some View {
        GeometryReader { geometry in
            if let scene = session.jigsawScene, scene.projectID == workspace.identifier, scene.revision == workspace.revision,
                let project = workspace.project, let assembly = project.assembly
            {
                let view = CameraSnapshot(
                    position: session.cameraPresentation.position, forward: session.cameraPresentation.forward,
                    aspect: Float(max(1, geometry.size.width) / max(1, geometry.size.height)), inputAt: nil)
                let selected = scene.parts.first { $0.instance.id == workspace.selectedInstance }
                let connections = Set([workspace.selectedConnection, workspace.hoveredConnection].compactMap { $0 })
                let focus = Set([workspace.selectedInstance, workspace.hoveredInstance].compactMap { $0 })
                    .union(scene.connections.filter { connections.contains($0.id) }.flatMap { [$0.link.from, $0.link.to] })
                let links =
                    workspace.connectionsShown ? scene.connections.filter { focus.isEmpty || focus.contains($0.link.from) || focus.contains($0.link.to) } : []
                let highlighted = focus.union(links.flatMap { [$0.link.from, $0.link.to] })
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in
                        for part in scene.parts where highlighted.contains(part.instance.id) {
                            drawBounds(part.bounds, view: view, size: size, selected: part.instance.id == workspace.selectedInstance, context: &context)
                        }
                        for link in links {
                            guard let from = projectPoint(link.start.vector + SIMD3(repeating: 0.5), view: view, size: size),
                                let to = projectPoint(link.end.vector + SIMD3(repeating: 0.5), view: view, size: size)
                            else { continue }
                            var line = Path()
                            line.move(to: from)
                            line.addLine(to: to)
                            context.stroke(line, with: .color(.black), lineWidth: connections.contains(link.id) ? 7 : 5)
                            context.stroke(
                                line, with: .color(link.joined ? Appearance.accent : .red),
                                lineWidth: connections.contains(link.id) ? 3 : 2)
                        }
                    }.allowsHitTesting(false)
                    ForEach(links) { link in
                        if let point = projectPoint((link.start.vector + link.end.vector) / 2, view: view, size: geometry.size) {
                            Button {
                                guard scene.projectID == workspace.identifier, scene.revision == workspace.revision else { return }
                                workspace.selectedConnection = link.id
                                workspace.selectedInstance = link.link.from
                            } label: {
                                Circle().fill(link.joined ? Appearance.accent : .red)
                                    .overlay(Circle().stroke(.white, lineWidth: 2)).frame(width: 14, height: 14)
                            }.buttonStyle(.plain).frame(width: 28, height: 28)
                                .accessibilityLabel("Inspect connection").hoverHint("Inspect connection\nShow the two parts joined here.")
                                .onHover { active in
                                    if active {
                                        workspace.hoveredConnection = link.id
                                    } else if workspace.hoveredConnection == link.id {
                                        workspace.hoveredConnection = nil
                                    }
                                }.position(point)
                        }
                    }
                    if let link = scene.connections.first(where: { $0.id == workspace.selectedConnection }) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(link.joined ? "Connected parts" : "Disconnected joint").font(Appearance.body)
                            Text(project.name(for: assembly.instances.first(where: { $0.id == link.link.from })?.part ?? link.link.from)).font(Appearance.note)
                            Text(project.name(for: assembly.instances.first(where: { $0.id == link.link.to })?.part ?? link.link.to)).font(Appearance.note)
                            PixelActionGroup {
                                IconActionButton("scope", title: "Focus first part", detail: "Frame the first part without changing its position.") {
                                    session.fitJigsawAssembly(part: link.link.from)
                                }
                                IconActionButton("scope", title: "Focus second part", detail: "Frame the second part without changing its position.") {
                                    session.fitJigsawAssembly(part: link.link.to)
                                }
                                close
                            }
                        }.padding(8).background(Appearance.paper).border(Appearance.muted).frame(width: 240)
                            .position(cardPoint((link.start.vector + link.end.vector) / 2, view: view, size: geometry.size))
                    } else if let part = selected {
                        let selected = part.instance
                        let bounds = part.bounds
                        VStack(alignment: .leading, spacing: 6) {
                            Text(project.name(for: selected.part)).font(Appearance.body).lineLimit(2)
                            Text(selected.part).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(2)
                            let uses = assembly.instances.filter { $0.part == selected.part }.count
                            Text("\(uses) \(uses == 1 ? "use" : "uses") of this source").font(Appearance.note)
                            PixelActionGroup {
                                IconActionButton("scope", title: "Focus part", detail: "Frame this part. The source and layout stay unchanged.") {
                                    session.fitJigsawAssembly(part: selected.id)
                                }
                                close
                            }
                        }.padding(8).background(Appearance.paper).border(Appearance.muted).frame(width: 240)
                            .accessibilityIdentifier("jigsaw.part-details")
                            .position(cardPoint((bounds.lower.vector + bounds.upper.vector + 1) / 2, view: view, size: geometry.size))
                    } else if let hovered = scene.parts.first(where: { $0.instance.id == workspace.hoveredInstance }) {
                        Text(project.name(for: hovered.instance.part)).font(Appearance.note).padding(6).background(Appearance.paper)
                            .position(cardPoint(hovered.bounds.upper.vector, view: view, size: geometry.size)).allowsHitTesting(false)
                    }
                }
            }
        }
    }

    private var close: some View {
        IconActionButton("xmark", title: "Clear selection", detail: "Close these details and keep the current view.") { workspace.clearSelection() }
    }

    private func projectPoint(_ world: SIMD3<Double>, view: CameraSnapshot, size: CGSize) -> CGPoint? {
        guard let scene = session.jigsawScene, let point = view.project(world - scene.origin.vector) else { return nil }
        return CGPoint(x: CGFloat(point.x + 1) * size.width / 2, y: CGFloat(1 - point.y) * size.height / 2)
    }

    private func cardPoint(_ world: SIMD3<Double>, view: CameraSnapshot, size: CGSize) -> CGPoint {
        let point = projectPoint(world, view: view, size: size) ?? CGPoint(x: size.width / 2, y: size.height / 2)
        let x = point.x + 250 + 128 <= size.width ? point.x + 250 : point.x - 250
        return CGPoint(x: max(128, min(size.width - 128, x)), y: max(146, min(size.height - 90, point.y)))
    }

    private func drawBounds(_ bounds: BlockSelection, view: CameraSnapshot, size: CGSize, selected: Bool, context: inout GraphicsContext) {
        let low = bounds.lower.vector
        let high = bounds.upper.vector + SIMD3(repeating: 1)
        let vertices = (0..<8).map { mask in SIMD3(mask & 1 == 0 ? low.x : high.x, mask & 2 == 0 ? low.y : high.y, mask & 4 == 0 ? low.z : high.z) }
        var line = Path()
        for index in 0..<8 {
            for bit in [1, 2, 4] where index & bit == 0 {
                if let a = projectPoint(vertices[index], view: view, size: size), let b = projectPoint(vertices[index | bit], view: view, size: size) {
                    line.move(to: a)
                    line.addLine(to: b)
                }
            }
        }
        context.stroke(line, with: .color(.black.opacity(0.8)), lineWidth: selected ? 4 : 3)
        context.stroke(line, with: .color(selected ? Appearance.accent : .yellow), lineWidth: selected ? 2 : 1.5)
    }
}
