import Foundation
import RenderStyle
import WorldModel

package enum WeatherPreview: String, CaseIterable, Codable, Sendable {
    case world = "World"
    case clear = "Clear"
    case rain = "Rain"
    case thunder = "Thunder"

    package var title: String {
        switch self {
        case .world: "World"
        case .clear: "Clear"
        case .rain: "Rain"
        case .thunder: "Thunder"
        }
    }

    package func environment(_ saved: WorldEnvironment?) -> WorldEnvironment? {
        guard self != .world else { return saved }
        return WorldEnvironment(time: saved?.time, raining: self != .clear, thundering: self == .thunder)
    }
}

package struct RenderFlags: OptionSet, Sendable {
    package let rawValue: UInt32
    package static let disableFaceShading = Self(rawValue: RenderDisableFaceShading)
    package static let disableAmbientOcclusion = Self(rawValue: RenderDisableAmbientOcclusion)
    package static let hideCreatures = Self(rawValue: RenderHideCreatures)
    package static let showSurfaceGrid = Self(rawValue: RenderShowSurfaceGrid)
    package init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
}

package struct ViewOptions: Equatable, Codable, Sendable {
    package var faceShading = true
    package var ambientOcclusion = true
    package var animatedTextures = true
    package var fluidFog = true
    package var distanceFog: Bool?
    package var waterFog: Bool?
    package var lavaFog: Bool?
    package var waterFogEnabled: Bool { fluidFog && waterFog != false }
    package var lavaFogEnabled: Bool { fluidFog && lavaFog != false }
    package mutating func setFluidFog(_ enabled: Bool) {
        fluidFog = enabled
        waterFog = enabled
        lavaFog = enabled
    }
    package mutating func setWaterFog(_ enabled: Bool) {
        lavaFog = lavaFogEnabled
        waterFog = enabled
        fluidFog = enabled || lavaFog == true
    }
    package mutating func setLavaFog(_ enabled: Bool) {
        waterFog = waterFogEnabled
        lavaFog = enabled
        fluidFog = enabled || waterFog == true
    }
    package var effectPreviews: Bool?
    package var isWorldLighting: Bool { dayTime != nil || useWorldTime == true }
    package var showsCreatures = true
    package var chunkColumns = false
    package var sectionGrid = false
    package var surfaceGrid = false
    package var dayTime: Int?
    package var useWorldTime: Bool?
    package var weather: Bool?
    package var weatherMode: WeatherPreview?
    package var effectiveWeather: WeatherPreview { weatherMode ?? (weather == false ? .clear : .world) }
    package var clouds: Bool?
    package var savedLighting: Bool?
    package var brightness: Float?

    package var renderFlags: RenderFlags {
        var flags: RenderFlags = []
        if !faceShading { flags.insert(.disableFaceShading) }
        if !ambientOcclusion { flags.insert(.disableAmbientOcclusion) }
        if !showsCreatures { flags.insert(.hideCreatures) }
        if surfaceGrid { flags.insert(.showSurfaceGrid) }
        return flags
    }

    package var shaderFlags: UInt32 {
        renderFlags.rawValue | (savedLighting == true ? RenderSavedLighting : 0) | (dayTime != nil ? RenderDaylightPreview : 0)
    }
    package var daylightLevel: UInt32 {
        dayTime.map { UInt32((DaylightPreview(time: $0).brightness * 255).rounded()) } ?? 255
    }
    package init(
        faceShading: Bool = true, ambientOcclusion: Bool = true, animatedTextures: Bool = true, fluidFog: Bool = true, showsCreatures: Bool = true,
        chunkColumns: Bool = false, sectionGrid: Bool = false, surfaceGrid: Bool = false, dayTime: Int? = nil, useWorldTime: Bool? = nil
    ) {
        self.faceShading = faceShading
        self.ambientOcclusion = ambientOcclusion
        self.animatedTextures = animatedTextures
        self.fluidFog = fluidFog
        self.showsCreatures = showsCreatures
        self.chunkColumns = chunkColumns
        self.sectionGrid = sectionGrid
        self.surfaceGrid = surfaceGrid
        self.dayTime = dayTime
        self.useWorldTime = useWorldTime
    }
}

package struct DaylightPreview: Sendable {
    package let time: Int
    package var brightness: Float { Float(0.08 + 0.92 * daylight) }
    private var daylight: Double { min(1, max(0, cos(Double(time - 6000) * 2 * Double.pi / 24000) * 1.2 + 0.2)) }
    package var sky: SIMD3<Double> { SIMD3(0.008, 0.015, 0.045) * (1 - daylight) + RenderingResources.editorSky * daylight }
    package var clock: String {
        let minutes = ((time + 6000) % 24000) * 60 / 1000
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
    package init(time: Int) { self.time = ((time % 24000) + 24000) % 24000 }
}
