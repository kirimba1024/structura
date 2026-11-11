import Assets
import Foundation
import TestSupport
import WorldModel
import XCTest

@testable import Meshing

final class NativeEntityAnimationTests: XCTestCase {
    private struct Capture: Decodable {
        struct Sample: Decodable {
            let kind: String
            let clip: String
            let seconds: Double
            let parts: [String: [Float]]
        }
        let version: String
        let samples: [Sample]
    }

    func testEveryExtractedClipMatchesIndependentJVMKeyframeSamples() throws {
        let capture = try JSONDecoder().decode(
            Capture.self,
            from: Data(
                contentsOf:
                    TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeEntityAnimations.json")))
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        XCTAssertEqual(capture.version, "1.21.1")
        XCTAssertEqual(models.animations.count, 7)
        XCTAssertEqual(models.animations.values.reduce(0) { $0 + $1.count }, 37)
        XCTAssertEqual(capture.samples.count, 185)
        var comparisons = 0
        for sample in capture.samples {
            let definition = try XCTUnwrap(models.animations[sample.kind]?[sample.clip])
            let root = try XCTUnwrap(models.parts[try XCTUnwrap(models.creatures[sample.kind]).layer])
            var parts: [String: [Float]] = [:]
            func visit(_ part: ModelPart, name: String) {
                parts[name.isEmpty ? "root" : name] = part.transform
                for (name, child) in part.children { visit(child, name: name) }
            }
            visit(root, name: "")
            for (name, channels) in definition.bones {
                if sample.parts[name] == nil { continue }
                let rest = try XCTUnwrap(parts[name], "\(sample.kind)/\(sample.clip)/\(name)")
                let expected = try XCTUnwrap(sample.parts[name])
                let track = EntityAnimationTrack(length: definition.length, looping: definition.looping, channels: channels)
                let actual = EntityKeyframes.sample(track, at: sample.seconds, rest: rest)
                for component in 0..<9 {
                    XCTAssertEqual(
                        actual[component], expected[component], accuracy: 0.00015,
                        "\(sample.kind)/\(sample.clip)/\(name) at \(sample.seconds), component \(component)")
                }
                comparisons += 1
            }
        }
        XCTAssertGreaterThan(comparisons, 1000)
    }

    func testCreatureMenusExposeTheirOwnClipsAndKeepUnknownNamespacesStill() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for (kind, expected) in [
            "frog": ["croak", "jump", "tongue", "swim"], "camel": ["sit", "standup", "dash"],
            "warden": ["attack", "sonic_boom", "emerge", "roar"], "bat": ["flying", "resting"],
        ] {
            let data = NBT.compound(["id": .string("minecraft:" + kind)])
            let entity = WorldEntity(id: "minecraft:" + kind, position: .zero, yaw: 0, data: data)
            let available = Set(EntityAnimationClips.available(entity, models: models).map(\.rawValue))
            XCTAssertTrue(Set(expected).isSubset(of: available), kind)
            XCTAssertFalse(available.contains("baby_transform"))
            let unknown = WorldEntity(id: "foreign:" + kind, position: .zero, yaw: 0, data: data)
            XCTAssertEqual(EntityAnimationClips.available(unknown, models: models), [.still])
        }
    }
}
