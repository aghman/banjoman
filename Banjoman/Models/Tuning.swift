import Foundation

/// Standard 5-string banjo tunings.
struct Tuning: Identifiable, Codable, Equatable, Hashable {
    var id: String { name }
    let name: String
    let strings: [BanjoString]
    let description: String

    /// Strings ordered from 5th (short drone) to 1st.
    static let openG = Tuning(
        name: "Open G",
        strings: [
            BanjoString(number: 5, note: "G", octave: 4, frequency: 392.0),
            BanjoString(number: 4, note: "D", octave: 3, frequency: 146.8),
            BanjoString(number: 3, note: "G", octave: 3, frequency: 196.0),
            BanjoString(number: 2, note: "B", octave: 3, frequency: 246.9),
            BanjoString(number: 1, note: "D", octave: 4, frequency: 293.7),
        ],
        description: "gDGBD — standard bluegrass"
    )

    static let doubleC = Tuning(
        name: "Double C",
        strings: [
            BanjoString(number: 5, note: "G", octave: 4, frequency: 392.0),
            BanjoString(number: 4, note: "C", octave: 3, frequency: 130.8),
            BanjoString(number: 3, note: "G", octave: 3, frequency: 196.0),
            BanjoString(number: 2, note: "C", octave: 4, frequency: 261.6),
            BanjoString(number: 1, note: "D", octave: 4, frequency: 293.7),
        ],
        description: "gCGCD — clawhammer / old-time"
    )

    static let sawmill = Tuning(
        name: "Sawmill",
        strings: [
            BanjoString(number: 5, note: "G", octave: 4, frequency: 392.0),
            BanjoString(number: 4, note: "D", octave: 3, frequency: 146.8),
            BanjoString(number: 3, note: "G", octave: 3, frequency: 196.0),
            BanjoString(number: 2, note: "C", octave: 4, frequency: 261.6),
            BanjoString(number: 1, note: "D", octave: 4, frequency: 293.7),
        ],
        description: "gD GCD — modal/mountain"
    )

    static let openD = Tuning(
        name: "Open D",
        strings: [
            BanjoString(number: 5, note: "F#", octave: 4, frequency: 370.0),
            BanjoString(number: 4, note: "D", octave: 3, frequency: 146.8),
            BanjoString(number: 3, note: "F#", octave: 3, frequency: 185.0),
            BanjoString(number: 2, note: "A", octave: 3, frequency: 220.0),
            BanjoString(number: 1, note: "D", octave: 4, frequency: 293.7),
        ],
        description: "f#F#AD — Reuben/folk"
    )

    static let presets: [Tuning] = [.openG, .doubleC, .sawmill, .openD]
}

/// A single string in a banjo tuning.
struct BanjoString: Identifiable, Codable, Equatable, Hashable {
    var id: Int { number }
    let number: Int        // 5=short drone, 4..1
    let note: String       // e.g. "G", "D"
    let octave: Int
    let frequency: Double  // Hz at A4=440

    /// Effective frequency adjusted for concert pitch.
    func adjustedFrequency(a4: Double = 440.0) -> Double {
        frequency * (a4 / 440.0)
    }
}

/// Observed pitch reading from the microphone.
struct PitchReading: Equatable {
    let frequency: Double
    let note: String
    let octave: Int
    let cents: Double        // deviation from nearest semitone, -50…+50
    let detectedString: Int? // 5…1, nil if ambiguous
}