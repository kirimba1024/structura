import Assets
import Formats
import TestSupport
import WorldModel
import XCTest

final class AtmosphereTests: XCTestCase {
    func testNewClientAttributesAndDailyTimelinesControlSkyAndLighting() throws {
        let files: [(String, String)] = [
            ("version.json", ##"{"id":"26.3"}"##),
            (
                "data/minecraft/dimension_type/overworld.json",
                ##"{"has_skylight":true,"attributes":{"minecraft:visual/cloud_height":211.5,"minecraft:visual/ambient_light_color":"#0a0a0a"}}"##
            ),
            (
                "data/minecraft/worldgen/biome/plains.json",
                ##"{"has_precipitation":true,"temperature":0.8,"attributes":{"minecraft:visual/sky_color":"#78a7ff","minecraft:visual/fog_color":"#c0d8ff"}}"##
            ),
            (
                "data/minecraft/timeline/day.json",
                ##"{"period_ticks":24000,"tracks":{"minecraft:visual/sky_light_factor":{"modifier":"multiply","keyframes":[{"ticks":6000,"value":1.0},{"ticks":18000,"value":0.24}]},"minecraft:visual/sun_angle":{"ease":{"cubic_bezier":[0.362,0.241,0.638,0.759]},"keyframes":[{"ticks":6000,"value":360.0},{"ticks":6000,"value":0.0}]}}}"##
            ),
        ]
        let archive = try TestResources.archive(files.map { ($0.0, Data($0.1.utf8)) })
        let resources = try AtmosphereResources.load(archive)
        XCTAssertTrue(resources.modernLightmap)
        XCTAssertEqual(resources.dimensions["minecraft:overworld"]?.cloudHeight, 211.5)
        XCTAssertEqual(resources.biomes["minecraft:plains"]?.precipitation, true)
        XCTAssertEqual(try XCTUnwrap(resources.day["sky_light_factor"]?.value(at: 12000)?.x), 0.62, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(resources.day["sun_angle"]?.value(at: 6000)?.x), 0, accuracy: 0.1)
        let day = AtmosphereState(resources: resources, dimension: "minecraft:overworld", biome: "minecraft:plains", time: 6000, world: nil, weather: true)
        let night = AtmosphereState(resources: resources, dimension: "minecraft:overworld", biome: "minecraft:plains", time: 18000, world: nil, weather: true)
        XCTAssertEqual(day.sunAngle, 0, accuracy: 0.01)
        XCTAssertEqual(night.sunAngle, Float.pi, accuracy: 0.01)
        XCTAssertGreaterThan(day.lightmap()[240].x, night.lightmap()[240].x * 3)
        XCTAssertEqual(day.lightmap()[15], night.lightmap()[15])
    }

    func testWeatherOffRestoresEveryWeatherDependentColorAndLightmap() {
        let resources = AtmosphereResources()
        let storm = WorldEnvironment(time: 6000, raining: true, thundering: true)
        let wet = AtmosphereState(resources: resources, dimension: "minecraft:overworld", biome: nil, time: 6000, world: storm, weather: true)
        let off = AtmosphereState(resources: resources, dimension: "minecraft:overworld", biome: nil, time: 6000, world: storm, weather: false)
        let clear = AtmosphereState(resources: resources, dimension: "minecraft:overworld", biome: nil, time: 6000, world: nil, weather: true)
        XCTAssertEqual(off.rain, 0)
        XCTAssertEqual(off.thunder, 0)
        XCTAssertEqual(off.sky, clear.sky)
        XCTAssertEqual(off.fog, clear.fog)
        XCTAssertEqual(off.cloud, clear.cloud)
        XCTAssertEqual(off.lightmap(), clear.lightmap())
        XCTAssertLessThan(wet.sky.x, clear.sky.x)
        XCTAssertLessThan(wet.fogEnd, clear.fogEnd)
        XCTAssertLessThan(wet.lightmap()[240].x, clear.lightmap()[240].x)
        XCTAssertEqual(wet.lightmap()[15], clear.lightmap()[15])
        for dimension in ["minecraft:the_nether", "minecraft:the_end"] {
            let value = AtmosphereState(resources: resources, dimension: dimension, biome: nil, time: 18000, world: storm, weather: true)
            XCTAssertEqual(value.rain, 0)
            XCTAssertEqual(value.stars, 0)
            XCTAssertNil(value.dimension.cloudHeight)
            XCTAssertEqual(value.skyFactor, 0)
        }
    }

    func testModernSavedLightStaysMonotonicAndTorchLightKeepsItsWarmTint() {
        var resources = AtmosphereResources()
        resources.modernLightmap = true
        let state = AtmosphereState(resources: resources, dimension: "minecraft:overworld", biome: nil, time: 18000, world: nil, weather: true)
        let colors = state.lightmap(brightness: 0)
        XCTAssertEqual(colors.count, 256)
        for sky in 0..<16 {
            for block in 0..<15 {
                XCTAssertLessThanOrEqual(colors[sky * 16 + block].x, colors[sky * 16 + block + 1].x)
            }
        }
        for block in 0..<16 {
            for sky in 0..<15 {
                XCTAssertLessThanOrEqual(colors[sky * 16 + block].z, colors[(sky + 1) * 16 + block].z)
            }
        }
        XCTAssertGreaterThan(colors[9].x, colors[9].z)
        XCTAssertGreaterThan(colors[240].x, colors[0].x)
        XCTAssertTrue(colors.allSatisfy { color in (0..<4).allSatisfy { color[$0].isFinite && color[$0] >= 0 && color[$0] <= 1 } })
        XCTAssertEqual(colors[0].x, pow(Float(10.0 / 255), 2.2), accuracy: 0.000001)
        XCTAssertGreaterThan(state.lightmap(brightness: 1)[0].x, colors[0].x)
    }

    func testInstalledLegacyAndModernClientEnvironmentAssetsLoadWithoutDownloads() throws {
        for version in ["1.21.8", "26.3"] {
            let jar = MinecraftClient.jar(version)
            guard FileManager.default.fileExists(atPath: jar.path) else { throw XCTSkip("Optional installed Java client " + version + " is unavailable") }
            let resources = try AtmosphereResources.load(ZipArchive(url: jar))
            XCTAssertTrue(resources.issues.isEmpty, resources.issues.joined(separator: "; "))
            XCTAssertEqual(resources.textures.count, SkyTexture.allCases.count)
            XCTAssertNotNil(resources.biomes["minecraft:plains"])
            XCTAssertEqual(resources.biomes["minecraft:desert"]?.precipitation, false)
            XCTAssertLessThan(try XCTUnwrap(resources.biomes["minecraft:snowy_plains"]?.temperature), 0.15)
            XCTAssertEqual(resources.dimensions["minecraft:the_nether"]?.sky, .nether)
            XCTAssertEqual(resources.dimensions["minecraft:the_end"]?.sky, .end)
            XCTAssertEqual(resources.modernLightmap, version == "26.3")
            if version == "26.3" {
                XCTAssertFalse(resources.day.isEmpty)
                XCTAssertEqual(try XCTUnwrap(resources.day["sky_light_factor"]?.value(at: 6000)?.x), 1, accuracy: 0.001)
                let colors = try BiomeColors.load(ZipArchive(url: jar))
                XCTAssertEqual(colors.entries["minecraft:swamp"]?.water, BiomeColors.packed(0x617b64))
                XCTAssertEqual(colors.entries["minecraft:pale_garden"]?.grass, BiomeColors.packed(0x778272))
            }
        }
    }
}
