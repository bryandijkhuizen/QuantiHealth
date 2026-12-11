import XCTest
@testable import QuantivitaNative

final class MindValenceMapperTests: XCTestCase {
    func testEndpointsMapToMinusOneAndPlusOne() {
        XCTAssertEqual(MindValenceMapper.valence(forScalePosition: 0), -1, accuracy: 0.0001)
        XCTAssertEqual(MindValenceMapper.valence(forScalePosition: 6), 1, accuracy: 0.0001)
    }

    func testNeutralMidpointMapsToZero() {
        XCTAssertEqual(MindValenceMapper.valence(forScalePosition: 3), 0, accuracy: 0.0001)
    }

    func testIsLinearAndSymmetric() {
        let low = MindValenceMapper.valence(forScalePosition: 1)
        let high = MindValenceMapper.valence(forScalePosition: 5)
        XCTAssertEqual(low, -high, accuracy: 0.0001)
    }

    func testOutOfRangePositionsAreClamped() {
        XCTAssertEqual(MindValenceMapper.valence(forScalePosition: -3), -1, accuracy: 0.0001)
        XCTAssertEqual(MindValenceMapper.valence(forScalePosition: 99), 1, accuracy: 0.0001)
    }
}

final class MindSessionRulesTests: XCTestCase {
    func testUnderOneMinuteIsNotSaved() {
        XCTAssertFalse(MindSessionRules.shouldSave(elapsedSeconds: 59))
    }

    func testExactlyOneMinuteIsSaved() {
        XCTAssertTrue(MindSessionRules.shouldSave(elapsedSeconds: 60))
    }

    func testWellOverOneMinuteIsSaved() {
        XCTAssertTrue(MindSessionRules.shouldSave(elapsedSeconds: 300))
    }
}
