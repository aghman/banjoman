import Foundation

/// One note the learner is asked to play during a play-along run.
///
/// Times are seconds from the start of the run. `midiNote` is the sounding
/// pitch (60 = C4), so the expected frequency is derived, not stored.
struct PlayAlongNote: Sendable, Equatable {
    var midiNote: Int
    var start: TimeInterval
    var duration: TimeInterval

    init(midiNote: Int, start: TimeInterval, duration: TimeInterval = 0.25) {
        self.midiNote = midiNote
        self.start = start
        self.duration = duration
    }

    /// Equal-tempered frequency of this note, A4 = 440 Hz.
    var frequency: Double {
        Self.frequency(forMIDINote: midiNote)
    }

    static func frequency(forMIDINote midiNote: Int) -> Double {
        440 * pow(2, (Double(midiNote) - 69) / 12)
    }

    /// Nearest MIDI note number (unrounded fractional position) for a frequency.
    static func midiPosition(forFrequency frequency: Double) -> Double {
        69 + 12 * log2(frequency / 440)
    }
}

/// A single pitch reading captured from the microphone during a run.
struct PlayAlongObservation: Sendable, Equatable {
    /// Seconds since the run started.
    var time: TimeInterval
    var frequency: Double

    init(time: TimeInterval, frequency: Double) {
        self.time = time
        self.frequency = frequency
    }
}

/// Knobs that decide what counts as the right note and how generously timing is
/// graded. Defaults are deliberately forgiving: a beginner on a banjo is not a
/// sequencer, and the MVP only needs to separate "played it" from "did not".
struct PlayAlongScoringConfiguration: Sendable, Equatable {
    /// A reading within this many cents of the expected pitch is that note.
    var centsTolerance: Double
    /// How early a note may sound and still belong to its slot.
    var onsetEarly: TimeInterval
    /// How late a note may start (past its notated end) and still count.
    var onsetLate: TimeInterval
    /// Short notated notes still get at least this long a listening window.
    var minimumNoteDuration: TimeInterval
    /// Deviation at which timing credit reaches zero; closer is linear credit.
    var timingTolerance: TimeInterval
    /// Share of the overall score that note accuracy carries (timing takes the rest).
    var noteWeight: Double
    /// Overall score at which an attempt passes and marks the exercise complete.
    var passThreshold: Double

    init(
        centsTolerance: Double = 50,
        onsetEarly: TimeInterval = 0.12,
        onsetLate: TimeInterval = 0.18,
        minimumNoteDuration: TimeInterval = 0.15,
        timingTolerance: TimeInterval = 0.25,
        noteWeight: Double = 0.7,
        passThreshold: Double = 0.8
    ) {
        self.centsTolerance = centsTolerance
        self.onsetEarly = onsetEarly
        self.onsetLate = onsetLate
        self.minimumNoteDuration = minimumNoteDuration
        self.timingTolerance = timingTolerance
        self.noteWeight = min(max(noteWeight, 0), 1)
        self.passThreshold = min(max(passThreshold, 0), 1)
    }
}

/// The outcome of one play-along attempt.
///
/// All fractions are 0…1. `overall` is the weighted blend of `noteAccuracy` and
/// `timingAccuracy`; with no notes matched it is exactly 0, which is what makes
/// a silent run score near zero rather than merely low.
struct PlayAlongScore: Sendable, Equatable {
    var totalNotes: Int
    var matchedNotes: Int
    var noteAccuracy: Double
    var timingAccuracy: Double
    var overall: Double

    static let zero = PlayAlongScore(
        totalNotes: 0, matchedNotes: 0, noteAccuracy: 0, timingAccuracy: 0, overall: 0)

    /// True when nothing at all was played (the silence case).
    var isEmpty: Bool { matchedNotes == 0 }

    /// Percentage form for display, e.g. 87.
    var overallPercent: Int { Int((overall * 100).rounded()) }
    var noteAccuracyPercent: Int { Int((noteAccuracy * 100).rounded()) }
    var timingAccuracyPercent: Int { Int((timingAccuracy * 100).rounded()) }

    func isPassing(threshold: Double = PlayAlongScoringConfiguration().passThreshold) -> Bool {
        overall >= threshold
    }
}
