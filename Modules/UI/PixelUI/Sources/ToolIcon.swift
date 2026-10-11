import AppKit
import SwiftUI

package enum ToolIcon {
    case select, move, copy, fill, replace, erase, paste, inspect, blocks, objects, history, files, stamp

    private var strokes: [[CGPoint]] {
        func path(_ values: [CGFloat]) -> [CGPoint] { stride(from: 0,to: values.count,by: 2).map { CGPoint(x: values[$0],y: values[$0+1]) } }
        switch self {
        case .select: return [path([2,6,2,2,6,2]),path([10,2,14,2,14,6]),path([14,10,14,14,10,14]),path([6,14,2,14,2,10])]
        case .move: return [path([8,1,8,15]),path([1,8,15,8]),path([5,4,8,1,11,4]),path([5,12,8,15,11,12]),path([4,5,1,8,4,11]),path([12,5,15,8,12,11])]
        case .copy: return [path([5,11,2,11,2,2,11,2,11,5]),path([6,6,14,6,14,14,6,14,6,6])]
        case .fill: return [path([3,5,8,1,14,7,8,13,2,7,3,5]),path([3,7,13,7]),path([3,14,13,14])]
        case .replace: return [path([2,4,14,4,11,1]),path([14,12,2,12,5,15])]
        case .erase: return [path([2,10,9,3,14,8,8,14,6,14,2,10]),path([6,6,11,11]),path([7,14,15,14])]
        case .paste: return [path([5,3,2,3,2,15,14,15,14,3,11,3]),path([5,1,11,1,11,5,5,5,5,1]),path([5,8,11,8]),path([5,11,9,11])]
        case .blocks: return [path([2,4,8,1,14,4,14,12,8,15,2,12,2,4]),path([2,4,8,7,14,4]),path([8,7,8,15])]
        case .objects: return [path([3,15,3,11,6,9,10,9,13,11,13,15]),path([5,2,11,2,11,7,5,7,5,2])]
        case .history: return [path([2,6,2,2]),path([2,6,6,6]),path([3,5,5,2,11,2,14,5,14,11,11,14,5,14,2,11]),path([8,4,8,8,11,10])]
        case .files: return [path([2,4,2,2,7,2,9,4,14,4,14,14,2,14,2,4,14,4])]
        case .stamp: return [path([2,10,6,10,6,3,10,3,10,10,14,10,14,13,2,13,2,10]),path([3,15,13,15])]
        case .inspect: return [path([11,11,15,15]),path([7,4,7,8]),path([7,9,7,10])]
        }
    }

    private var fills: [CGRect] { self == .replace ? [CGRect(x: 3,y: 7,width: 3,height: 2),CGRect(x: 10,y: 7,width: 3,height: 2)] : [] }

    package var image: NSImage {
        let strokes = strokes,fills = fills,circle = self == .inspect
        let image = NSImage(size: NSSize(width: 16,height: 16),flipped: true) { _ in
            NSColor.black.set()
            for points in strokes {
                let path = NSBezierPath()
                path.lineWidth = 1.5; path.lineCapStyle = .square; path.lineJoinStyle = .miter
                path.move(to: points[0]); for point in points.dropFirst() { path.line(to: point) }
                path.stroke()
            }
            for rect in fills { NSBezierPath(rect: rect).fill() }
            if circle {
                let ring = NSBezierPath(ovalIn: CGRect(x: 2,y: 2,width: 10,height: 10)); ring.lineWidth = 1.5; ring.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

package struct ToolLabel: View {
    package let title: String
    package let icon: ToolIcon
    package init(_ title: String,_ icon: ToolIcon) { self.title = title; self.icon = icon }
    package var body: some View {
        Label { Text(title) } icon: { Image(nsImage: icon.image) }.labelStyle(.titleAndIcon)
    }
}
