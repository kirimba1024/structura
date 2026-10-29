import TestSupport
import Editing
import PixelUI
import WorldModel
import Formats
import SwiftUI
import XCTest
@testable import Shell

@MainActor final class PixelActionGroupTests: XCTestCase {
    func testRowsWrapWholeCellsAndCenterEveryIncompleteRow() async throws {
        for columns in [nil,6] as [Int?] {
            for width in [92,156,304,416] {
                let group = PixelActionGroup(columns: columns) {
                    ForEach(0..<11) { index in
                        IconActionButton("cube",title: "Cell \(index)",detail: "Action \(index)",enabled: index != 3,selected: index == 2,disabledReason: index == 3 ? "Fixture action unavailable" : nil) {}
                    }
                }
                let host = try await host(group,width: width,height: 240)
                let targets = targets(host).filter { $0.accessibilityHelp()?.hasPrefix("Cell ") == true }.sorted { number($0) < number($1) }
                XCTAssertEqual(targets.count,11)
                let capacity = min(columns ?? 11,(width-8+4)/32)
                let frames = targets.map { $0.convert($0.bounds,to: host) }
                for frame in frames {
                    XCTAssertEqual(frame.width,28,accuracy: 0.1)
                    XCTAssertEqual(frame.height,28,accuracy: 0.1)
                    XCTAssertTrue(host.bounds.contains(frame))
                }
                for start in stride(from: 0,to: 11,by: capacity) {
                    let row = Array(frames[start..<min(11,start+capacity)])
                    XCTAssertEqual((row.first!.minX+row.last!.maxX)/2,CGFloat(width)/2,accuracy: 0.1)
                    for pair in zip(row,row.dropFirst()) {
                        XCTAssertEqual(pair.0.minY,pair.1.minY,accuracy: 0.1)
                        XCTAssertEqual(pair.1.minX-pair.0.maxX,4,accuracy: 0.1)
                    }
                    if start >= capacity {
                        XCTAssertEqual(abs(row[0].minY-frames[start-capacity].minY),32,accuracy: 0.1)
                    }
                }
                XCTAssertTrue(targets[3].accessibilityHelp()?.contains("Unavailable:") == true)
                try save(group.frame(width: CGFloat(width)).padding(.vertical,4),name: "compact-\(columns ?? 0)-\(width)")
            }
        }
    }

    func testMixedToolbarControlsShareTheirVerticalCenter() async throws {
        let view = PixelActionLayout {
            PixelActionGroup { IconActionButton("cube",title: "Grouped",detail: "Framed control") {} }
            IconActionButton("cube",title: "Plain",detail: "Unframed control") {}
            Text("Saved").frame(height: 28).hoverHint("Status")
        }.frame(maxWidth: .infinity)
        let host = try await host(view,width: 416,height: 80)
        let hints = targets(host)
        var centers: [CGFloat] = []
        for prefix in ["Grouped\n","Plain\n","Status"] {
            let target = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(prefix) == true })
            centers.append(target.convert(target.bounds,to: host).midY)
        }
        XCTAssertEqual(centers[0],centers[1],accuracy: 0.1)
        XCTAssertEqual(centers[0],centers[2],accuracy: 0.1)
        try saveHosted(host,name: "compact-mixed-toolbar")
    }

    func testEmptyGroupReservesNoHeight() throws {
        let renderer = ImageRenderer(content: PixelActionGroup {}.frame(width: 304))
        XCTAssertEqual(renderer.nsImage?.size.height ?? 0,0)
    }

    func testMatrixHasCompactBoundsAndFourPointInsetsAtBothScales() throws {
        let group = PixelActionGroup(columns: 6) {
            ForEach(0..<12) { _ in IconActionButton("cube",title: "Action",detail: "Matrix action") {} }
        }.font(Appearance.body).buttonStyle(PixelButtonStyle()).frame(width: 304)
        let renderer = ImageRenderer(content: group)
        for scale in [1.0,2.0] {
            renderer.scale = scale
            let image = try XCTUnwrap(renderer.cgImage)
            XCTAssertEqual(image.width,Int(304*scale))
            XCTAssertEqual(image.height,Int(68*scale))
        }
        try save(group,name: "compact-matrix-insets")
    }

    func testApplyGroupStaysCenteredBesideCancelBelowEveryPointerMode() async throws {
        let fixture = try EditorFeedbackFixture();defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let original = try Data(contentsOf: fixture.file)
        for tool in [WorkspaceEditorMode.select,.paint,.erase,.terrain] {
            if tool == .terrain { session.choosePointerTool(.paint,terrain: true) }
            else { session.choosePointerTool(tool == .paint ? .paint : tool == .erase ? .erase : .select) }
            for immediate in [false,true] {
                editing.setApplyImmediately(immediate)
                let view = WorkspaceInspector(session: session,editing: editing,height: 650)
                let host = try await host(view,width: 320,height: 650)
                let targets = targets(host)
                @MainActor func frame(_ prefix: String) throws -> CGRect {
                    let target = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix(prefix) == true },prefix)
                    return target.convert(target.bounds,to: host)
                }
                let mode = try frame(immediate ? "Apply immediately\n" : "Preview\n")
                let apply = try frame("Apply · Return"),cancel = try frame("Clear selection or close tool · Esc")
                XCTAssertEqual(mode.minY,apply.minY,accuracy: 0.1)
                XCTAssertEqual(apply.minY,cancel.minY,accuracy: 0.1)
                XCTAssertEqual(apply.minX-mode.maxX,4,accuracy: 0.1)
                XCTAssertEqual(cancel.minX-apply.maxX,4,accuracy: 0.1)
                XCTAssertEqual((mode.minX+cancel.maxX)/2,160,accuracy: 0.1)
                try saveHosted(host,name: "compact-inspector-\(tool)-\(immediate)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file),original)
        await session.shutdown()
    }

    private func host<V: View>(_ view: V,width: Int,height: Int) async throws -> NSHostingView<some View> {
        let host = NSHostingView(rootView: view.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).hoverHints())
        host.appearance = NSAppearance(named: .aqua)
        host.frame = CGRect(x: 0,y: 0,width: CGFloat(width),height: CGFloat(height))
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        if let target = view as? HoverHintTarget { return [target] }
        return view.subviews.flatMap { targets($0) }
    }

    private func number(_ target: HoverHintTarget) -> Int {
        Int((target.accessibilityHelp() ?? "").split(separator: "\n").first?.split(separator: " ").last ?? "-1") ?? -1
    }

    private func saveHosted(_ host: NSView,name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        for scale in [1.0,2.0] {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: Int(host.bounds.width*scale),pixelsHigh: Int(host.bounds.height*scale),bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
            bitmap.size = host.bounds.size
            host.cacheDisplay(in: host.bounds,to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png,properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name+"-\(Int(scale))x.png"))
        }
    }

    private func save<V: View>(_ view: V,name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        for scale in [1.0,2.0] {
            let renderer = ImageRenderer(content: view.font(Appearance.body).buttonStyle(PixelButtonStyle()).foregroundStyle(Appearance.ink).background(Appearance.paper))
            renderer.scale = scale
            let image = try XCTUnwrap(renderer.cgImage)
            let bitmap = NSBitmapImageRep(cgImage: image)
            let data = try XCTUnwrap(bitmap.representation(using: .png,properties: [:]))
            try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name+"-\(Int(scale))x.png"))
        }
    }
}
