import Foundation

// MARK: - Grid

/// A chord grid as a lesson prints it: five string lines, one fret token each.
///
/// Lessons write chords as five-line ASCII grids in fenced blocks, strings in
/// the order 1st→5th:
///
/// ```
/// D ─2── (index)
/// B ─1── (middle)
/// G ─0──
/// D ─2── (ring)
/// g ─0──
/// ```
///
/// `frets` is indexed by string 1…5 (`nil` = `x`, muted); `fingers` carries the
/// 1…4 finger annotation when the lesson provided one. `frets` is normalised
/// for the instrument: the drone (5th string) has no frets 1–4, so a printed
/// value there is reported in `unplayableDroneFret` and rendered as muted —
/// the diagram can only ever place positions that exist on the neck.
struct ChordGrid: Equatable, Sendable {
    /// Fret per string 1…5; `nil` = muted.
    var frets: [Int?]
    /// Finger per string 1…5 (`nil` when unannotated).
    var fingers: [Int?]
    /// The raw five lines, kept so callers can re-render or report them.
    var rawLines: [String]
    /// A drone fret 1–4 printed by the lesson, normalised to muted (`nil`
    /// when the grid does not contain one).
    var unplayableDroneFret: Int?
}

// MARK: - Parser

/// Finds and parses chord grids in lesson markdown (ban-3pc.3).
///
/// Line grammar per string: an optional stray `i` corruption prefix
/// (`seed_data.json` ships one on many tab lines — content bug ban-ex1, the
/// parser tolerates it), one of the string letters `D B G D g` in that fixed
/// order, a run of `─`/`-` separators, exactly one fret token (`0…22` or `x`),
/// then free annotation (parenthesised finger names, `│ …` prose) that is
/// excluded from fret-token counting. Roll/tab blocks never match: they carry
/// multiple fret tokens per line, or don't start with the string letters.
enum ChordGridParser {

    /// Expected letters of the five lines, string 1…5. The 1st and 4th share
    /// `D` by tuning; order in the file is what disambiguates them.
    static let letters: [Character] = ["D", "B", "G", "D", "g"]

    /// All grids in `text`, in document order.
    static func grids(in text: String) -> [ChordGrid] {
        let lines = text.components(separatedBy: "\n")
        var result: [ChordGrid] = []
        var index = 0
        while index + letters.count <= lines.count {
            if let grid = parseRun(lines, startingAt: index) {
                result.append(grid)
                index += letters.count
            } else {
                index += 1
            }
        }
        return result
    }

    /// The first grid in a fenced code block's content, `nil` if it is not a
    /// chord grid.
    static func grid(in text: String) -> ChordGrid? {
        grids(in: text).first
    }

    // MARK: - Internals

    /// One parsed string line.
    private struct LineParse {
        let letter: Character
        let fret: Int?    // nil = muted
        let finger: Int?  // 1…4
        let muted: Bool   // the token was literally `x`
    }

    /// Try to read five grid lines starting at `start`.
    private static func parseRun(_ lines: [String], startingAt start: Int) -> ChordGrid? {
        var parsed: [LineParse] = []
        parsed.reserveCapacity(letters.count)
        for offset in 0..<letters.count {
            guard let line = parseLine(lines[start + offset], expecting: letters[offset]) else {
                return nil
            }
            parsed.append(line)
        }
        var frets = parsed.map { $0.muted ? nil : $0.fret }
        var unplayableDrone: Int?
        // The drone cannot be fretted 1–4: keep what the lesson printed for
        // reporting, render it muted.
        if let drone = frets.last, let value = drone,
           value > 0, value < TablatureDocument.droneFirstFret {
            unplayableDrone = value
            frets[frets.count - 1] = nil
        }
        return ChordGrid(
            frets: frets,
            fingers: parsed.map(\.finger),
            rawLines: Array(lines[start..<start + letters.count]),
            unplayableDroneFret: unplayableDrone)
    }

    /// Parse one line, or `nil` when it is not the expected string's grid line.
    private static func parseLine(_ raw: String, expecting letter: Character) -> LineParse? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        // Tolerate the stray leading `i` corruption (ban-ex1).
        if text.first == "i", let second = text.dropFirst().first,
           "DBGg".contains(second) {
            text = String(text.dropFirst())
        }
        guard text.first == letter else { return nil }

        // The fret token lives before any `│` column marker, and outside
        // parentheses (annotations like "(or 7)" are prose, not frets).
        let beforeBar = text.components(separatedBy: "│").first ?? text
        let stripped = removingParentheses(beforeBar)

        // The fret token lives in the line's rule window: the dash run that
        // follows the string letter, nothing more (ban-3pc.5 NIT 5).
        let tokens = fretTokens(inWindow: stripped.dropFirst())
        guard tokens.count == 1 else { return nil }

        let fret: Int?
        let muted: Bool
        if tokens[0] == "x" {
            fret = nil
            muted = true
        } else {
            guard let value = Int(tokens[0]), value >= 0,
                  value <= TablatureFretting.maxFret else { return nil }
            fret = value
            muted = false
        }
        return LineParse(letter: letter, fret: fret, finger: finger(in: text), muted: muted)
    }

    /// The fret tokens inside a line's rule window.
    ///
    /// The window is the maximal run of rule characters (`─`, `-`) and fret
    /// characters (digits, `x`/`X`) starting right after the string letter. It
    /// has to end at whitespace or the end of the pre-bar text: a run stopped
    /// by anything else (`2/4`, `4p2`) carries tab markup, so nothing is a grid
    /// fret and the line is rejected.
    ///
    /// Counting tokens only inside that window — rather than over the whole
    /// line, as before — lets an un-parenthesised numeric annotation
    /// (`D ─2── 3rd fret`) read as the single fret it states, while roll lines
    /// like `D ─0─0─0─0─` still fail on their token count
    /// (ban-3pc.5 NIT 5). The paren and `│` trimming above stays, so both the
    /// original `(or 7)` form and the plain one parse.
    private static func fretTokens(inWindow text: Substring) -> [String] {
        // The lessons pad the rule: `D ─2──` leaves a space after the letter.
        var start = text.startIndex
        while start < text.endIndex, text[start].isWhitespace {
            start = text.index(after: start)
        }
        var end = start
        while end < text.endIndex {
            let character = text[end]
            let inWindow = character == "─" || character == "-"
                || character.isNumber || character == "x" || character == "X"
            guard inWindow else { break }
            end = text.index(after: end)
        }
        if end < text.endIndex, !text[end].isWhitespace { return [] }

        var tokens: [String] = []
        var number = ""
        for character in text[start..<end] {
            if character.isNumber {
                number.append(character)
                continue
            }
            if !number.isEmpty { tokens.append(number); number = "" }
            if character == "x" || character == "X" { tokens.append("x") }
        }
        if !number.isEmpty { tokens.append(number) }
        return tokens
    }

    /// Index/middle/ring/pinky words anywhere in the line (the lessons print
    /// them in parentheses or after the `│`, e.g. "│ Middle finger, 1st fret").
    private static func finger(in text: String) -> Int? {
        let words = Set(text.lowercased()
            .split(whereSeparator: { !$0.isLetter })
            .map(String.init))
        if words.contains("index") { return 1 }
        if words.contains("middle") { return 2 }
        if words.contains("ring") { return 3 }
        if words.contains("pinky") { return 4 }
        return nil
    }

    /// Drop balanced `( … )` spans.
    private static func removingParentheses(_ text: String) -> String {
        var result = ""
        var depth = 0
        for character in text {
            switch character {
            case "(": depth += 1
            case ")": if depth > 0 { depth -= 1 }
            default: if depth == 0 { result.append(character) }
            }
        }
        return result
    }
}

// MARK: - Diagram from a grid

extension ChordDiagram {

    /// A diagram constructed directly from a lesson grid, for grids the
    /// catalogue does not name. No barres are inferred (the grid only prints
    /// positions); the window floats up the neck only when the grid needs it,
    /// and is derived from both ends of the printed fret range so a mixed
    /// low/high grid still draws every dot on a row (ban-3pc.5 MINOR 1).
    init?(grid: ChordGrid, key: String = "grid", title: String = "Chord") {
        let positions: [ChordStringPosition] = zip(grid.frets, grid.fingers).map { fret, finger in
            guard let fret else { return .muted }
            return fret == 0 ? .open : .fret(fret, finger: finger)
        }
        let window = Self.window(forFretted: grid.frets.compactMap { $0 }.filter { $0 > 0 })
        self.init(key: key, title: title, positions: positions,
                  startFret: window.startFret, windowFrets: window.windowFrets)
    }
}
