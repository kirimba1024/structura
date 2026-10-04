import Foundation

struct MapOverviewSnapshot: Codable {
    struct Image: Codable {
        let bounds: BlockSelection
        let projection: MapProjection
        let step: Int
        let pixels: Data
        let depths: [Int32]?
        var known: Data? = nil
    }
    let images: [Image]

    static func read(_ disk: TerrainDiskCache,key: Data,total: Int) throws -> [MapFrame]? {
        guard let data = try disk.read(key) else { return nil }
        let snapshot = try PropertyListDecoder().decode(Self.self,from: data)
        guard snapshot.images.count == 1,snapshot.images.first?.projection == .top else { return nil }
        var frames: [MapFrame] = []
        for image in snapshot.images {
            let low = image.bounds.lower,high = image.bounds.upper
            guard low.x >= -30_000_000,high.x <= 30_000_015,low.z >= -30_000_000,high.z <= 30_000_015,
                  low.y >= -2048,high.y < 2048,low.x <= high.x,low.y <= high.y,low.z <= high.z else { return nil }
            let dimensions = image.bounds.dimensions
            guard image.step > 0,image.step <= 1 << 20,(0..<3).allSatisfy({ dimensions[$0] > 0 && dimensions[$0] <= 60_000_016 }) else { return nil }
            let geometry = MapGeometry(bounds: image.bounds,projection: image.projection,mode: .surface,plane: 0,step: image.step)
            guard geometry.width <= 1024,geometry.height <= 1024,image.pixels.count == geometry.width*geometry.height*4,
                  image.depths == nil || image.depths?.count == geometry.width*geometry.height,
                  image.known == nil || image.known?.count == geometry.width*geometry.height else { return nil }
            let known = image.known
            frames.append(MapFrame(origin: image.bounds.lower.column,width: geometry.width,pixels: image.pixels,loaded: total,total: total,geometry: geometry,depths: image.depths,isApproximate: true,known: known,
                coverage: known.map { MapCoverage.rectangles($0,width: geometry.width,height: geometry.height) } ?? []))
        }
        return frames
    }

    static func write(_ frames: [MapFrame],to disk: TerrainDiskCache,key: Data) throws {
        let images = frames.compactMap { frame in frame.geometry.map { Image(bounds: $0.bounds,projection: $0.projection,step: $0.step,pixels: frame.pixels,depths: frame.depths,known: frame.known) } }
        let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
        _ = try disk.write(encoder.encode(Self(images: images)),key: key)
    }
}
