import Foundation

/// Pure tap-tempo estimator for the metronome UI (ban-959.2).
///
/// Feed it successive tap timestamps and it estimates BPM from the median of
/// the most recent inter-tap gaps. A median (not a mean) means one sloppy
/// tap in an otherwise steady sequence barely moves the result, and a steady
/// sequence estimates the exact rate — well inside the bead's ±2 BPM bar.
///
/// All time values are seconds on any monotonic reference; only differences
/// matter. No audio, no clocks, no UI.
struct TapTempo {
    /// Number of recent gaps considered.
    static let maxIntervals = 4
    /// A gap shorter than this (faster than the 300 BPM ceiling) is a flam or
    /// accidental double hit: discard it without disturbing the sequence.
    static let minGap: TimeInterval = 60.0 / 300.0
    /// A gap longer than this (slower than the 20 BPM floor with margin) means
    /// the player stopped; the sequence restarts at the current tap.
    static let maxGap: TimeInterval = 3.5

    /// Accepted inter-tap gaps, oldest first, capped at `maxIntervals`.
    private(set) var intervals: [TimeInterval] = []
    private(set) var lastTapTime: TimeInterval?
    /// Estimate after the most recent accepted tap, nil if none is available.
    private(set) var estimate: Double?

    mutating func reset() {
        intervals = []
        lastTapTime = nil
        estimate = nil
    }

    /// Records a tap at `time` and returns the current BPM estimate, or nil
    /// when the sequence has not produced one (first tap, or a stale gap).
    mutating func tap(at time: TimeInterval) -> Double? {
        guard time.isFinite else {
            reset()
            return nil
        }
        guard let previous = lastTapTime else {
            lastTapTime = time
            estimate = nil
            return nil
        }
        let gap = time - previous
        if gap < Self.minGap {
            // Stray double hit: ignore entirely — keep the grid anchored to
            // the previous accepted tap so the next real gap stays clean.
            return estimate
        }
        if gap > Self.maxGap {
            // The player paused. A huge gap is not a tempo; start fresh.
            intervals = []
            lastTapTime = time
            estimate = nil
            return nil
        }
        intervals.append(gap)
        if intervals.count > Self.maxIntervals {
            intervals.removeFirst(intervals.count - Self.maxIntervals)
        }
        lastTapTime = time
        estimate = Self.bpm(medianOf: intervals)
        return estimate
    }

    private static func bpm(medianOf gaps: [TimeInterval]) -> Double? {
        guard !gaps.isEmpty else { return nil }
        let sorted = gaps.sorted()
        let mid = sorted.count / 2
        let median = sorted.count.isMultiple(of: 2)
            ? (sorted[mid - 1] + sorted[mid]) / 2.0
            : sorted[mid]
        guard median > 0, median.isFinite else { return nil }
        return MetronomeTiming.clamp(60.0 / median)
    }
}
