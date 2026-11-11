import WorldModel
import XCTest

@testable import Shell

@MainActor final class ModelPlaybackTimelineTests: XCTestCase {
    func testSpeedPauseSeekAndTicksPreserveTheDisplayedFrame() {
        let playback = ModelPlayback()
        playback.select(.walk, duration: 2, looping: true, at: 100)
        XCTAssertEqual(playback.time(at: 101), 1)
        playback.setSpeed(0.5, at: 101)
        XCTAssertEqual(playback.time(at: 102), 1.5)
        playback.toggle(at: 102)
        XCTAssertEqual(playback.time(at: 112), 1.5)
        playback.step(1, at: 112)
        XCTAssertEqual(playback.time(at: 113), 1.55, accuracy: 0.00001)
        playback.step(-1, at: 113)
        XCTAssertEqual(playback.time(at: 114), 1.5, accuracy: 0.00001)
        playback.seek(0.3, at: 114)
        XCTAssertEqual(playback.position(at: 115), 0.3)
        XCTAssertTrue(playback.paused)
        playback.toggle(at: 115)
        XCTAssertEqual(playback.time(at: 116), 0.8, accuracy: 0.00001)
    }
    func testOnceFinishesTheCurrentLoopWithoutJumpingAndCanReplay() {
        let playback = ModelPlayback()
        playback.select(.walk, duration: 2, looping: true, at: 100)
        XCTAssertEqual(playback.position(at: 105.3), 1.3, accuracy: 0.00001)
        playback.toggleLoop(at: 105.3)
        XCTAssertEqual(playback.time(at: 105.3), 5.3, accuracy: 0.00001)
        XCTAssertEqual(playback.position(at: 105.3), 1.3, accuracy: 0.00001)
        XCTAssertEqual(playback.time(at: 108), 6)
        XCTAssertEqual(playback.position(at: 108), 2)
        XCTAssertFalse(playback.isPlaying(at: 108))
        playback.toggle(at: 108)
        XCTAssertEqual(playback.position(at: 108), 0)
        XCTAssertTrue(playback.isPlaying(at: 108))
        playback.seek(1, at: 109)
        let saved = playback.historyState
        playback.select(.still, at: 110)
        playback.restoreHistory(saved)
        XCTAssertEqual(playback.clip, .walk)
        XCTAssertEqual(playback.position, 1, accuracy: 0.00001)
        XCTAssertTrue(playback.paused)
    }
}
