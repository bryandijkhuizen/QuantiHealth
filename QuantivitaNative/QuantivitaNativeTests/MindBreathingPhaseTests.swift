import XCTest
@testable import QuantivitaNative

final class MindBreathingPhaseTests: XCTestCase {
    func testStartsInInhaleWithFullCountdown() {
        let state = MindBreathingCalculator.state(atElapsed: 0)
        XCTAssertEqual(state.phase, .inhale)
        XCTAssertEqual(state.secondsRemainingInPhase, 4)
        XCTAssertEqual(state.completedBreaths, 0)
    }

    func testInhaleEndsExactlyAtFourSeconds() {
        XCTAssertEqual(MindBreathingCalculator.state(atElapsed: 3.9).phase, .inhale)
        XCTAssertEqual(MindBreathingCalculator.state(atElapsed: 4.0).phase, .hold)
    }

    func testHoldEndsExactlyAtEightSeconds() {
        XCTAssertEqual(MindBreathingCalculator.state(atElapsed: 7.9).phase, .hold)
        XCTAssertEqual(MindBreathingCalculator.state(atElapsed: 8.0).phase, .exhale)
    }

    func testFullCycleIsFourteenSecondsThenWrapsToInhale() {
        XCTAssertEqual(MindBreathingCalculator.state(atElapsed: 13.9).phase, .exhale)
        let wrapped = MindBreathingCalculator.state(atElapsed: 14.0)
        XCTAssertEqual(wrapped.phase, .inhale)
        XCTAssertEqual(wrapped.completedBreaths, 1)
    }

    func testCompletedBreathsCountsFullCyclesOnly() {
        XCTAssertEqual(MindBreathingCalculator.state(atElapsed: 27.9).completedBreaths, 1)
        XCTAssertEqual(MindBreathingCalculator.state(atElapsed: 28.0).completedBreaths, 2)
    }

    func testNegativeElapsedIsClampedToSessionStart() {
        let state = MindBreathingCalculator.state(atElapsed: -5)
        XCTAssertEqual(state.phase, .inhale)
        XCTAssertEqual(state.completedBreaths, 0)
    }

    func testPhaseProgressGoesFromZeroToOneAcrossInhale() {
        XCTAssertEqual(MindBreathingCalculator.state(atElapsed: 0).phaseProgress, 0, accuracy: 0.001)
        XCTAssertEqual(MindBreathingCalculator.state(atElapsed: 2).phaseProgress, 0.5, accuracy: 0.001)
    }

    func testCrossedPhaseBoundaryDetectsAnInhaleToHoldTransition() {
        XCTAssertTrue(MindBreathingCalculator.crossedPhaseBoundary(from: 3.9, to: 4.1))
        XCTAssertFalse(MindBreathingCalculator.crossedPhaseBoundary(from: 4.1, to: 4.2))
    }

    func testCrossedPhaseBoundaryDetectsTheCycleWrapBackToInhale() {
        // Both sides land in "inhale" by label, but it's a different cycle — must still count
        // as a boundary so the haptic/VoiceOver announcement fires for the new breath.
        XCTAssertTrue(MindBreathingCalculator.crossedPhaseBoundary(from: 13.9, to: 14.1))
    }

    func testCrossedPhaseBoundaryIsFalseWhenTimeDidNotAdvance() {
        XCTAssertFalse(MindBreathingCalculator.crossedPhaseBoundary(from: 5.0, to: 5.0))
        XCTAssertFalse(MindBreathingCalculator.crossedPhaseBoundary(from: 5.0, to: 4.0))
    }
}
