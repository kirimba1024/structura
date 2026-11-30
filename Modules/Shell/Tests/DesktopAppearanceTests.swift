import AppKit
import PixelUI
import SwiftUI
import XCTest

@MainActor final class DesktopAppearanceTests: XCTestCase {
    func testControlsRemainReadableAndBoundedInBothSystemAppearancesAtBothScales() async throws {
        for dark in [false, true] {
            let host = NSHostingView(rootView: controls.preferredColorScheme(dark ? .dark : .light).hoverHints())
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
            await waitForLayout(host, when: { self.targets(host).filter { !($0.accessibilityHelp() ?? "").isEmpty }.count == 12 })
            host.frame.size = host.fittingSize
            await waitForLayout(host)
            XCTAssertEqual(host.bounds.width, 320, accuracy: 0.5)
            XCTAssertLessThan(host.bounds.height, 320)
            let controls = targets(host).filter { !($0.accessibilityHelp() ?? "").isEmpty }
            XCTAssertEqual(controls.count, 12)
            let selected = try XCTUnwrap(controls.first { $0.accessibilityHelp() == "Selected" })
            let selectedRect = selected.convert(selected.bounds, to: host).insetBy(dx: 6, dy: 4)
            let idleIcon = try XCTUnwrap(controls.first { $0.accessibilityHelp()?.hasPrefix("Wiki\n") == true })
            let idleIconRect = idleIcon.convert(idleIcon.bounds, to: host)
            let activeIcon = try XCTUnwrap(controls.first { $0.accessibilityHelp()?.hasPrefix("Select\n") == true })
            let activeIconRect = activeIcon.convert(activeIcon.bounds, to: host)
            for target in controls {
                let rect = target.convert(target.bounds, to: host)
                XCTAssertGreaterThanOrEqual(rect.minX, 0)
                XCTAssertLessThanOrEqual(rect.maxX, 320.5)
                XCTAssertGreaterThanOrEqual(rect.minY, 0)
                XCTAssertLessThanOrEqual(rect.maxY, host.bounds.height + 0.5)
                XCTAssertEqual(rect.height, 28, accuracy: 0.5)
            }
            for scale in [1, 2] {
                let bitmap = try XCTUnwrap(
                    NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * scale, pixelsHigh: Int(host.bounds.height) * scale,
                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                bitmap.size = host.bounds.size
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let xScale = CGFloat(bitmap.pixelsWide) / host.bounds.width
                let yScale = CGFloat(bitmap.pixelsHigh) / host.bounds.height
                func pixel(x: CGFloat, y: CGFloat) throws -> NSColor {
                    let row = host.isFlipped ? y : host.bounds.height - y
                    return try XCTUnwrap(bitmap.colorAt(x: Int(x * xScale), y: Int(row * yScale))?.usingColorSpace(.sRGB))
                }
                let background = try XCTUnwrap(bitmap.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB))
                if dark { XCTAssertLessThan(background.redComponent, 0.25) } else { XCTAssertGreaterThan(background.redComponent, 0.8) }
                XCTAssertEqual(try pixel(x: idleIconRect.minX + 1, y: idleIconRect.midY), background, "Idle icon margin matches the toolbar")
                let activeFill = try pixel(x: activeIconRect.minX + 2, y: activeIconRect.midY)
                XCTAssertNotEqual(activeFill, background, "Selection fills the button margin")
                XCTAssertEqual(
                    try pixel(x: activeIconRect.minX + 0.5 / xScale, y: activeIconRect.midY), activeFill, "Selected icon has a uniform fill at its edge")
                let selectedLuminance = luminance(try pixel(x: selectedRect.minX, y: selectedRect.midY))
                var readable = 0
                var selectedReadable = 0
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                        let low = min(pixel.redComponent, pixel.greenComponent, pixel.blueComponent)
                        let high = max(pixel.redComponent, pixel.greenComponent, pixel.blueComponent)
                        if high - low < 0.1, dark ? low > 0.8 : high < 0.2 {
                            readable += 1
                        }
                        let point = CGPoint(x: CGFloat(x) / xScale, y: host.isFlipped ? CGFloat(y) / yScale : host.bounds.height - CGFloat(y) / yScale)
                        if selectedRect.contains(point), high - low < 0.1 {
                            let value = luminance(pixel)
                            if (max(value, selectedLuminance) + 0.05) / (min(value, selectedLuminance) + 0.05) >= 4.5 { selectedReadable += 1 }
                        }
                    }
                }
                XCTAssertGreaterThan(readable, 100 * scale * scale)
                XCTAssertGreaterThan(selectedReadable, 5 * scale * scale, "Selected text must retain 4.5:1 contrast in both appearances")
                if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                        to: URL(fileURLWithPath: folder).appendingPathComponent("desktop-controls-\(dark ? "dark" : "light")-\(scale)x.png"))
                }
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Workspace controls").font(Appearance.title)
            PixelActionGroup {
                IconActionButton("cursorarrow", title: "Select", detail: "Select blocks and objects", selected: true) {}
                IconActionButton("paintbrush", title: "Paint", detail: "Place a material") {}
                IconActionButton("eraser", title: "Erase", detail: "Remove a material") {}
                IconActionButton("book", title: "Wiki", detail: "Read the local reference") {}
                IconActionButton("trash", title: "Delete", detail: "Delete the selection", disabledReason: "No selection") {}
            }
            HStack(spacing: 4) {
                Button("Normal") {}.buttonStyle(PixelButtonStyle()).hoverHint("Normal")
                Button("Selected") {}.buttonStyle(PixelButtonStyle(selected: true)).hoverHint("Selected")
                Button("Unavailable") {}.buttonStyle(PixelButtonStyle()).disabled(true).hoverHint("Unavailable")
            }
            PixelPicker(title: "Dimension", selection: .constant("Overworld"), values: ["Overworld", "The Nether", "The End"], label: { $0 })
            HStack(spacing: 4) {
                TextField("", text: .constant("-123.75")).modifier(PixelTextFieldAppearance(axis: 0))
                TextField("", text: .constant("64")).modifier(PixelTextFieldAppearance(axis: 1))
                TextField("", text: .constant("2047")).modifier(PixelTextFieldAppearance(axis: 2))
            }
            Toggle("Show grid", isOn: .constant(true)).toggleStyle(PixelToggleStyle())
            Text("Choose a tool, then work directly in the scene.").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
        }.padding(12).frame(width: 320).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        if let target = view as? HoverHintTarget { return [target] }
        return view.subviews.flatMap(targets)
    }

    private func luminance(_ color: NSColor) -> CGFloat {
        func linear(_ value: CGFloat) -> CGFloat { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return linear(color.redComponent) * 0.2126 + linear(color.greenComponent) * 0.7152 + linear(color.blueComponent) * 0.0722
    }
}
