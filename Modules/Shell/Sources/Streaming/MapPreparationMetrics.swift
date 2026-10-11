import Foundation

struct MapPreparationMetrics: Codable,Sendable {
    var requests = 0
    var published = 0
    var discarded = 0
    var active = 0
    var lastMilliseconds: Double? = nil
    var sourceMilliseconds: Double? = nil
    var rasterMilliseconds: Double? = nil
    var knownPixels = 0
    var totalPixels = 0
    var loadedColumns = 0
    var requestedColumns = 0
    var plane: Int? = nil
    var mode: String? = nil
    var rasterCache: MapRasterMetrics? = nil
}

struct MapRasterMetrics: Codable,Sendable {
    let builds: Int
    let hits: Int
    let entries: Int
    let bytes: Int
    let reusedProducts: Int
    let reusedTexturePixels: Int
    let rayMilliseconds: Double
    let textureMilliseconds: Double
}

struct MapHistoryMetrics: Codable,Sendable {
    let columns: Int
    let bytes: Int
    let revision: UInt64
    let missingColumns: Int
    var missingKnownColumns = 0
    let source: MapSurfaceSourceMetrics
    var raster: MapHistoryCacheMetrics? = nil
    var retained: MapSurfaceRetentionMetrics? = nil
}

struct MapSurfaceRetentionMetrics: Codable,Sendable {
    let entries: Int
    let bytes: Int
    let hits: Int
    let evictions: Int
}

struct MapHistoryCacheMetrics: Codable,Sendable {
    let builds: Int
    let hits: Int
    let entries: Int
    let bytes: Int
    let evictions: Int
}
