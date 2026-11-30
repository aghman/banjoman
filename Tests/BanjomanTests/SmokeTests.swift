import XCTest
@testable import Banjoman

/// Scaffold suite: proves the test target is wired before feature suites land.
/// Keep this file dependency-free — every feature bead adds its own suite here.
final class SmokeTests: XCTestCase {

    func testTuningPresetsAreWellFormed() {
        XCTAssertEqual(Tuning.presets.count, 4)
        for tuning in Tuning.presets {
            XCTAssertEqual(tuning.strings.count, 5, "\(tuning.name) must have 5 strings")
            XCTAssertEqual(tuning.strings.map(\.number), [5, 4, 3, 2, 1],
                           "\(tuning.name) strings must run 5th → 1st")
            for string in tuning.strings {
                XCTAssertGreaterThan(string.frequency, 0)
            }
        }
    }

    func testConcertPitchAdjustment() {
        let string = BanjoString(number: 1, note: "D", octave: 4, frequency: 293.7)
        XCTAssertEqual(string.adjustedFrequency(a4: 440), 293.7, accuracy: 0.0001)
        XCTAssertEqual(string.adjustedFrequency(a4: 432), 293.7 * (432.0 / 440.0), accuracy: 0.0001)
    }
}
