import Foundation

/// A metronome time signature, limited to the range the app exposes: 2–6 beats
/// over a quarter or eighth note (2/4 … 6/8).
///
/// The denominator defines the notated beat: at 120 BPM a 4/4 beat lasts 0.5 s
/// and a 6/8 beat (one eighth note) also lasts 0.5 s. The numerator defines how
/// many beats make a bar, and therefore where the accent lands.
public struct MetronomeTimeSignature: Hashable, Codable, Sendable {
    public static let beatsRange: ClosedRange<Int> = 2...6
    public static let supportedBeatUnits: Set<Int> = [4, 8]

    public let beats: Int
    public let beatUnit: Int

    /// Fails for unsupported signatures (e.g. 7/8, 3/2, 1/4).
    public init?(beats: Int, beatUnit: Int) {
        guard Self.beatsRange.contains(beats),
              Self.supportedBeatUnits.contains(beatUnit) else { return nil }
        self.beats = beats
        self.beatUnit = beatUnit
    }

    public static let twoFour = MetronomeTimeSignature(beats: 2, beatUnit: 4)!
    public static let threeFour = MetronomeTimeSignature(beats: 3, beatUnit: 4)!
    public static let fourFour = MetronomeTimeSignature(beats: 4, beatUnit: 4)!
    public static let fiveFour = MetronomeTimeSignature(beats: 5, beatUnit: 4)!
    public static let sixEight = MetronomeTimeSignature(beats: 6, beatUnit: 8)!

    public static let presets: [MetronomeTimeSignature] = [
        .twoFour, .threeFour, .fourFour, .fiveFour, .sixEight,
    ]

    public var displayName: String { "\(beats)/\(beatUnit)" }
}

/// How many clicks land inside one notated beat.
public enum MetronomeSubdivision: Int, CaseIterable, Codable, Sendable {
    case quarter = 1
    case eighth = 2
    case triplet = 3
    case sixteenth = 4

    /// Clicks per notated beat (quarter = 1, eighth-note subdivision = 2, …).
    public var clicksPerBeat: Int { rawValue }

    public var displayName: String {
        switch self {
        case .quarter: return "Quarter"
        case .eighth: return "Eighth"
        case .triplet: return "Triplet"
        case .sixteenth: return "Sixteenth"
        }
    }
}

/// Where a click sits musically. All counts are 1-based for display.
public struct MetronomePosition: Equatable, Sendable {
    /// 0-based index of the click since the metronome started.
    public let clickIndex: Int64
    public let bar: Int
    public let beat: Int
    public let subdivision: Int
    /// True on the first click of a bar — the accented downbeat.
    public let isDownbeat: Bool
}

/// Pure metronome timing math. No audio, no clocks, no hardware.
///
/// Every click time is computed from its absolute index with a single
/// multiplication — never by accumulating a previous interval — so a run of any
/// length cannot drift. `frameOffset(forClickIndex:atSampleRate:)` is what the
/// audio engine schedules against, so the drift guarantee tested here is the
/// guarantee the engine gets.
public struct MetronomeTiming: Equatable, Sendable {
    public static let bpmRange: ClosedRange<Double> = 20...300

    public let bpm: Double
    public let timeSignature: MetronomeTimeSignature
    public let subdivision: MetronomeSubdivision

    /// BPM is clamped into `bpmRange` rather than trapping, so a slider or a
    /// tap-tempo estimate can never wedge the engine.
    public init(bpm: Double, timeSignature: MetronomeTimeSignature, subdivision: MetronomeSubdivision) {
        self.bpm = Self.clamp(bpm)
        self.timeSignature = timeSignature
        self.subdivision = subdivision
    }

    public static func clamp(_ bpm: Double) -> Double {
        guard bpm.isFinite else { return 120 }
        return min(max(bpm, bpmRange.lowerBound), bpmRange.upperBound)
    }

    /// Seconds per notated beat.
    public var secondsPerBeat: TimeInterval { 60.0 / bpm }

    /// Seconds between adjacent clicks, after subdivision.
    public var secondsPerClick: TimeInterval {
        secondsPerBeat / Double(subdivision.clicksPerBeat)
    }

    public var beatsPerBar: Int { timeSignature.beats }
    public var clicksPerBeat: Int { subdivision.clicksPerBeat }
    public var clicksPerBar: Int { timeSignature.beats * subdivision.clicksPerBeat }

    /// Seconds from start to click `index`. Exact multiply — no accumulation.
    public func clickTime(forClickIndex index: Int64) -> TimeInterval {
        Double(index) * secondsPerClick
    }

    /// The click that is sounding at `time` (floor semantics).
    public func clickIndex(atTime time: TimeInterval) -> Int64 {
        guard time.isFinite, time > 0 else { return 0 }
        return Int64((time / secondsPerClick).rounded(.down))
    }

    /// Sample frame of click `index`, rounded to the nearest frame. Always
    /// derived from the absolute index, so rounding error stays within half a
    /// sample forever instead of accumulating.
    public func frameOffset(forClickIndex index: Int64, sampleRate: Double) -> Int64 {
        Int64((Double(index) * secondsPerClick * sampleRate).rounded())
    }

    /// True when click `index` starts a bar (and so takes the accent).
    public func isAccent(clickIndex index: Int64) -> Bool {
        let perBar = Int64(clicksPerBar)
        return ((index % perBar) + perBar) % perBar == 0
    }

    public func position(forClickIndex index: Int64) -> MetronomePosition {
        let safeIndex = max(index, 0)
        let perBar = Int64(clicksPerBar)
        let indexInBar = Int(safeIndex % perBar)
        return MetronomePosition(
            clickIndex: safeIndex,
            bar: Int(safeIndex / perBar) + 1,
            beat: indexInBar / clicksPerBeat + 1,
            subdivision: indexInBar % clicksPerBeat + 1,
            isDownbeat: indexInBar == 0
        )
    }

    /// Index of the click that follows `position` once this timing grid is in
    /// effect. Used when tempo/signature changes mid-run: the bar and beat are
    /// carried over so the accent stays where the player expects it.
    public func continuingIndex(after position: MetronomePosition) -> Int64 {
        let beat = min(max(position.beat, 1), beatsPerBar)
        let sub = min(max(position.subdivision, 1), clicksPerBeat)
        let offsetInBar = Int64(beat - 1) * Int64(clicksPerBeat) + Int64(sub - 1)
        let base = Int64(max(position.bar, 1) - 1) * Int64(clicksPerBar) + offsetInBar
        return base + 1
    }
}
