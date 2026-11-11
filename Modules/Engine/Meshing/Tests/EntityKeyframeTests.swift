import Foundation
import WorldModel
import XCTest

@testable import Meshing

final class EntityKeyframeTests: XCTestCase {
    func testLinearChannelsClampAndLoopAtNativeMillisecondPrecision() {
        let channel = EntityAnimationDefinition.Channel(
            target: 0,
            frames: [
                .init(time: 0, value: [0, 2, -3]), .init(time: 1, value: [8, 6, 1]),
            ])
        let rest: [Float] = [2, 3, 4, 0, 0, 0, 1, 1, 1]
        let once = EntityAnimationTrack(length: 1, looping: false, channels: [channel])
        let loop = EntityAnimationTrack(length: 1, looping: true, channels: [channel])
        XCTAssertEqual(EntityKeyframes.sample(once, at: 0.5009, rest: rest), [6, 7, 3, 0, 0, 0, 1, 1, 1])
        XCTAssertEqual(EntityKeyframes.sample(once, at: 10, rest: rest), [10, 9, 5, 0, 0, 0, 1, 1, 1])
        XCTAssertEqual(EntityKeyframes.sample(loop, at: 1.5, rest: rest), EntityKeyframes.sample(once, at: 0.5, rest: rest))
        XCTAssertEqual(EntityKeyframes.sample(once, at: .nan, rest: rest), rest)
    }

    func testCatmullRomUsesTheDestinationKeyframeAndClampedNeighbours() {
        let channel = EntityAnimationDefinition.Channel(
            target: 1,
            frames: [
                .init(time: 0, value: [0, 0, 0]), .init(time: 1, value: [2, 0, 0], interpolation: 1),
                .init(time: 2, value: [1, 0, 0], interpolation: 1), .init(time: 3, value: [5, 0, 0], interpolation: 1),
            ])
        XCTAssertEqual(EntityKeyframes.sample(channel, at: -1).x, 0)
        XCTAssertEqual(EntityKeyframes.sample(channel, at: 0.5).x, 1.0625)
        XCTAssertEqual(EntityKeyframes.sample(channel, at: 1.5).x, 1.375)
        XCTAssertEqual(EntityKeyframes.sample(channel, at: 2).x, 1)
        XCTAssertEqual(EntityKeyframes.sample(channel, at: 4).x, 5)
    }

    func testZeroLengthPoseAndScaleDeltasRemainFinite() {
        let rest: [Float] = [0, 0, 0, 0, 0, 0, 1, 1, 1]
        let channel = EntityAnimationDefinition.Channel(target: 2, frames: [.init(time: 0, value: [0.5, -1, 2])])
        let track = EntityAnimationTrack(length: 0, looping: true, channels: [channel])
        XCTAssertTrue(track.valid)
        XCTAssertEqual(EntityKeyframes.sample(track, at: 100, rest: rest), [0, 0, 0, 0, 0, 0, 1.5, 0, 3])
        XCTAssertFalse(EntityAnimationDefinition.Channel(target: 3, frames: channel.frames).valid)
        XCTAssertFalse(EntityAnimationDefinition.Channel(target: 0, frames: [.init(time: 0, value: [.infinity, 0, 0])]).valid)
    }
}
