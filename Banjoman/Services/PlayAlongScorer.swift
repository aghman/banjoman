import Foundation

/// Compares captured pitch readings against the expected note sequence and
/// produces note-accuracy and timing scores.
///
/// Matching is per note slot: for each expected note, an unused observation that
/// falls inside the note's window and is within `centsTolerance` of its pitch
/// counts as a hit. The *closest* such reading is taken (not merely the first),
/// so a strummed chord or a stray octave does not steal a neighbouring slot.
/// Each observation can satisfy one note only — holding one pitch through a
/// repeated-note roll scores one hit, not the whole roll.
enum PlayAlongScorer {

    /// Scores `observations` against `expected`.
    ///
    /// `observations` may be given in any order; they are sorted here.
    static func score(
        expected: [PlayAlongNote],
        observations: [PlayAlongObservation],
        configuration: PlayAlongScoringConfiguration = PlayAlongScoringConfiguration()
    ) -> PlayAlongScore {
        let notes = expected.sorted {
            $0.start == $1.start ? $0.midiNote < $1.midiNote : $0.start < $1.start
        }
        guard !notes.isEmpty else { return .zero }

        let readings = observations.sorted { $0.time < $1.time }
        var used = Set<Int>()
        var matched = 0
        var timingTotal = 0.0

        for note in notes {
            let windowStart = note.start - configuration.onsetEarly
            let windowEnd = note.start
                + max(note.duration, configuration.minimumNoteDuration)
                + configuration.onsetLate
            let target = note.frequency

            var bestIndex: Int?
            var bestDistance = Double.infinity
            for (readingIndex, reading) in readings.enumerated() where !used.contains(readingIndex) {
                guard reading.time >= windowStart, reading.time <= windowEnd else { continue }
                guard frequencyDistanceInCents(reading.frequency, target)
                        <= configuration.centsTolerance else { continue }
                let distance = abs(reading.time - note.start)
                if distance < bestDistance {
                    bestDistance = distance
                    bestIndex = readingIndex
                }
            }

            guard let hit = bestIndex else { continue }
            used.insert(hit)
            matched += 1
            let offset = readings[hit].time - note.start
            timingTotal += max(0, 1 - abs(offset) / configuration.timingTolerance)
        }

        let noteAccuracy = Double(matched) / Double(notes.count)
        let timingAccuracy = matched > 0 ? timingTotal / Double(matched) : 0
        let overall: Double
        if matched == 0 {
            // Nothing was heard: no blended score can rescue an empty attempt.
            overall = 0
        } else {
            overall = configuration.noteWeight * noteAccuracy
                + (1 - configuration.noteWeight) * timingAccuracy
        }

        return PlayAlongScore(
            totalNotes: notes.count,
            matchedNotes: matched,
            noteAccuracy: noteAccuracy,
            timingAccuracy: timingAccuracy,
            overall: overall)
    }

    /// Absolute distance between two frequencies in cents.
    static func frequencyDistanceInCents(_ frequency: Double, _ reference: Double) -> Double {
        guard frequency > 0, reference > 0 else { return .infinity }
        return abs(1200 * log2(frequency / reference))
    }
}
