import Streaming
import Foundation

struct MapDiagnostics: Codable,Sendable {
    var surface: MapPreparationMetrics?
    var north: MapPreparationMetrics?
    var east: MapPreparationMetrics?
    var expanded: MapPreparationMetrics?
    var history: MapHistoryMetrics?
    var retainedSources = 0
    var retainedSourceBytes = 0
    var volumeDecodes = 0
    var volumeEntries = 0
    var volumeBytes = 0
    var volumeHits = 0
}
