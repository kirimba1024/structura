import AppKit
import Jigsaw
import JigsawCore
import Meshing
import PixelUI
import SwiftUI
import WorldModel
import XCTest

@testable import Shell

@MainActor final class JigsawPreparedConnectionWorkflowTests: XCTestCase {
    func testOverlayUsesThePublishedConnectionsAcrossCameraSelectionAndAssemblyChanges() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let original = try Data(contentsOf: fixture.file)
        root.openJigsawExample()
        await root.application.jigsawCommandTask?.value
        let workspace = root.application.jigsaw
        let first = try XCTUnwrap(root.workshop.activeEditor)
        let firstContext = try XCTUnwrap(first.jigsawScene)
        let firstProject = try XCTUnwrap(workspace.project)
        let firstAssembly = try XCTUnwrap(firstProject.assembly)
        XCTAssertEqual(firstContext.connections.map(\.link), firstAssembly.connections)
        first.sceneViewportSize = CGSize(width: 1040, height: 650)
        first.chooseJigsawView(.top)
        let overlay = host(first)
        await assertOverlay(overlay, session: first, links: firstAssembly.connections)
        first.chooseJigsawView(.isometric)
        await assertOverlay(overlay, session: first, links: firstAssembly.connections)
        XCTAssertEqual(first.jigsawScene?.connections, firstContext.connections)
        workspace.selectedInstance = "hall"
        await assertOverlay(overlay, session: first, links: firstAssembly.connections.filter { $0.from == "hall" || $0.to == "hall" })
        workspace.clearSelection()
        workspace.selectedConnection = "branch-end"
        let focus = Set(["branch", "end"])
        await assertOverlay(overlay, session: first, links: firstAssembly.connections.filter { focus.contains($0.from) || focus.contains($0.to) })
        workspace.connectionsShown = false
        await waitForLayout(overlay, when: { self.targets(overlay).isEmpty })
        workspace.connectionsShown = true
        workspace.clearSelection()

        var next = try JigsawExample.preparedProject(id: "next:main")
        var assembly = try XCTUnwrap(next.assembly)
        for index in assembly.connections.indices { assembly.connections[index].id = "next-" + assembly.connections[index].id }
        let hall = try XCTUnwrap(assembly.instances.firstIndex { $0.id == "hall" })
        assembly.instances[hall].position = assembly.instances[hall].position + .init(x: 14, y: 0, z: 0)
        next.assembly = assembly
        let file = fixture.root.appendingPathComponent("Next.structurajigsaw")
        _ = try JigsawProjectFiles.save(next, to: file, expected: nil)
        let packBytes = try Data(contentsOf: file)
        try await workspace.open(file).value
        await waitForLayout(overlay, when: { self.targets(overlay).isEmpty })
        XCTAssertNotEqual(firstContext.revision, workspace.revision)
        XCTAssertEqual(first.jigsawScene?.connections, firstContext.connections)
        try await root.showJigsawAssemblyNow()
        let second = try XCTUnwrap(root.workshop.activeEditor)
        XCTAssertFalse(second === first)
        let secondContext = try XCTUnwrap(second.jigsawScene)
        XCTAssertEqual(secondContext.projectID, workspace.identifier)
        XCTAssertEqual(secondContext.revision, workspace.revision)
        XCTAssertEqual(secondContext.connections.map(\.link), assembly.connections)
        XCTAssertEqual(secondContext.connections.filter(\.joined).count, 2)
        XCTAssertNotEqual(secondContext.connections, firstContext.connections)
        second.sceneViewportSize = CGSize(width: 1040, height: 650)
        second.chooseJigsawView(.top)
        await assertOverlay(host(second), session: second, links: assembly.connections)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertEqual(try Data(contentsOf: file), packBytes)
        await root.shutdown()
    }

    private func host(_ session: DocumentSession) -> NSHostingView<some View> {
        let view = NSHostingView(rootView: JigsawAssemblyOverlay(session: session).hoverHints().frame(width: 1040, height: 650))
        view.frame = CGRect(x: 0, y: 0, width: 1040, height: 650)
        return view
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        descendants(view).compactMap { $0 as? HoverHintTarget }.filter { $0.accessibilityHelp()?.hasPrefix("Inspect connection\n") == true }
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    private func assertOverlay(_ host: NSView, session: DocumentSession, links: [JigsawAssembly.Connection]) async {
        await waitForLayout(host, when: { self.targets(host).count == links.count })
        let controls = targets(host)
        XCTAssertEqual(controls.count, links.count)
        guard let context = session.jigsawScene, let project = session.application.jigsaw.project, let assembly = project.assembly else {
            return XCTFail("Expected the published assembly")
        }
        let camera = CameraSnapshot(position: session.cameraPresentation.position, forward: session.cameraPresentation.forward, aspect: 1.6, inputAt: nil)
        for link in links {
            guard let (start, end) = assembly.endpoints(link), let projected = camera.project((start.vector + end.vector) / 2 - context.origin.vector) else {
                XCTFail("The connection should project into the current view")
                continue
            }
            let expected = CGPoint(x: CGFloat(projected.x + 1) * host.bounds.width / 2, y: CGFloat(1 - projected.y) * host.bounds.height / 2)
            XCTAssertTrue(
                controls.contains {
                    let frame = $0.convert($0.bounds, to: host)
                    return abs(frame.midX - expected.x) < 1 && abs(frame.midY - expected.y) < 1
                }, link.id)
        }
    }
}
