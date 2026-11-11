import Foundation

package struct MapPreparationMetrics: Codable, Sendable {
    package var requests = 0
    package var published = 0
    package var discarded = 0
    package var active = 0
    package var lastMilliseconds: Double? = nil
    package var sourceMilliseconds: Double? = nil
    package var rasterMilliseconds: Double? = nil
    package var knownPixels = 0
    package var totalPixels = 0
    package var loadedColumns = 0
    package var requestedColumns = 0
    package var plane: Int? = nil
    package var mode: String? = nil
    package var rasterCache: MapRasterMetrics? = nil
    package init(
        requests: Int = 0, published: Int = 0, discarded: Int = 0, active: Int = 0, lastMilliseconds: Double? = nil, sourceMilliseconds: Double? = nil,
        rasterMilliseconds: Double? = nil, knownPixels: Int = 0, totalPixels: Int = 0, loadedColumns: Int = 0, requestedColumns: Int = 0, plane: Int? = nil,
        mode: String? = nil, rasterCache: MapRasterMetrics? = nil
    ) {
        self.requests = requests
        self.published = published
        self.discarded = discarded
        self.active = active
        self.lastMilliseconds = lastMilliseconds
        self.sourceMilliseconds = sourceMilliseconds
        self.rasterMilliseconds = rasterMilliseconds
        self.knownPixels = knownPixels
        self.totalPixels = totalPixels
        self.loadedColumns = loadedColumns
        self.requestedColumns = requestedColumns
        self.plane = plane
        self.mode = mode
        self.rasterCache = rasterCache
    }
}

package struct MapRasterMetrics: Codable, Sendable {
    package let builds: Int
    package let hits: Int
    package let entries: Int
    package let bytes: Int
    package let reusedProducts: Int
    package let reusedTexturePixels: Int
    package let rayMilliseconds: Double
    package let textureMilliseconds: Double
    package init(
        builds: Int, hits: Int, entries: Int, bytes: Int, reusedProducts: Int, reusedTexturePixels: Int, rayMilliseconds: Double, textureMilliseconds: Double
    ) {
        self.builds = builds
        self.hits = hits
        self.entries = entries
        self.bytes = bytes
        self.reusedProducts = reusedProducts
        self.reusedTexturePixels = reusedTexturePixels
        self.rayMilliseconds = rayMilliseconds
        self.textureMilliseconds = textureMilliseconds
    }
}

package struct MapHistoryMetrics: Codable, Sendable {
    package let columns: Int
    package let bytes: Int
    package let revision: UInt64
    package let missingColumns: Int
    package var missingKnownColumns = 0
    package let source: MapSurfaceSourceMetrics
    package var raster: MapHistoryCacheMetrics? = nil
    package var retained: MapSurfaceRetentionMetrics? = nil
    package init(
        columns: Int, bytes: Int, revision: UInt64, missingColumns: Int, missingKnownColumns: Int = 0, source: MapSurfaceSourceMetrics,
        raster: MapHistoryCacheMetrics? = nil, retained: MapSurfaceRetentionMetrics? = nil
    ) {
        self.columns = columns
        self.bytes = bytes
        self.revision = revision
        self.missingColumns = missingColumns
        self.missingKnownColumns = missingKnownColumns
        self.source = source
        self.raster = raster
        self.retained = retained
    }
}

package struct MapSurfaceRetentionMetrics: Codable, Sendable {
    package let entries: Int
    package let bytes: Int
    package let hits: Int
    package let evictions: Int
    package init(entries: Int, bytes: Int, hits: Int, evictions: Int) {
        self.entries = entries
        self.bytes = bytes
        self.hits = hits
        self.evictions = evictions
    }
}

package struct MapHistoryCacheMetrics: Codable, Sendable {
    package let builds: Int
    package let hits: Int
    package let entries: Int
    package let bytes: Int
    package let evictions: Int
    package init(builds: Int, hits: Int, entries: Int, bytes: Int, evictions: Int) {
        self.builds = builds
        self.hits = hits
        self.entries = entries
        self.bytes = bytes
        self.evictions = evictions
    }
}
