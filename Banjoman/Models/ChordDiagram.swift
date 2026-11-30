import Foundation

// MARK: - Positions

/// What one string does in a chord diagram.
enum ChordStringPosition: Equatable, Hashable, Sendable {
    /// Rung without fretting (tab `0`).
    case open
    /// Not sounded (tab `x`).
    case muted
    /// Fretted at `fret`; `finger` is 1 = index … 4 = pinky when the
    /// lesson annotated it.
    case fret(Int, finger: Int?)
}

/// One finger pressing several adjacent strings at the same fret.
struct ChordBarre: Equatable, Hashable, Sendable {
    let fret: Int
    /// Inclusive string numbers, 1 = highest (D) … 5 = drone.
    let strings: ClosedRange<Int>
    let finger: Int
}

// MARK: - Diagram

/// A chord diagram: the fretting positions a lesson grid prints, plus the
/// rendering window (which frets the grid shows).
///
/// Pure model — the view layer (`ChordDiagramView`, ban-3pc.3) draws this
/// through `ChordDiagramLayout`, and the tests assert the same numbers the
/// shapes use. Data is faithful to the seeded lesson grids: a diagram is
/// *correct* when it reproduces the grid the lesson wrote, so fret values,
/// open/mute markers and finger annotations all come from the content, not
/// from a re-interpretation of it.
///
/// Physical rule inherited from `TablatureDocument` (ban-3pc.1): the 5th
/// (drone) string has no frets 1–4 — its peg sits at the 5th-fret position.
/// A diagram that would fret the drone there cannot exist on the instrument,
/// so `init` rejects it; `ChordGridParser` normalises any such printed value to
/// muted before building (the D-shape lesson used to print one — ban-3pc.4).
struct ChordDiagram: Identifiable, Equatable, Hashable, Sendable {

    /// Stable lookup key (`"G"`, `"d7"`, `"f-shape-barre"`).
    let key: String
    /// Caption shown under the diagram, usually the lesson's own heading.
    let title: String
    /// One entry per string, index 0…4 = string 1…5.
    let positions: [ChordStringPosition]
    /// Barres drawn as capsules across their string span.
    let barres: [ChordBarre]
    /// First fret drawn in the grid (1 = the nut is the top line).
    let startFret: Int
    /// Fret rows the grid shows.
    let windowFrets: Int
    /// True when the shape moves up and down the neck (barre families).
    let movable: Bool

    var id: String { key }

    /// Number of strings, one banjo neck.
    static let stringCount = 5

    /// Builds a validated diagram; `nil` when the positions cannot exist on
    /// the instrument (bad string count, off-neck fret, drone fretted below
    /// its 5th-fret peg, finger outside 1…4, barre outside the neck).
    init?(
        key: String,
        title: String,
        positions: [ChordStringPosition],
        barres: [ChordBarre] = [],
        startFret: Int = 1,
        windowFrets: Int = 5,
        movable: Bool = false
    ) {
        guard positions.count == Self.stringCount else { return nil }
        guard startFret >= 1, windowFrets >= 1 else { return nil }
        for (index, position) in positions.enumerated() {
            let string = index + 1
            if case let .fret(fret, finger) = position {
                guard (1...TablatureFretting.maxFret).contains(fret) else { return nil }
                if let finger, !(1...4).contains(finger) { return nil }
                // The drone has no frets 1–4 — its first position is its peg.
                guard string != TablatureDocument.droneString
                        || fret >= TablatureDocument.droneFirstFret else { return nil }
            }
        }
        for barre in barres {
            guard (1...TablatureFretting.maxFret).contains(barre.fret) else { return nil }
            guard barre.strings.lowerBound >= 1,
                  barre.strings.upperBound <= Self.stringCount,
                  barre.strings.lowerBound <= barre.strings.upperBound else { return nil }
            guard (1...4).contains(barre.finger) else { return nil }
        }
        self.key = key
        self.title = title
        self.positions = positions
        self.barres = barres
        self.startFret = startFret
        self.windowFrets = windowFrets
        self.movable = movable
    }

    // MARK: - Accessors

    /// Fret rows a standard diagram shows.
    static let defaultWindowFrets = 5

    /// The grid rows that draw `fretted` positions, as `(startFret, windowFrets)`.
    ///
    /// Convention: `windowFrets` rows, floated up the neck so the highest
    /// fretted string sits in the bottom row, otherwise anchored at the nut.
    /// The float is then capped at the *lowest* fretted position and the window
    /// grows to cover the span, so a grid that mixes low and high frets
    /// (e.g. `[2, 10, …]`) cannot draw a dot above the top wire — anchoring on
    /// the maximum alone did exactly that (ban-3pc.5 MINOR 1).
    static func window(forFretted fretted: [Int], rows: Int = defaultWindowFrets)
        -> (startFret: Int, windowFrets: Int) {
        guard let highest = fretted.max(), let lowest = fretted.min() else {
            return (1, rows)
        }
        let floated = highest > rows ? highest - rows + 1 : 1
        let start = max(1, min(floated, lowest))
        return (start, max(rows, highest - start + 1))
    }

    /// The fret rows this diagram draws.
    var fretWindow: ClosedRange<Int> {
        startFret...(startFret + windowFrets - 1)
    }

    /// True when every fretted position and barre lands on a drawn row. Open
    /// and muted strings are markers above the grid, not rows, so they are
    /// exempt. A diagram built from a grid always fits; a hand-built one whose
    /// window is too small has its dots clamped by `ChordDiagramLayout`
    /// (ban-3pc.5 MINOR 1) and is caught by this instead.
    var fitsInWindow: Bool {
        for position in positions {
            if case let .fret(fret, _) = position, !fretWindow.contains(fret) { return false }
        }
        return barres.allSatisfy { fretWindow.contains($0.fret) }
    }

    /// Fretted values only (open and muted strings excluded) — the input to
    /// `window(forFretted:)`.
    var frettedValues: [Int] {
        positions.compactMap { position in
            if case let .fret(fret, _) = position { return fret }
            return nil
        }
    }

    func position(string: Int) -> ChordStringPosition {
        positions[string - 1]
    }

    /// Sounded fret of a string; `nil` when the string is muted. Open is `0`.
    func fret(for string: Int) -> Int? {
        switch position(string: string) {
        case .muted: return nil
        case .open: return 0
        case let .fret(fret, _): return fret
        }
    }

    func finger(for string: Int) -> Int? {
        if case let .fret(_, finger) = position(string: string) { return finger }
        return nil
    }

    /// The grid as fret values (`nil` = mute), the form lesson grids parse to.
    var gridFrets: [Int?] { (1...Self.stringCount).map { fret(for: $0) } }

    /// True when this diagram sounds exactly `grid`'s fret values. Finger
    /// annotations and barres are rendering detail; the grid pins positions.
    func matches(grid: ChordGrid) -> Bool {
        gridFrets == grid.frets
    }

    // MARK: - Pitches

    /// MIDI note each sounding string produces in `tuning` (drone open = its
    /// peg pitch, fretted values are semitone offsets like the tab model).
    /// A position the tab model itself refuses to play (drone fretted 1–4,
    /// past the last fret) contributes nothing — it cannot sound.
    func soundingNotes(tuning: Tuning = .openG) -> [(string: Int, midi: Int, name: String)] {
        var result: [(string: Int, midi: Int, name: String)] = []
        for banjoString in tuning.strings {
            guard let open = TablatureFretting.openMIDINote(of: banjoString),
                  let fret = fret(for: banjoString.number) else { continue }
            // `fret == 0` is the open string; a fretted position must exist on
            // the neck (drone: no frets 1–4; nothing past the last fret).
            let playable = fret == 0
                || (fret <= TablatureFretting.maxFret
                    && (banjoString.number != TablatureDocument.droneString
                        || fret >= TablatureDocument.droneFirstFret))
            guard playable else { continue }
            let midi = open + fret
            result.append((banjoString.number, midi, Self.noteName(midi: midi)))
        }
        return result
    }

    /// Pitch classes sounded by strings `1...4` (the long strings). Used to
    /// reason about a voicing without the drone's colour.
    func corePitchClasses(tuning: Tuning = .openG) -> Set<Int> {
        Set(soundingNotes(tuning: tuning)
            .filter { $0.string <= 4 }
            .map { $0.midi % 12 })
    }

    /// Pitch classes of every sounding string, drone included.
    func pitchClasses(tuning: Tuning = .openG) -> Set<Int> {
        Set(soundingNotes(tuning: tuning).map { $0.midi % 12 })
    }

    /// Scientific-ish note name for a MIDI number, sharps only.
    static func noteName(midi: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return "\(names[((midi % 12) + 12) % 12])\(midi / 12 - 1)"
    }

    // MARK: - Movement

    /// Translates a movable shape up (`semitones > 0`) or down the neck.
    /// Open and muted strings ride along unchanged; `nil` when any shifted
    /// position would leave the instrument (including the drone's 5th-fret
    /// floor, so a shape with a fretted drone cannot descend below it).
    func shifted(by semitones: Int) -> ChordDiagram? {
        let shiftedPositions: [ChordStringPosition] = positions.map { position in
            if case let .fret(fret, finger) = position {
                return .fret(fret + semitones, finger: finger)
            }
            return position
        }
        let shiftedBarres = barres.map {
            ChordBarre(fret: $0.fret + semitones, strings: $0.strings, finger: $0.finger)
        }
        return ChordDiagram(
            key: "\(key)+\(semitones)",
            title: "\(title) (\(semitones >= 0 ? "+" : "")\(semitones))",
            positions: shiftedPositions,
            barres: shiftedBarres,
            startFret: max(1, startFret + semitones),
            windowFrets: windowFrets,
            movable: movable)
    }
}

// MARK: - Layout

/// One dot a diagram grid draws: position in normalized (0…1) diagram space.
struct ChordDot: Equatable, Sendable {
    let string: Int
    let fret: Int
    let finger: Int?
    let x: Double
    let y: Double
}

/// One open/mute marker above the top wire.
struct ChordMarker: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case open, muted }
    let string: Int
    let kind: Kind
    let x: Double
    let y: Double
}

/// A barre capsule in normalized diagram space.
struct ChordBarreRect: Equatable, Sendable {
    let barre: ChordBarre
    let rect: CGRect
}

/// Normalized (0…1) geometry of one chord diagram grid.
///
/// The `FretboardGeometry` / `TablatureLayout` pattern (ban-3pc.1/.2): the
/// shapes scale these values by their rect, and tests assert on the numbers
/// instead of pixels. Columns run 5th string (x = 0, the drone, left) to 1st
/// string (x = 1); rows run top wire (`startFret - 1`) downward, with the
/// band `0…markerBand` reserved above the grid for open/mute markers.
struct ChordDiagramLayout: Equatable, Sendable {

    /// Fraction of the height kept for the open/mute marker row.
    static let markerBand: Double = 0.20
    /// Half-width of a string column, as a fraction of diagram width —
    /// barres and capsules use it to end just past the outer strings.
    static let stringHalfSpan: Double = 0.10

    let startFret: Int
    let windowFrets: Int
    /// Fretted positions and markers, precomputed so drawing and asserting
    /// read the same data.
    let dots: [ChordDot]
    let markers: [ChordMarker]
    let barreRects: [ChordBarreRect]

    init(diagram: ChordDiagram) {
        self.init(
            startFret: diagram.startFret,
            windowFrets: diagram.windowFrets,
            gridFrets: diagram.gridFrets,
            fingers: (1...ChordDiagram.stringCount).map { diagram.finger(for: $0) },
            barres: diagram.barres)
    }

    init(
        startFret: Int,
        windowFrets: Int,
        gridFrets: [Int?],
        fingers: [Int?],
        barres: [ChordBarre]
    ) {
        let band = Self.markerBand
        let rowHeight = (1 - band) / Double(max(1, windowFrets))

        func wireY(_ fret: Int) -> Double {
            band + Double(fret - (startFret - 1)) * rowHeight
        }
        func dotY(_ fret: Int) -> Double {
            // Clamped into the drawn rows: a position outside the window would
            // land above the top wire or below the last row (ban-3pc.5 MINOR 1).
            let center = (wireY(fret - 1) + wireY(fret)) / 2
            let firstRow = band + rowHeight / 2
            let lastRow = band + Double(windowFrets) * rowHeight - rowHeight / 2
            return min(max(center, firstRow), lastRow)
        }
        func stringX(_ string: Int) -> Double {
            Double(ChordDiagram.stringCount - string) / Double(ChordDiagram.stringCount - 1)
        }

        var builtDots: [ChordDot] = []
        var builtMarkers: [ChordMarker] = []
        for (index, fret) in gridFrets.enumerated() {
            let string = index + 1
            let x = stringX(string)
            guard let fret else {
                builtMarkers.append(ChordMarker(
                    string: string, kind: .muted, x: x, y: band / 2))
                continue
            }
            if fret == 0 {
                builtMarkers.append(ChordMarker(
                    string: string, kind: .open, x: x, y: band / 2))
            } else {
                builtDots.append(ChordDot(
                    string: string, fret: fret, finger: fingers[index],
                    x: x, y: dotY(fret)))
            }
        }

        let builtBarres: [ChordBarreRect] = barres.map { barre in
            // The capsule ends `stringHalfSpan` past its outer string columns,
            // clamped to the plot: a barre touching string 1 or 5 used to reach
            // normalized -0.10/1.10 and clipped at the panel corner
            // (ban-3pc.5 MINOR 2). Clamping keeps it inside the grid, and the
            // outer string column is still covered because the capsule centre
            // sits on the same x the dot does.
            let x0 = min(max(stringX(barre.strings.upperBound) - Self.stringHalfSpan, 0), 1)
            let x1 = min(max(stringX(barre.strings.lowerBound) + Self.stringHalfSpan, 0), 1)
            let centerY = dotY(barre.fret)
            let height = rowHeight * 0.56
            return ChordBarreRect(
                barre: barre,
                rect: CGRect(x: x0, y: centerY - height / 2,
                             width: max(0, x1 - x0), height: height))
        }

        self.startFret = startFret
        self.windowFrets = windowFrets
        self.dots = builtDots
        self.markers = builtMarkers
        self.barreRects = builtBarres
        self.rowHeight = rowHeight
    }

    /// Height of one fret row in normalized units.
    let rowHeight: Double

    func x(string: Int) -> Double {
        Double(ChordDiagram.stringCount - string) / Double(ChordDiagram.stringCount - 1)
    }

    /// Normalized y of the wire after fret `fret` (`startFret - 1` is the top
    /// wire; the nut when `startFret == 1`).
    func y(wire fret: Int) -> Double {
        Self.markerBand + Double(fret - (startFret - 1)) * rowHeight
    }

    /// Top of the 5th-string column line: the drone has no frets 1–4, so in
    /// a window that includes them its line begins at the 5th-fret wire
    /// (`FretboardGeometry.lineStartX` rule), otherwise at the grid top.
    var droneLineTopY: Double {
        max(y(wire: startFret - 1), y(wire: TablatureDocument.droneFirstFret))
    }

    /// Center of the first fret row — where the floating-grid fret number sits.
    var firstRowCenterY: Double {
        (y(wire: startFret - 1) + y(wire: startFret)) / 2
    }

    /// Fret number to print beside the first row when the grid floats up the
    /// neck (the nut is not at the top).
    var firstFretLabel: String? {
        startFret > 1 ? "\(startFret)" : nil
    }
}
