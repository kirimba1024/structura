import Foundation
import Combine
import CoreGraphics

@MainActor final class MapReadyCache: ObservableObject {
    struct Layer {
        let frame: MapFrame
        let image: CGImage
        var texelSize: Double { Double(frame.geometry?.step ?? 1)/Double(frame.pixelScale) }
        var bytes: Int { frame.pixels.count+image.bytesPerRow*image.height+(frame.depths?.count ?? 0)*4+(frame.known?.count ?? 0)+frame.coverage.count*32 }
    }
    private struct Entry {
        let id = UUID()
        let geometry: MapGeometry
        let dependencies: DocumentDependencies
        var layers: [Layer]
        var bytes: Int { layers.reduce(0) { $0+$1.bytes } }
    }
    @Published private var entries: [Entry] = []
    private let compute = WorkPool(name: "Map image levels",count: 1)
    private let preparation = LatestTask()
    private let byteLimit: Int
    private let countLimit: Int

    init(byteLimit: Int = 32 << 20,countLimit: Int = 12) {
        self.byteLimit = max(1,byteLimit); self.countLimit = max(1,countLimit)
    }

    var statistics: (entries: Int,levels: Int,bytes: Int) {
        (entries.count,entries.reduce(0) { $0+$1.layers.count },entries.reduce(0) { $0+$1.bytes })
    }

    func insert(_ frame: MapFrame,image: CGImage,prepareLevels: Bool = true) {
        guard frame.isComplete,let geometry = frame.geometry,let dependencies = frame.dependencies else { return }
        if let index = entries.firstIndex(where: {
            $0.geometry == geometry && $0.dependencies == dependencies && $0.layers.first?.frame.pixels == frame.pixels
        }) {
            if index != entries.count-1 { entries.append(entries.remove(at: index)) }
            return
        }
        var frame = frame
        frame.entities = []
        frame.icons = [:]
        entries.removeAll { $0.geometry == geometry }
        let entry = Entry(geometry: geometry,dependencies: dependencies,layers: [Layer(frame: frame,image: image)])
        entries.append(entry)
        trim()
        guard prepareLevels,entries.contains(where: { $0.id == entry.id }) else { return }
        let id = entry.id,compute = compute
        preparation.start { [weak self,frame] ticket in
            guard let self,let levels = try? await compute.runCancellable({ check in
                try MapImagePyramid.levels(frame,check: check)
            }),preparation.accepts(ticket),let index = entries.firstIndex(where: { $0.id == id }) else { return }
            entries[index].layers += levels.compactMap { frame in
                PixelImage.rgba(frame.pixels,width: frame.imageWidth,height: frame.imageHeight).map { Layer(frame: frame,image: $0) }
            }
            trim()
        }
    }

    func layers(in region: MapViewRegion,mode: MapMode,plane: Int,pixelsAcross: Double) -> [Layer] {
        let a = region.position(.zero),b = region.position(SIMD2(repeating: 1))
        let h = region.projection.horizontalAxis,v = region.projection.verticalAxis
        let desired = region.span/max(1,pixelsAcross)
        return entries.compactMap { entry -> Layer? in
            let g = entry.geometry
            guard g.projection == region.projection,g.mode == mode,mode == .surface || g.plane == plane,
                  Double(g.high[h]+1) > min(a[h],b[h]),Double(g.low[h]) < max(a[h],b[h]),
                  Double(g.high[v]+1) > min(a[v],b[v]),Double(g.low[v]) < max(a[v],b[v]) else { return nil }
            return entry.layers.last(where: { $0.texelSize <= desired }) ?? entry.layers.first
        }.sorted { $0.texelSize > $1.texelSize }
    }

    func invalidate(using view: DocumentView) {
        preparation.cancel()
        entries.removeAll { $0.dependencies != view.dependencies(in: $0.geometry.bounds) }
    }

    func reset() { preparation.cancel(); entries.removeAll() }
    func waitUntilIdle() async { await preparation.wait() }

    private func trim() {
        while entries.count > countLimit || statistics.bytes > byteLimit { entries.removeFirst() }
    }
}
