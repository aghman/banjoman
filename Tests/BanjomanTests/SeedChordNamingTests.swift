import XCTest
@testable import Banjoman

/// Chord names in the Chords module must agree with the notes the printed
/// grids sound in Open G (ban-3pc.4).
///
/// `ChordDiagramView` renders a grid exactly as written (the ban-3pc.3
/// contract), so a chord name or fret that does not match the grid is a
/// content defect, not a rendering bug. These checks recompute the pitches
/// from the shipped `seed_data.json` instead of comparing the lesson's prose
/// with another hand-written string, so a future edit that re-breaks a label
/// fails here.
final class SeedChordNamingTests: XCTestCase {

    // MARK: - Helpers

    private func lesson(module: String, id: String) throws -> SeedData.Lesson {
        let modules = try SeedDataLoader.bundled().load().modules
        let found = modules.first { $0.id == module }?
            .lessons.first { $0.id == id }
        return try XCTUnwrap(found, "seed lesson \(module)/\(id) is missing")
    }

    private func markdown(_ module: String, _ id: String) throws -> String {
        try XCTUnwrap(try lesson(module: module, id: id).contentMarkdown,
                      "lesson \(module)/\(id) has no markdown")
    }

    private func diagram(_ grid: ChordGrid) throws -> ChordDiagram {
        try XCTUnwrap(ChordDiagram(grid: grid), "grid does not describe a playable diagram")
    }

    /// Pitch class of a note name, sharps only (`C` = 0, `G` = 7).
    private func pitchClass(_ name: String) -> Int? {
        switch name {
        case "C": return 0
        case "C#": return 1
        case "D": return 2
        case "D#": return 3
        case "E": return 4
        case "F": return 5
        case "F#": return 6
        case "G": return 7
        case "G#": return 8
        case "A": return 9
        case "A#": return 10
        case "B": return 11
        default: return nil
        }
    }

    /// `| G (7th, D-shape) | …` entries of the up-the-neck practice chart.
    private struct PracticeEntry {
        let chord: String
        let fret: Int
        let shape: String
    }

    private func practiceEntries(in text: String) throws -> [PracticeEntry] {
        let pattern = #"^([A-G][#b]?)\s*\((\d+)(?:st|nd|rd|th),\s*(D-shape|F-shape)\)$"#
        let regex = try NSRegularExpression(pattern: pattern)
        var entries: [PracticeEntry] = []
        // The bar chart is one line of `| chord (fret, shape) |` cells; split
        // each such line on the cell separators so a cell that names no shape
        // (D7) is skipped. Splitting the whole document would leave the code
        // fence's ``` attached to the first cell.
        for line in text.components(separatedBy: .newlines) where line.contains("|") {
            for cell in line.components(separatedBy: "|") {
                let trimmed = cell.trimmingCharacters(in: .whitespaces)
                let source = trimmed as NSString
                guard let match = regex.firstMatch(in: trimmed,
                                                   range: NSRange(location: 0, length: source.length))
                else { continue }
                entries.append(PracticeEntry(
                    chord: source.substring(with: match.range(at: 1)),
                    fret: try XCTUnwrap(Int(source.substring(with: match.range(at: 2)))),
                    shape: source.substring(with: match.range(at: 3))))
            }
        }
        XCTAssertFalse(entries.isEmpty, "the practice chart should name movable shapes")
        return entries
    }

    // MARK: - Barre whose chord name contradicted its pitches

    /// `| Full 5th fret barre = D major |` sounds C–E–G, i.e. C major.
    func testFullFifthFretBarreSoundsAndIsNamedCMajor() throws {
        let text = try markdown("chords", "up-the-neck-chords")
        let grids = ChordGridParser.grids(in: text)
        XCTAssertEqual(grids.count, 2, "the lesson prints two movable-shape grids")

        let barre = try diagram(grids[0])
        XCTAssertEqual(barre.gridFrets, [5, 5, 5, 5, 5], "all five strings barred at fret 5")
        XCTAssertEqual(barre.pitchClasses(), [0, 4, 7], "C E G — C major, not D major")

        XCTAssertTrue(text.contains("C major"), "the lesson must name the C major chord")
        XCTAssertFalse(text.contains("Full 5th fret barre = D major."),
                       "the old D major label is what the pitches contradict")
        XCTAssertEqual(try XCTUnwrap(ChordCatalog.named("d-5th-fret-barre")).title,
                       "C Major (5th Fret Barre)",
                       "the diagram caption follows the content fix")
    }

    /// `| Barre at 7th fret = E major |` sounds D–F#–A with the open G drone.
    func testD_TuningSeventhFretBarreSoundsAndIsNamedDMajor() throws {
        let text = try markdown("chords", "up-the-neck-chords")
        let grids = ChordGridParser.grids(in: text)
        XCTAssertEqual(grids.count, 2)

        let shape = try diagram(grids[1])
        XCTAssertEqual(shape.gridFrets, [7, 7, 7, 7, 0], "strings 1–4 barred, drone open")
        let classes = shape.pitchClasses()
        XCTAssertTrue(classes.isSuperset(of: [2, 6, 9]), "D F# A — D major")
        XCTAssertFalse(classes.isSuperset(of: [4, 8, 11]),
                       "E major's E G# B are not in the sounded notes")

        XCTAssertTrue(text.contains("sounds D major"), "the lesson must name D major")
        XCTAssertFalse(text.contains("Barre at 7th fret = E major."),
                       "the old E major label is what the pitches contradict")
    }

    // MARK: - D-shape drone and movable list

    /// The D-shape grid printed the drone at fret 2, below its 5th-fret peg.
    func testDShapeGridDoesNotFretTheDroneBelowItsPeg() throws {
        let text = try markdown("chords", "bare-chords")
        let grids = ChordGridParser.grids(in: text)
        XCTAssertEqual(grids.count, 2, "F-shape and D-shape grids")

        let dShape = grids[1]
        XCTAssertEqual(dShape.frets, [2, 3, 2, 4, nil], "the shape itself is unchanged")
        XCTAssertNil(dShape.frets[4], "the drone is not sounded")
        XCTAssertNil(dShape.unplayableDroneFret,
                     "the seed no longer prints a fret the instrument does not have")
        XCTAssertTrue(dShape.rawLines[4].contains("x"),
                      "the drone line must print the mute marker, not fret 2")

        // The D-shape root is on the 2nd string one fret above the barre:
        // barre 2 = D, barre 7 = G (not the old E/F#/G/B list). The derived
        // pitches below are the guard; the prose checks catch wording drift.
        let base = try diagram(dShape)
        for (fret, note) in [(2, "D"), (4, "E"), (5, "F"), (7, "G"), (9, "A")] {
            let moved = try XCTUnwrap(base.shifted(by: fret - 2))
            let root = try XCTUnwrap(moved.soundingNotes().first { $0.string == 2 })
            let expected = try XCTUnwrap(pitchClass(note))
            XCTAssertEqual(root.midi % 12, expected,
                           "D-shape at barre \(fret) should sound \(note) on string 2")
        }
        XCTAssertTrue(text.contains("- 2nd fret = D"))
        XCTAssertTrue(text.contains("- 7th fret = G"))
        XCTAssertFalse(text.contains("- 2nd fret = E"))
        XCTAssertFalse(text.contains("- 9th fret = B"))
    }

    // MARK: - Practice chart

    /// Every `| Chord (fret, shape) |` names the chord its shape sounds at
    /// that fret, measured from the root string the shape documents.
    func testUpTheNeckPracticeChartNamesMatchTheirFrets() throws {
        let text = try markdown("chords", "up-the-neck-chords")
        let entries = try practiceEntries(in: text)
        XCTAssertEqual(entries.count, 3, "G, C and G name a movable shape; D7 is open")
        XCTAssertTrue(text.contains("D7 (open)"), "the chart's D7 is the open shape")

        for entry in entries {
            let key = entry.shape == "D-shape" ? "d-shape-barre" : "f-shape-barre"
            let base = try XCTUnwrap(ChordCatalog.named(key))
            // The chart numbers the shape's position: the D-shape's barre
            // (1st string) and the F-shape's barre/root (4th string).
            let positionString = entry.shape == "D-shape" ? 1 : 4
            let baseFret = try XCTUnwrap(base.fret(for: positionString))
            let moved = try XCTUnwrap(base.shifted(by: entry.fret - baseFret),
                                      "\(entry.shape) at fret \(entry.fret) leaves the neck")
            // The whole sounded triad, not just the root string: a shape that
            // sounds a dominant seventh must not pass as a major chord.
            let named = try XCTUnwrap(ChordCatalog.named(entry.chord))
            XCTAssertTrue(moved.corePitchClasses().isSuperset(of: named.pitchClasses()),
                          "| \(entry.chord) (\(entry.fret)th, \(entry.shape)) | sounds "
                          + "\(moved.corePitchClasses())")
            // D-shape: root on the 2nd string. F-shape: root on the 4th.
            let rootString = entry.shape == "D-shape" ? 2 : 4
            let root = try XCTUnwrap(moved.soundingNotes().first { $0.string == rootString },
                                     "\(entry.shape) has no sound on string \(rootString)")
            let expected = try XCTUnwrap(pitchClass(entry.chord))
            XCTAssertEqual(root.midi % 12, expected,
                           "| \(entry.chord) (\(entry.fret)th, \(entry.shape)) | sounds \(root.name)")
        }

        XCTAssertFalse(text.contains("12th, D-shape"), "12th D-shape sounds C, not G")
        XCTAssertFalse(text.contains("17th, F-shape"), "17th F-shape sounds G, not C")
    }

    /// The old F-shape grid sounded G7, not F major; the corrected F-position
    /// grid sounds F A C and moves to G at the 5th and C at the 10th.
    func testFShapeGridIsAMajorShapeAndMovesCorrectly() throws {
        let text = try markdown("chords", "bare-chords")
        let grids = ChordGridParser.grids(in: text)
        XCTAssertEqual(grids.count, 2)

        let f = try diagram(grids[0])
        XCTAssertEqual(f.gridFrets, [3, 1, 2, 3, nil], "F position: 3-1-2-3, drone muted")
        XCTAssertEqual(f.corePitchClasses(), [5, 9, 0], "F A C — F major, not G7")
        XCTAssertEqual(ChordCatalog.diagram(matching: grids[0])?.key, "f-shape-barre",
                       "the catalogue mirrors the printed grid")

        let atG = try XCTUnwrap(f.shifted(by: 2))
        XCTAssertEqual(atG.corePitchClasses(), [7, 11, 2], "5th fret: G B D — G major")
        let atC = try XCTUnwrap(f.shifted(by: 7))
        XCTAssertEqual(atC.corePitchClasses(), [0, 4, 7], "10th fret: C E G — C major")
    }

    /// The quiz asked the same wrong facts; its answers follow the content.
    func testQuizAnswersFollowTheCorrectedContent() throws {
        let quiz = try lesson(module: "chords", id: "up-the-neck-chords").quiz
        XCTAssertEqual(quiz.count, 3)
        XCTAssertEqual(quiz[0].answer, "C major",
                       "a full barre at the 5th fret is C major")
        XCTAssertEqual(quiz[2].answer, "7",
                       "a G chord from the D-shape sits at the 7th fret")
    }
}
