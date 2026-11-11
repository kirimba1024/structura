import Foundation
import Streaming

package struct MapDiagnostics: Codable, Sendable {
    package var surface: MapPreparationMetrics?
    package var north: MapPreparationMetrics?
    package var east: MapPreparationMetrics?
    package var expanded: MapPreparationMetrics?
    package var history: MapHistoryMetrics?
    package var retainedSources = 0
    package var retainedSourceBytes = 0
    package var volumeDecodes = 0
    package var volumeEntries = 0
    package var volumeBytes = 0
    package var volumeHits = 0
    package init(
        surface: MapPreparationMetrics? = nil, north: MapPreparationMetrics? = nil, east: MapPreparationMetrics? = nil, expanded: MapPreparationMetrics? = nil,
        history: MapHistoryMetrics? = nil, retainedSources: Int = 0, retainedSourceBytes: Int = 0, volumeDecodes: Int = 0, volumeEntries: Int = 0,
        volumeBytes: Int = 0, volumeHits: Int = 0
    ) {
        self.surface = surface
        self.north = north
        self.east = east
        self.expanded = expanded
        self.history = history
        self.retainedSources = retainedSources
        self.retainedSourceBytes = retainedSourceBytes
        self.volumeDecodes = volumeDecodes
        self.volumeEntries = volumeEntries
        self.volumeBytes = volumeBytes
        self.volumeHits = volumeHits
    }
}
