import XCTest
import SwiftUI
@testable import Banjoman

/// ban-if3.4 — accessibility & keyboard pass.
///
/// Covers the testable surface of the pass:
///   1. Cmd+1…5 module navigation table (every module, unique key, sidebar order)
///   2. Palette contrast audit (WCAG 2.1 math + every declared pair at AA)
///   3. VoiceOver strings for the tuner (zones, column label/value, status,
///      reference-tone buttons) — "VoiceOver reads tuner state"
///   4. Reduce-motion gating of the needle animation
final class AccessibilityTests: XCTestCase {

    // MARK: - 1. Keyboard navigation reaches every module

    func testModuleShortcutsCoverEveryModuleInSidebarOrder() {
        let ordered = BanjomanApp.Module.navigationOrder
        XCTAssertEqual(Set(ordered).count, ordered.count, "each module exactly once")
        XCTAssertEqual(Set(ordered), Set(BanjomanApp.Module.allCases),
                       "every sidebar module must have a Go To command")

        // Cmd+1…5 in sidebar order.
        XCTAssertEqual(ordered.map { String($0.navigationKey) }, ["1", "2", "3", "4", "5"])
        XCTAssertEqual(BanjomanApp.Module.dashboard.navigationKey, "1")
        XCTAssertEqual(BanjomanApp.Module.tuner.navigationKey, "2")
        XCTAssertEqual(BanjomanApp.Module.library.navigationKey, "3")
        XCTAssertEqual(BanjomanApp.Module.lessons.navigationKey, "4")
        XCTAssertEqual(BanjomanApp.Module.metronome.navigationKey, "5")

        // Menu titles must match the sidebar labels.
        XCTAssertEqual(ordered.map(\.menuTitle),
                       ["Dashboard", "Tuner", "Library", "Lessons", "Metronome"])
    }

    // MARK: - 2. Contrast check on the palette

    func testContrastMathSanity() {
        XCTAssertEqual(AppPalette.contrastRatio(foreground: "FFFFFF", background: "000000"),
                       21.0, accuracy: 0.001)
        XCTAssertEqual(AppPalette.contrastRatio(foreground: "1E1E1E", background: "1E1E1E"),
                       1.0, accuracy: 0.001)
        XCTAssertNil(AppPalette.rgb(hex: "nope"))
        // #9A9A9A → (154,154,154)
        let c = AppPalette.rgb(hex: "#9A9A9A")
        XCTAssertNotNil(c)
        XCTAssertEqual(c!.r, 154.0 / 255.0, accuracy: 0.001)
    }

    func testDeclaredContrastValues() {
        // Values the audit was run against — guards the palette itself
        // (and this test's expectations) from silent drift.
        XCTAssertEqual(AppPalette.contrastRatio(foreground: AppPalette.text,
                                               background: AppPalette.background), 13.36, accuracy: 0.05)
        XCTAssertEqual(AppPalette.contrastRatio(foreground: AppPalette.textDim,
                                               background: AppPalette.panel), 5.10, accuracy: 0.05)
        XCTAssertEqual(AppPalette.contrastRatio(foreground: AppPalette.accent,
                                               background: AppPalette.background), 8.23, accuracy: 0.05)
        XCTAssertEqual(AppPalette.contrastRatio(foreground: AppPalette.out,
                                               background: AppPalette.background), 4.53, accuracy: 0.05)
        XCTAssertEqual(AppPalette.contrastRatio(foreground: AppPalette.out,
                                               background: AppPalette.panel), 3.90, accuracy: 0.05)
    }

    func testAllPalettePairsMeetTheirWCAGMinimum() {
        XCTAssertFalse(AppPalette.auditedPairs.isEmpty)
        XCTAssertEqual(AppPalette.contrastFailures(), [],
                       "every declared text/graphic pair must pass WCAG AA")
    }

    // MARK: - 3. VoiceOver reads tuner state

    func testZoneClassificationMatchesNeedleThresholds() {
        typealias Zone = TunerAccessibility.Zone
        XCTAssertEqual(Zone.forCents(0, isActive: false), .inactive)
        XCTAssertEqual(Zone.forCents(2.9, isActive: true), .inTune)
        XCTAssertEqual(Zone.forCents(-2.9, isActive: true), .inTune)
        XCTAssertEqual(Zone.forCents(3.0, isActive: true), .near)   // boundary flips
        XCTAssertEqual(Zone.forCents(-9.9, isActive: true), .near)
        XCTAssertEqual(Zone.forCents(10.0, isActive: true), .out)
        XCTAssertEqual(Zone.forCents(-450, isActive: true), .out)
    }

    func testColumnLabelIdentifiesStringNoteAndTarget() {
        let g3 = BanjoString(number: 3, note: "G", octave: 3, frequency: 196.0)
        XCTAssertEqual(TunerAccessibility.stringColumnLabel(for: g3, concertA4: 440, isLocked: false),
                       "String 3, G3, target 196 hertz")
        XCTAssertEqual(TunerAccessibility.stringColumnLabel(for: g3, concertA4: 440, isLocked: true),
                       "String 3, G3, target 196 hertz, locked")
        // Target follows the A4 slider: 196 × 432/440 → 192.4 → "192".
        XCTAssertEqual(TunerAccessibility.stringColumnLabel(for: g3, concertA4: 432, isLocked: false),
                       "String 3, G3, target 192 hertz")
    }

    func testColumnValueSpeaksCentsAndZone() {
        typealias Zone = TunerAccessibility.Zone
        XCTAssertEqual(TunerAccessibility.stringColumnValue(cents: nil, zone: .inactive),
                       "no pitch detected")
        XCTAssertEqual(TunerAccessibility.stringColumnValue(cents: -1.2, zone: .inTune),
                       "-1 cents, in tune")
        XCTAssertEqual(TunerAccessibility.stringColumnValue(cents: 7.4, zone: .near),
                       "+7 cents, nearly in tune")
        XCTAssertEqual(TunerAccessibility.stringColumnValue(cents: 38.6, zone: .out),
                       "+39 cents, out of tune")
    }

    func testCentsTextIsSignedAndWhole() {
        XCTAssertEqual(TunerAccessibility.centsText(0.2), "+0 cents")
        XCTAssertEqual(TunerAccessibility.centsText(-12.4), "-12 cents")
        XCTAssertEqual(TunerAccessibility.centsText(14.6), "+15 cents")
    }

    func testListeningStatusCoversAllThreeStates() {
        XCTAssertEqual(TunerAccessibility.listeningStatus(isListening: true, isTonePlaying: false),
                       "Microphone listening")
        XCTAssertEqual(TunerAccessibility.listeningStatus(isListening: false, isTonePlaying: true),
                       "Reference tone playing, microphone paused")
        XCTAssertEqual(TunerAccessibility.listeningStatus(isListening: false, isTonePlaying: false),
                       "Microphone stopped")
    }

    func testReferenceToneButtonLabels() {
        let d4 = BanjoString(number: 1, note: "D", octave: 4, frequency: 293.7)
        let hz = ReferenceToneGenerator.toneFrequency(for: d4, a4: 440)
        XCTAssertEqual(TunerAccessibility.referenceToneButtonLabel(for: d4, frequency: hz, isPlaying: false),
                       "Play reference tone, string 1, D4, 294 hertz")
        XCTAssertEqual(TunerAccessibility.referenceToneButtonLabel(for: d4, frequency: hz, isPlaying: true),
                       "Stop reference tone, string 1, D4")
        XCTAssertEqual(TunerAccessibility.concertPitchValue(443.6), "444 hertz")
    }

    // MARK: - 4. Reduce motion gates the needle animation

    func testNeedleAnimationDisabledUnderReduceMotion() {
        XCTAssertNil(TunerAccessibility.needleAnimation(reduceMotion: true),
                     "Reduce Motion must suppress the needle easing entirely")
        XCTAssertNotNil(TunerAccessibility.needleAnimation(reduceMotion: false),
                        "default behaviour keeps the 0.08 s ease-out")
    }

    // MARK: - 5. Transport seek read-out format

    func testSeekValueTimeFormat() {
        // Backs the "X of Y" VoiceOver value on the transport seek bar.
        XCTAssertEqual(PlaybackControlsView.formatTime(0), "0:00")
        XCTAssertEqual(PlaybackControlsView.formatTime(63), "1:03")
        XCTAssertEqual(PlaybackControlsView.formatTime(600), "10:00")
    }
}
