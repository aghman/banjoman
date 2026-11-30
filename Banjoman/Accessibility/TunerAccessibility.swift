import SwiftUI

/// ban-if3.4 — the VoiceOver surface of the tuner, expressed as pure string
/// builders so "VoiceOver reads tuner state" is verifiable in unit tests
/// without a running accessibility engine. TunerView renders these.
enum TunerAccessibility {

    /// Tuning zone for a cents deviation, single source of truth for both
    /// the needle color and the spoken status (was hardcoded in StringColumn).
    enum Zone: Equatable {
        case inactive   // no reading mapped to this string
        case inTune     // |cents| < 3
        case near       // |cents| < 10
        case out        // everything else

        static func forCents(_ cents: Double, isActive: Bool) -> Zone {
            guard isActive else { return .inactive }
            let magnitude = abs(cents)
            if magnitude < 3 { return .inTune }
            if magnitude < 10 { return .near }
            return .out
        }

        var spokenStatus: String {
            switch self {
            case .inactive: return "no pitch detected"
            case .inTune: return "in tune"
            case .near: return "nearly in tune"
            case .out: return "out of tune"
            }
        }
    }

    // MARK: - String columns

    /// Element label: identifies the string, its target note and pitch.
    /// e.g. "String 5, G4, target 392 hertz" (+ ", locked" when manual).
    static func stringColumnLabel(for string: BanjoString,
                                  concertA4: Double,
                                  isLocked: Bool) -> String {
        let target = Int(string.adjustedFrequency(a4: concertA4).rounded())
        var label = "String \(string.number), \(string.note)\(string.octave), target \(target) hertz"
        if isLocked { label += ", locked" }
        return label
    }

    /// Element value: current deviation and zone, e.g. "+12 cents, out of tune".
    static func stringColumnValue(cents: Double?, zone: Zone) -> String {
        guard zone != .inactive, let cents else { return Zone.inactive.spokenStatus }
        return "\(centsText(cents)), \(zone.spokenStatus)"
    }

    /// Signed whole-cent reading, e.g. "+12" / "-3".
    static func centsText(_ cents: Double) -> String {
        let v = Int(cents.rounded())
        return "\(v >= 0 ? "+" : "")\(v) cents"
    }

    // MARK: - Toolbar / status

    /// Microphone state dot, e.g. "Microphone listening".
    static func listeningStatus(isListening: Bool, isTonePlaying: Bool) -> String {
        if isTonePlaying { return "Reference tone playing, microphone paused" }
        return isListening ? "Microphone listening" : "Microphone stopped"
    }

    /// Per-string reference-tone button, e.g.
    /// "Stop reference tone, string 4, D3" / "Play reference tone, string 4, D3, 147 hertz".
    static func referenceToneButtonLabel(for string: BanjoString,
                                         frequency: Double,
                                         isPlaying: Bool) -> String {
        if isPlaying {
            return "Stop reference tone, string \(string.number), \(string.note)\(string.octave)"
        }
        return "Play reference tone, string \(string.number), \(string.note)\(string.octave), "
            + "\(Int(frequency.rounded())) hertz"
    }

    /// Concert-pitch slider value, e.g. "440 hertz".
    static func concertPitchValue(_ a4: Double) -> String {
        "\(Int(a4.rounded())) hertz"
    }

    // MARK: - Reduce motion

    /// Needle easing, gated on Reduce Motion: with the preference on, the
    /// needle jumps instead of animating (the cents digits carry the state,
    /// so no information is lost).
    static func needleAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.08)
    }
}
