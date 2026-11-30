import Foundation

// MARK: - Event

/// One position the fretboard must light up for a span of playback time.
///
/// The player path builds these from `TablatureNote`s (the string/fret the tab
/// already chose, so tab and fretboard can never disagree); the play-along path
/// frets raw `PlayAlongNote`s through `TablatureFretting`. Times are seconds on
/// the shared playback timeline, matching `TablatureNote` (ban-3pc.1 handoff:
/// both surfaces must read the same player clock or they drift).
struct FretboardEvent: Identifiable, Equatable, Hashable, Sendable {
    let id: Int
    /// Banjo string number: 5 = short drone, 1 = highest.
    let string: Int
    /// Fret number; `0` is an open string.
    let fret: Int
    /// Seconds from the start of playback.
    let start: TimeInterval
    /// Seconds from the start of playback when the note stops sounding.
    let end: TimeInterval

    init(id: Int, string: Int, fret: Int, start: TimeInterval, end: TimeInterval) {
        self.id = id
        self.string = string
        self.fret = fret
        self.start = start
        self.end = end
    }

    /// From a fretted tablature note: the exact position the tab prints, so the
    /// highlighted dot and the tab glyph describe one event.
    init(id: Int, note: TablatureNote) {
        self.init(id: id, string: note.string, fret: note.fret,
                  start: note.time, end: note.endTime)
    }

    /// From a play-along expected note: fret it against `tuning` with the same
    /// rule the tab builder uses. `nil` when the note is off the instrument —
    /// a position that does not exist must not be highlighted.
    init?(id: Int, note: PlayAlongNote, tuning: Tuning) {
        guard let position = TablatureFretting.bestPosition(forMIDI: note.midiNote,
                                                            tuning: tuning) else {
            return nil
        }
        // A zero-duration note would be unhighlightable under the half-open
        // rule (`start <= time < end`); every real MIDI note sounds for at
        // least a frame, so give the span a one-frame floor (review
        // rev-20261130-082751-5086 NIT).
        self.init(id: id, string: position.string, fret: position.fret,
                  start: note.start,
                  end: note.start + max(Self.minimumSoundingSpan, note.duration))
    }

    /// Shortest span an expected note can render with.
    static let minimumSoundingSpan: TimeInterval = 1.0 / 60.0
}

// MARK: - Clock

/// Playback time source for one animation frame.
///
/// `PlaybackViewModel.position` publishes on a 0.1 s tick and the play-along
/// poll runs at 0.12 s — six or seven display frames at 60 fps. Highlighting
/// straight from those ticks would miss the acceptance window ("within one
/// frame at 120 BPM", ≈16.7 ms). This clock anchors each published position to
/// the wall clock and interpolates forward at the player's rate in between, so
/// the highlight flips on the first frame whose time is past a note boundary.
/// That is the same rule `AVMIDIPlayer` runs on (`currentPosition` advances at
/// `rate` × real time), so canvas and audio share one clock, not a second one.
struct FretboardClock: Equatable, Sendable {
    /// Timeline position at the moment of the last anchor, seconds.
    var position: TimeInterval = 0
    /// Wall time of the last anchor.
    var anchoredAt = Date(timeIntervalSinceReferenceDate: 0)
    /// Whether audio is advancing right now.
    var isPlaying = false
    /// `AVMIDIPlayer.rate` at the anchor (tempo multiplier).
    var rate = 1.0
    /// Loop end, seconds on the timeline; nil when no loop is armed. While
    /// playing, extrapolation clamps at it (never pulling an anchor already
    /// past it backwards): the wrap tick is the player's own 0.1 s beat, so
    /// without the clamp the board can light post-loop notes for up to a tick
    /// before `tickProgress` publishes the wrapped position (ban-x1n; loop
    /// exactness itself is ban-9af.7).
    var loopEnd: TimeInterval?

    /// Timeline time at wall time `now`.
    ///
    /// While stopped/paused the position is frozen — no extrapolation past a
    /// seek. While playing, time advances at `rate` since the anchor. A smaller
    /// position legitimately arrives from `seek(to:)` backward, and the clock
    /// follows it: the published position is the player's truth.
    func time(now: Date) -> TimeInterval {
        guard isPlaying else { return position }
        let elapsed = max(0, now.timeIntervalSince(anchoredAt))
        var t = position + elapsed * rate
        // `<=` not `<`: an anchor landing exactly on the boundary (freeze during
        // the clamp window, pause-resume, or seek to loopEnd) must clamp too —
        // only an anchor strictly past it is the player's truth to preserve
        // (review rev-20261130-113525-5917 MINOR, ban-3pc.6).
        if let end = loopEnd, position <= end, t > end { t = end }
        return t
    }

    /// Swap the extrapolation rate mid-play. `setTempo` publishes no position,
    /// so a clock that only re-anchors on ticks would run at the old rate for
    /// up to 0.1 s; freezing first folds the interpolated point into the anchor
    /// so the new rate applies from where the music actually is, not from the
    /// stale tick. Idempotent; while stopped the rate simply waits for resume.
    mutating func applyRate(_ newRate: Double, at now: Date) {
        let clamped = newRate > 0 ? newRate : 1
        guard clamped != rate else { return }
        if isPlaying { freeze(at: now) }
        rate = clamped
    }

    /// Re-anchor to a freshly published position.
    mutating func reanchor(to position: TimeInterval, isPlaying: Bool,
                           rate: Double, at now: Date) {
        self.position = max(0, position)
        self.anchoredAt = now
        self.isPlaying = isPlaying
        self.rate = rate > 0 ? rate : 1
    }

    /// The interpolated position as of `now`, made the new anchor. Used when
    /// play/pause flips without a position change (`play()` and `pause()`
    /// re-publish the same `currentPosition` a tick just set, so no position
    /// handler fires — but the frozen point is between ticks, not at one).
    mutating func freeze(at now: Date) {
        let at = time(now: now)
        position = at
        anchoredAt = now
    }
}

// MARK: - Geometry

/// Normalized (0…1) layout of a 5-string, 22-fret banjo neck.
///
/// Pure geometry, the `TablatureLayout` pattern: the Canvas scales these values
/// by its size, and tests assert on the numbers directly instead of pixels.
/// Fret spacing follows the real rule (each semitone shortens the speaking
/// length by 2^(-1/12)), normalized so the nut sits at 0 and the last fret at 1.
struct FretboardGeometry: Equatable, Sendable {
    static let stringCount = 5
    /// Architecture's stated fretboard extent; `TablatureFretting.maxFret`.
    static let fretCount = TablatureFretting.maxFret

    /// Fret at which the 5th (drone) string begins — it has no frets 1–4.
    var droneFirstFret: Int { TablatureDocument.droneFirstFret }

    /// Normalized x of the wire at `fret` (0 = nut, `fretCount` = last wire).
    func x(wireFret fret: Int) -> Double {
        guard fret > 0 else { return 0 }
        let last = 1 - pow(2.0, -Double(Self.fretCount) / 12.0)
        return (1 - pow(2.0, -Double(fret) / 12.0)) / last
    }

    /// Normalized x of the dot that sounds fret `fret`: centered in the space
    /// in front of its wire. Fret 0 (open) sits just left of the nut so the
    /// dot is visible, not clipped.
    func x(fret: Int) -> Double {
        guard fret > 0 else { return -0.018 }
        return (x(wireFret: fret - 1) + x(wireFret: fret)) / 2
    }

    /// Normalized y of a string row. Top row is the 5th (drone) string, the
    /// same order the tab staff prints (TablatureLayout.y(forString:)).
    func y(string: Int) -> Double {
        Double(Self.stringCount - string) / Double(Self.stringCount - 1)
    }

    /// Normalized x where a string's line begins: the drone starts at its
    /// 5th-fret position, every other string at the nut.
    func lineStartX(string: Int) -> Double {
        string == TablatureDocument.droneString ? x(wireFret: droneFirstFret) : 0
    }

    /// Fret wires to draw: the nut plus one per fret.
    static var wireFrets: [Int] { Array(0...fretCount) }

    /// Decorative position markers, as on real banjo necks (single dots, with
    /// the octave double at the 12th).
    static let inlayFrets: [Int] = [5, 7, 10, 12, 15, 17, 19, 22]
    static let doubleInlayFrets: [Int] = [12]
}

// MARK: - Frame

/// One highlighted position for a single animation frame.
struct FretboardMarker: Equatable, Sendable {
    /// Document index of the sounding note, so a test can follow one note
    /// across frames instead of matching printed text.
    let id: Int
    let string: Int
    let fret: Int
    /// Fret number to print on the dot; "open" is a real `0`.
    let label: String
    /// Normalized center of the dot, `FretboardGeometry` scaled by view size.
    let x: Double
    let y: Double
}

/// Everything one frame of the fretboard canvas needs.
struct FretboardFrame: Equatable, Sendable {
    /// Timeline time the frame was rendered for, seconds.
    let time: TimeInterval
    /// Positions sounding at `time`.
    let markers: [FretboardMarker]
}

extension Array where Element == FretboardEvent {
    /// Markers to light for `time`, using the same half-open rule as
    /// `TablatureDocument.activeNotes(at:)` (`start <= time < end`), so a
    /// note still sounds on the frame of its onset and stops on the frame of
    /// its release.
    func markers(at time: TimeInterval, geometry: FretboardGeometry) -> [FretboardMarker] {
        compactMap { event -> FretboardMarker? in
            guard event.start <= time, time < event.end,
                  event.fret >= 0, event.fret <= FretboardGeometry.fretCount,
                  (event.string != TablatureDocument.droneString
                   || event.fret == 0 || event.fret >= TablatureDocument.droneFirstFret)
            else { return nil }
            return FretboardMarker(
                id: event.id,
                string: event.string,
                fret: event.fret,
                label: "\(event.fret)",
                x: geometry.x(fret: event.fret),
                y: geometry.y(string: event.string))
        }
    }
}
