import Foundation

// MARK: - Note

/// One fretted note in a tablature document (ban-3pc.1).
///
/// Times are seconds on the playback timeline, not musical beats: the tab has
/// to line up with what `AVMIDIPlayer` is actually doing, and the file's tempo
/// map has already been converted to seconds by `PlayAlongMIDI`.
struct TablatureNote: Identifiable, Equatable, Hashable, Sendable {
    /// Index in the document's note list, assigned by the builder.
    let id: Int
    /// Banjo string number: 5 = short drone, 1 = highest.
    let string: Int
    /// Fret number; `0` is an open string.
    let fret: Int
    /// MIDI note number, kept so the fretboard canvas (ban-3pc.2) can
    /// highlight the same event without re-deriving it.
    let midiNote: Int
    /// Seconds from the start of playback.
    let time: TimeInterval
    /// Seconds the note sounds.
    let duration: TimeInterval

    var endTime: TimeInterval { time + duration }

    /// What the player reads on the tab line: the fret number. An open string
    /// is a `0`, which is correct tablature, not a missing value.
    var label: String { "\(fret)" }
}

// MARK: - Document

/// A rendered tablature document: fretted notes laid over a time axis.
///
/// Deliberately a value type with no UI dependency — the builder produces one
/// from a MIDI file, the view model scrolls it, and both are testable without
/// a window.
struct TablatureDocument: Equatable, Sendable {
    /// Tuning the notes were fretted against.
    let tuning: Tuning
    /// Notes in ascending `time` order.
    let notes: [TablatureNote]
    /// Length of the piece in seconds (file duration when known, otherwise the
    /// end of the last note).
    let duration: TimeInterval
    /// Seconds per bar, from the file's tempo (`4 * 60 / bpm` at 4/4).
    let secondsPerMeasure: Double
    /// Note events that no position on this tuning can reach (bass below the
    /// 4th string, or notes above the last fret). Reported, never guessed.
    let unplayableNoteCount: Int

    /// Fretted positions on the 5th (short drone) string are impossible between
    /// the nut and the 5th fret: that string starts at the 5th fret position.
    static let droneString = 5
    static let droneFirstFret = 5

    /// Notes sounding at `time`, used for the playhead highlight.
    func activeNotes(at time: TimeInterval) -> [TablatureNote] {
        notes.filter { $0.time <= time && time < $0.endTime }
    }

    /// Most bar lines one document will emit.
    ///
    /// Both bounds of the walk below are file data: a crafted MIDI combines a
    /// near-zero bar length with a huge duration, and `measureMarks` feeds a
    /// per-frame render pass. The tempo clamp in `TablatureBuilder` keeps the
    /// spacing plausible; this cap keeps the *count* finite even for a
    /// document constructed directly or carrying an outlandish duration, so
    /// one imported file cannot pin the main actor (ban-3pc.1 round-4 review,
    /// MAJOR). 2048 covers hours of real music at the fastest clamped tempo.
    static let maximumMeasureMarks = 2048

    /// Times at which a bar line is drawn, `0` excluded.
    var measureMarks: [TimeInterval] {
        guard secondsPerMeasure > 0, duration > secondsPerMeasure else { return [] }
        var marks: [TimeInterval] = []
        var mark = secondsPerMeasure
        while mark < duration - 0.0001, marks.count < Self.maximumMeasureMarks {
            marks.append(mark)
            mark += secondsPerMeasure
        }
        return marks
    }
}

// MARK: - Fretting

/// A candidate (string, fret) position for one MIDI note.
struct TablaturePosition: Equatable, Sendable {
    let string: Int
    let fret: Int
    /// Lower is easier to play: fret distance plus a penalty for fretting the
    /// short drone string, which is reserved for open droning in clawhammer
    /// and bluegrass style.
    let cost: Double
}

/// Maps MIDI note numbers onto the 5-string banjo neck.
enum TablatureFretting {

    /// Highest fret shown on the tab. Banjos commonly have 15–22; 22 is the
    /// architecture's stated fretboard extent.
    static let maxFret = 22

    /// Penalty applied to fretted positions on the 5th string.
    ///
    /// Sized so the drone string is fretted only when the long strings have run
    /// out: the 5th string is five semitones above the 1st, so at any pitch its
    /// fret is five lower, and a penalty above 5 means a long-string position
    /// always wins while one exists (past fret 22 on the 1st string, the drone
    /// rescues the note). Tab that sends a melody up the drone string reads
    /// wrong to a banjo player.
    static let dronePenalty = 6.0

    /// Pitch class of a note name (`"C"`, `"F#"`, `"Bb"`); `nil` if unparsed.
    static func pitchClass(of name: String) -> Int? {
        let letter = name.trimmingCharacters(in: .whitespaces).uppercased()
        guard let first = letter.first, let base = Self.letterOffsets[first] else { return nil }
        var offset = base
        for accidental in letter.dropFirst() {
            switch accidental {
            case "#", "S": offset += 1            // "S" = Sharp in some locales
            case "B", "♭": offset -= 1
            default: break
            }
        }
        return ((offset % 12) + 12) % 12
    }

    private static let letterOffsets: [Character: Int] = [
        "C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11,
    ]

    /// Open (0th fret) MIDI note number of one string.
    ///
    /// Derived from the note name and octave rather than the frequency, which
    /// is stored rounded to a tenth of a Hz and can land on the wrong semitone
    /// after rounding.
    static func openMIDINote(of string: BanjoString) -> Int? {
        guard let pitch = pitchClass(of: string.note) else { return nil }
        return (string.octave + 1) * 12 + pitch
    }

    /// Every playable position for `midiNote` on `tuning`, easiest first.
    ///
    /// A position is playable when its fret lies within `0…maxFret` and, on the
    /// 5th string, when it is either open or at or past the 5th fret — the
    /// drone string has no frets 1–4.
    static func positions(
        forMIDI midiNote: Int,
        tuning: Tuning,
        maxFret: Int = TablatureFretting.maxFret
    ) -> [TablaturePosition] {
        var candidates: [TablaturePosition] = []
        for banjoString in tuning.strings {
            guard let open = openMIDINote(of: banjoString) else { continue }
            let fret = midiNote - open
            guard fret >= 0, fret <= maxFret else { continue }
            if banjoString.number == TablatureDocument.droneString,
               fret > 0, fret < TablatureDocument.droneFirstFret { continue }
            var cost = Double(fret)
            if banjoString.number == TablatureDocument.droneString, fret > 0 {
                cost += dronePenalty
            }
            candidates.append(TablaturePosition(
                string: banjoString.number, fret: fret, cost: cost))
        }
        return candidates.sorted {
            $0.cost == $1.cost ? $0.string > $1.string : $0.cost < $1.cost
        }
    }

    /// The easiest position, or `nil` when the note is off the instrument.
    static func bestPosition(
        forMIDI midiNote: Int,
        tuning: Tuning,
        maxFret: Int = TablatureFretting.maxFret
    ) -> TablaturePosition? {
        positions(forMIDI: midiNote, tuning: tuning, maxFret: maxFret).first
    }
}

// MARK: - Layout

/// Turns tab time into pixels and back (ban-3pc.1).
///
/// Pure geometry: no SwiftUI, no view, so the scroll position the renderer uses
/// is the same value the tests assert on.
struct TablatureLayout: Equatable, Sendable {
    /// Horizontal scroll speed of the notation.
    var pixelsPerSecond: Double = 120
    /// Left gutter that holds the string numbers.
    var stringLabelGutter: Double = 26
    /// Vertical distance between the five tab lines.
    var stringSpacing: Double = 24
    /// Half-height of the staff block, so the middle line sits at y = 0.
    var staffHeight: Double { stringSpacing * 4 }
    /// Vertical room the renderer needs, labels and padding included.
    var height: Double { staffHeight + stringSpacing }
    /// Width of a printed fret number, used for edge culling.
    var glyphWidth: Double = 18

    /// Points the 5th (drone) string line starts in from the gutter: that
    /// string has no frets 1–4, so tab prints it shorter. Purely visual.
    var droneStartInset: Double = 14

    /// X of a note's stem, measured from the left edge of the scrolling
    /// content (the gutter is added by the renderer).
    func x(forTime time: TimeInterval) -> Double {
        max(0, time) * pixelsPerSecond
    }

    /// How many seconds of music fit in `width` points.
    func seconds(forWidth width: Double) -> Double {
        guard pixelsPerSecond > 0 else { return 0 }
        return max(0, width) / pixelsPerSecond
    }

    /// Width of `duration` seconds of music, gutter included.
    func width(duration: TimeInterval) -> Double {
        stringLabelGutter + x(forTime: duration)
    }

    /// Y of a string line, 0 at the top of the staff, growing downward.
    ///
    /// Banjo tablature prints the short 5th string on the top line.
    func y(forString string: Int) -> Double {
        Double(TablatureDocument.droneString - string) * stringSpacing
    }
}

// MARK: - Scroll

/// Where a scrolling tab window sits over a document.
///
/// The playhead is pinned a fraction of the way across the viewport — pure
/// left-edge following would push it under the string labels as soon as the
/// music starts.
struct TablatureScroll: Equatable, Sendable {
    /// Playhead position inside the viewport, `0…1` of its width.
    var anchor: Double = 0.25

    /// Left edge of the window, in seconds, for `time` in a
    /// `viewportSeconds`-wide window over `duration` seconds of music.
    ///
    /// Clamped so the window never runs past the end of the document, which is
    /// what keeps the tail of a tune readable instead of scrolling into blank
    /// staff. Monotonic in `time`, so a seek forward moves the tab forward.
    func origin(
        forTime time: TimeInterval,
        viewportSeconds: Double,
        duration: TimeInterval
    ) -> TimeInterval {
        guard viewportSeconds > 0 else { return max(0, time) }
        let trailing = time - anchor * viewportSeconds
        let upper = max(0, duration - viewportSeconds)
        return min(max(0, trailing), upper)
    }
}

// MARK: - Frame

/// One drawable note on the tab.
struct TablatureGlyph: Equatable, Sendable {
    /// Index of the note in the document, so a test can follow the same note
    /// across two frames instead of matching on printed text.
    let id: Int
    /// Fret number to print.
    let label: String
    /// Center of the glyph, in view points.
    let x: Double
    /// Center of the glyph, on its string line.
    let y: Double
    /// String number, for theming and hit-testing.
    let string: Int
    /// `true` when this note is sounding at the playhead.
    let isSounding: Bool
}

/// Everything one frame of the scrolling tab needs, in view points.
///
/// The renderer draws this and nothing else, which is what lets a test prove
/// "scroll follows seek" from the geometry rather than from a screenshot: the
/// glyphs shift left as the playhead advances, and the playhead holds its
/// anchor.
struct TablatureFrame: Equatable, Sendable {
    /// X of the playhead.
    let playheadX: Double
    /// X where the 5th (drone) string line begins. It is inside the staff by
    /// `layout.droneStartInset`, because that string has no frets 1–4 — the
    /// value is on the frame so the geometry is assertable, not just drawn.
    let droneStartX: Double
    /// Y extent of the staff.
    let height: Double
    /// Y of each of the five tab lines, top (5th string) first.
    let stringLines: [Double]
    /// X of each bar line currently on screen.
    let barLines: [Double]
    /// Fret numbers to print.
    let glyphs: [TablatureGlyph]
    /// Left edge of the visible time window, in seconds.
    let originSeconds: TimeInterval
}

extension TablatureScroll {

    /// The drawable frame for a playhead position.
    ///
    /// Only notes inside the visible window are emitted, so the cost of a
    /// frame is proportional to what is on screen rather than to the length of
    /// the tune.
    func frame(
        for document: TablatureDocument,
        time: TimeInterval,
        viewportWidth: Double,
        layout: TablatureLayout,
        frozenOrigin: TimeInterval? = nil
    ) -> TablatureFrame {
        let viewportSeconds = layout.seconds(forWidth: viewportWidth)
        let origin = frozenOrigin ?? self.origin(
            forTime: time,
            viewportSeconds: viewportSeconds,
            duration: document.duration)
        let offsetX = layout.x(forTime: origin)
        let playheadX = layout.stringLabelGutter + layout.x(forTime: time) - offsetX

        var glyphs: [TablatureGlyph] = []
        glyphs.reserveCapacity(document.notes.count)
        for note in document.notes {
            let x = layout.stringLabelGutter + layout.x(forTime: note.time) - offsetX
            // Cull what has scrolled off the left; stop at what is off the
            // right, since the notes arrive in time order.
            if x + layout.glyphWidth < 0 { continue }
            if x > viewportWidth + layout.glyphWidth { break }
            glyphs.append(TablatureGlyph(
                id: note.id,
                label: note.label,
                x: x,
                y: layout.y(forString: note.string),
                string: note.string,
                isSounding: note.time <= time && time < note.endTime))
        }

        let barLines = document.measureMarks.compactMap { mark -> Double? in
            let x = layout.stringLabelGutter + layout.x(forTime: mark) - offsetX
            guard x >= 0, x <= viewportWidth else { return nil }
            return x
        }

        return TablatureFrame(
            playheadX: playheadX,
            droneStartX: layout.stringLabelGutter + layout.droneStartInset,
            height: layout.height,
            stringLines: (1...TablatureDocument.droneString).reversed().map {
                layout.y(forString: $0)
            },
            barLines: barLines,
            glyphs: glyphs,
            originSeconds: origin)
    }
}
