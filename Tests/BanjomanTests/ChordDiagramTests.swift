import XCTest
@testable import Banjoman

/// Chord diagram components (ban-3pc.3).
///
/// The acceptance criterion — "all chords referenced by seeded lessons render
/// correctly" — is proven in two directions:
///
/// - every five-line chord grid printed inside the bundled `seed_data.json`
///   parses and resolves to the named catalogue diagram;
/// - every catalogue diagram is actually referenced by a seeded lesson, so no
///   entry is a guess that the content never asks for.
///
/// "Render correctly" is then pinned where rendering can be measured without a
/// window: the normalized `ChordDiagramLayout` numbers (columns 5th→1st, row
/// windows that float up the neck, barre capsules, open/mute markers) and the
/// real CoreGraphics geometry the `Shape`s emit through `ChordDiagramMap`.
/// The `i`-prefix corruption in the seed file (ban-ex1) is parsed around on
/// purpose — the renderer must not depend on a content fix.
@MainActor
final class ChordDiagramTests: XCTestCase {

    // MARK: - Helpers

    /// The bundled seed content, the same file the app learns from.
    private func seededLessons() throws -> [SeedData.Module] {
        let modules = try XCTUnwrap(LearningViewModel.bundledSeedData()?.modules,
                                    "bundled seed_data.json unreadable")
        XCTAssertFalse(modules.isEmpty)
        return modules
    }

    /// Every chord grid in the bundle, tagged with its lesson.
    private struct FoundGrid {
        let moduleID: String
        let lessonID: String
        let grid: ChordGrid
    }

    private func allGrids(in modules: [SeedData.Module]) -> [FoundGrid] {
        var found: [FoundGrid] = []
        for module in modules {
            for lesson in module.lessons {
                for grid in ChordGridParser.grids(in: lesson.contentMarkdown ?? "") {
                    found.append(FoundGrid(moduleID: module.id,
                                           lessonID: lesson.id, grid: grid))
                }
            }
        }
        return found
    }

    private func frets(_ values: [Int?]) -> [Int?] { values }

    private func label(_ grid: ChordGrid) -> String {
        grid.rawLines.map { "'\($0)'" }.joined(separator: " / ")
    }

    // MARK: - Parser

    func testParserReadsAnnotatedGrid() throws {
        let text = """
        # C Major
        i```
        iD ─2── (index)
        iB ─1── (middle)
        iG ─0──
        iD ─2── (ring)
        g ─0──
        i```
        """
        let grids = ChordGridParser.grids(in: text)
        XCTAssertEqual(grids.count, 1, "one grid, fence markers and stray i ignored")
        let grid = try XCTUnwrap(grids.first)
        XCTAssertEqual(grid.frets, frets([2, 1, 0, 2, 0]))
        XCTAssertEqual(grid.fingers, [1, 2, nil, 3, nil])
        XCTAssertNil(grid.unplayableDroneFret)
    }

    func testParserRejectsTabAndProgressionBlocks() throws {
        // Multi-fret roll lines, empty run lines, chord-chart bars and prose
        // are not chord grids.
        let roll = """
        iD ─0─0─0─0─│ T I T I (thumb-index-thumb-index)
        ig ─0─────0─────│ Thumb + index alternating
        """
        XCTAssertNil(ChordGridParser.grid(in: roll))

        let chart = "| G (Forward) | C (Backward) | D7 (Alt Thumb) | G (Index Lead) |"
        XCTAssertNil(ChordGridParser.grid(in: chart))

        let empty = """
        iD ───────────│
        iB ───────────│
        iG ─0──0──────│
        iD ───────────│
        ig ─0─0────0─0─│
        """
        XCTAssertNil(ChordGridParser.grid(in: empty))

        // Four lines in grid shape are not five.
        let partial = """
        D ───0───│
        B ───0───│
        G ───0───│
        D ───0───│
        """
        XCTAssertNil(ChordGridParser.grid(in: partial))
    }

    func testParserIgnoresParenthesisedAlternatives() throws {
        // `g ───0── (or 7)` sounds open; the "(or 7)" is prose, not a token.
        let text = """
        D ───7──
        B ───7──
        G ───7──
        D ───7──
        g ───0── (or 7)
        """
        let grid = try XCTUnwrap(ChordGridParser.grid(in: text))
        XCTAssertEqual(grid.frets, frets([7, 7, 7, 7, 0]))
    }

    func testParserNormalisesUnplayableDroneFret() throws {
        // D-shape barre lesson prints `g ────2──`; the drone has no frets 1–4.
        let text = """
        iD ────2── (index)
        iB ────3── (middle)
        iG ────2── (index, barre)
        iD ────4── (pinky)
        g ────2── (index, barre)
        """
        let grid = try XCTUnwrap(ChordGridParser.grid(in: text))
        XCTAssertEqual(grid.frets, frets([2, 3, 2, 4, nil]),
                       "drone 1–4 renders muted, the position cannot exist")
        XCTAssertEqual(grid.unplayableDroneFret, 2, "the printed value is still reported")
    }

    func testGridWithMuteMarkerParses() throws {
        let text = """
        iD ────5── (pinky)
        iB ────3── (index, barre 3rd fret)
        iG ────4── (middle)
        iD ────3── (index, barre)
        g ────x── (mute or open)
        """
        let grid = try XCTUnwrap(ChordGridParser.grid(in: text))
        XCTAssertEqual(grid.frets, frets([5, 3, 4, 3, nil]))
        XCTAssertEqual(grid.fingers, [4, 1, 2, 1, nil],
                       "the mute annotation names no finger")
    }

    // MARK: - Model validation

    func testDiagramRejectsImpossiblePositions() {
        // Drone fretted 1–4 cannot exist.
        XCTAssertNil(ChordDiagram(key: "bad", title: "bad",
                                  positions: [.open, .open, .open, .open, .fret(3, finger: 1)]))
        // Frets beyond the neck.
        XCTAssertNil(ChordDiagram(key: "bad", title: "bad",
                                  positions: [.fret(23, finger: 1), .open, .open, .open, .open]))
        XCTAssertNotNil(ChordDiagram(key: "ok", title: "ok",
                                     positions: [.fret(22, finger: 4), .open, .open, .open, .open]))
        // Finger zero is not a finger.
        XCTAssertNil(ChordDiagram(key: "bad", title: "bad",
                                  positions: [.fret(2, finger: 0), .open, .open, .open, .open]))
        // A barre that leaves the string set.
        XCTAssertNil(ChordDiagram(key: "bad", title: "bad",
                                  positions: [.open, .open, .open, .open, .open],
                                  barres: [ChordBarre(fret: 3, strings: 4...6, finger: 1)]))
    }

    func testSoundingPitchesMatchTheNamedChords() {
        // Faithful to the printed grids, which sometimes include open-string
        // colour: the lessons' Gm/Em grids sound the minor seventh too.
        func classes(_ key: String) -> Set<Int> {
            ChordCatalog.named(key)!.pitchClasses()
        }
        XCTAssertEqual(classes("g"), [7, 11, 2], "G B D")
        XCTAssertEqual(classes("c"), [0, 4, 7], "C E G")
        XCTAssertEqual(classes("gm"), [7, 10, 2, 5], "G Bb D + open-string F (a Gm7 voicing)")
        XCTAssertEqual(classes("em"), [4, 7, 11, 2], "E G B + open-string D (an Em7 voicing)")
        XCTAssertEqual(classes("g7"), [7, 11, 2, 5], "G B D F")

        // D7: the four long strings are root, fifth and flat seventh —
        // the voicing the lesson grid prints; the open drone adds colour.
        let d7 = ChordCatalog.named("d7")!
        XCTAssertEqual(d7.corePitchClasses(), [2, 9, 0], "D A C on strings 1–4")
        XCTAssertTrue(d7.pitchClasses().isSuperset(of: [2, 9, 0]))
        // The "A Minor" (F-shape minor variant) grid is catalogued exactly as
        // printed; its pitch naming is seed content (ban-ex1), not asserted.
        XCTAssertEqual(ChordCatalog.named("am")!.gridFrets, frets([5, 4, 3, 4, nil]))
    }

    func testNoteNamesMatchTabModelDerivation() {
        // Open 1st string is D4; fret 2 raises it to E4. Derived from the
        // BanjoString note name, never from the rounded frequency.
        let c = ChordCatalog.named("c")!
        let notes = Dictionary(uniqueKeysWithValues: c.soundingNotes().map { ($0.string, $0.name) })
        XCTAssertEqual(notes[1], "E4")
        XCTAssertEqual(notes[2], "C4")
        XCTAssertEqual(notes[3], "G3")
        XCTAssertEqual(notes[4], "E3")
        XCTAssertEqual(notes[5], "G4")
    }

    // MARK: - Acceptance: seeded chords all render

    func testEverySeededChordGridResolvesToCatalogueDiagram() throws {
        let modules = try seededLessons()
        let found = allGrids(in: modules)

        // The exact grids the lessons print (11 in the Chords module, the
        // G/C examples in Reading Tablature). A silent parse failure here
        // would make the coverage assertion vacuous, so count first.
        XCTAssertEqual(found.count, 13, "seed grids: \(found.map(\.lessonID))")
        XCTAssertEqual(found.filter { $0.moduleID == "chords" }.count, 11)

        for item in found {
            let known = ChordCatalog.diagram(matching: item.grid)
            XCTAssertNotNil(known, """
            \(item.moduleID)/\(item.lessonID): grid has no catalogue diagram — \(label(item.grid))
            """)
            // And the rendering branch in MarkdownBlockView resolves it too.
            let codeText = item.grid.rawLines.joined(separator: "\n")
            let rendered = ChordCatalog.diagram(forGridText: codeText)
            XCTAssertEqual(rendered?.key, known?.key,
                           "inline resolution must reach the same diagram: \(label(item.grid))")
            XCTAssertEqual(rendered?.matches(grid: item.grid), true)
        }
    }

    func testEveryCatalogueDiagramIsSeededAndDrawsItsGrid() throws {
        let modules = try seededLessons()
        let grids = allGrids(in: modules).map(\.grid)
        let gridFrets = grids.map(\.frets)

        for diagram in ChordCatalog.all {
            XCTAssertTrue(gridFrets.contains(diagram.gridFrets),
                          "catalogue entry \(diagram.key) is not referenced by any seeded lesson grid")
            // Positions are five, and the drone obeys the instrument rule.
            XCTAssertEqual(diagram.positions.count, 5)
            if case let .fret(fret, _) = diagram.position(string: 5) {
                XCTAssertGreaterThanOrEqual(fret, TablatureDocument.droneFirstFret)
            }
        }

        // Named diagrams resolve by lesson wording, not only by fret pattern.
        XCTAssertNotNil(ChordCatalog.named("G Major"))
        XCTAssertNotNil(ChordCatalog.named("open G"))
        XCTAssertNotNil(ChordCatalog.named("D7"))
        XCTAssertNotNil(ChordCatalog.named("F-Shape Barre"))
        XCTAssertNil(ChordCatalog.named("Abdim7"))
    }

    func testPerLessonDiagramSets() throws {
        let modules = try seededLessons()
        let expected: [String: Int] = [
            "open-g-chords": 3,          // G, C, D7
            "bare-chords": 2,            // F-shape, D-shape
            "minr-seventh-chords": 4,    // Gm, Em, Am, G7
            "up-the-neck-chords": 2,     // 5th-fret barre, D-Tuning shape
            "chord-melody-basics": 0,    // roll tab only — no grids
            "cripple-crek": 0,           // songs are multi-token tab
        ]
        for module in modules where module.id == "chords" || module.id == "songs" {
            for lesson in module.lessons {
                guard let want = expected[lesson.id] else { continue }
                XCTAssertEqual(ChordCatalog.diagrams(in: lesson.contentMarkdown ?? "").count, want,
                               "lesson \(lesson.id)")
            }
        }
    }

    // MARK: - Layout geometry

    func testColumnsRunFifthStringToFirst() {
        let layout = ChordDiagramLayout(diagram: ChordCatalog.named("g")!)
        XCTAssertEqual(layout.x(string: 5), 0, accuracy: 1e-9)
        XCTAssertEqual(layout.x(string: 4), 0.25, accuracy: 1e-9)
        XCTAssertEqual(layout.x(string: 3), 0.5, accuracy: 1e-9)
        XCTAssertEqual(layout.x(string: 2), 0.75, accuracy: 1e-9)
        XCTAssertEqual(layout.x(string: 1), 1, accuracy: 1e-9)
    }

    func testCNutPositionDotsAndMarkers() {
        let c = ChordCatalog.named("c")!
        let layout = ChordDiagramLayout(diagram: c)
        // Rows: marker band 0.20, five rows of 0.16 each.
        XCTAssertEqual(layout.y(wire: 0), 0.20, accuracy: 1e-9)
        XCTAssertEqual(layout.y(wire: 5), 1.0, accuracy: 1e-9)

        // Dots: strings 1, 2, 4 at frets 2, 1, 2 with lesson finger numbers.
        let dots = Dictionary(uniqueKeysWithValues: layout.dots.map { ($0.string, $0) })
        XCTAssertEqual(Set(dots.keys), [1, 2, 4])
        XCTAssertEqual(dots[1]?.fret, 2)
        XCTAssertEqual(dots[1]?.y ?? -1, 0.44, accuracy: 1e-9, "centre of fret-2 row")
        XCTAssertEqual(dots[1]?.finger, 1)
        XCTAssertEqual(dots[2]?.fret, 1)
        XCTAssertEqual(dots[2]?.y ?? -1, 0.28, accuracy: 1e-9)
        XCTAssertEqual(dots[2]?.finger, 2)
        XCTAssertEqual(dots[4]?.finger, 3)

        // Open strings 3 and 5 get ○ markers above the nut, none get ✕.
        let markers = Dictionary(uniqueKeysWithValues: layout.markers.map { ($0.string, $0.kind) })
        XCTAssertEqual(Set(markers.keys), [3, 5])
        XCTAssertEqual(markers[3], .open)
        XCTAssertEqual(markers[5], .open)
        XCTAssertNil(markers[1], "a fretted string carries a dot, not a marker")
    }

    func testFloatingWindowAnchorsAndLabelsUpTheNeck() throws {
        let e = ChordCatalog.named("d-tuning-shape")!  // startFret 4
        let layout = ChordDiagramLayout(diagram: e)
        XCTAssertEqual(layout.firstFretLabel, "4")
        // Fret 7 is the fourth displayed row: top wire is fret 3 at y = 0.20.
        let dot = try XCTUnwrap(layout.dots.first { $0.string == 1 })
        XCTAssertEqual(dot.y, 0.76, accuracy: 1e-9, "fret 7 centre in a window from fret 4")
        // The drone is open, not fretted: marker above the window.
        XCTAssertEqual(layout.markers.map(\.string), [5])
        // Its column begins at the 5th-fret wire, not at the top wire.
        XCTAssertEqual(layout.droneLineTopY, layout.y(wire: 5), accuracy: 1e-9)
        XCTAssertGreaterThan(layout.y(wire: 5), layout.y(wire: 3))
    }

    func testNutGridDroneLineStartsAtItsPegWire() {
        let g = ChordDiagramLayout(diagram: ChordCatalog.named("g")!)
        // Window 1–5: the drone line only exists at/below the 5th-fret wire,
        // which is the grid bottom — frets 1–4 are not drawn for it.
        XCTAssertEqual(g.droneLineTopY, 1.0, accuracy: 1e-9)
        // A window from fret 6 shows the drone over its full height.
        let up = ChordDiagramLayout(startFret: 6, windowFrets: 5,
                                    gridFrets: [7, 7, 7, 7, 6],
                                    fingers: [1, 1, 1, 1, 1], barres: [])
        XCTAssertEqual(up.droneLineTopY, up.y(wire: 5), accuracy: 1e-9)
        XCTAssertEqual(up.y(wire: 5), 0.20, accuracy: 1e-9,
                       "at fret 6 the drone spans the whole grid")
        XCTAssertEqual(up.firstFretLabel, "6")
    }

    func testBarreCapsuleSpansItsStringsAtItsFret() throws {
        let f = ChordCatalog.named("F-Shape Barre")!
        let layout = ChordDiagramLayout(diagram: f)
        XCTAssertEqual(layout.barreRects.count, 1)
        let barre = try XCTUnwrap(layout.barreRects.first)
        // Strings 2…4 at fret 3 → x from 0.25−0.10 to 0.75+0.10; row centre 0.60.
        XCTAssertEqual(barre.rect.minX, 0.15, accuracy: 1e-9)
        XCTAssertEqual(barre.rect.maxX, 0.85, accuracy: 1e-9)
        XCTAssertEqual(barre.rect.midY, 0.60, accuracy: 1e-9)
        // The drone sits outside the capsule and reads muted.
        XCTAssertFalse(barre.rect.contains(CGPoint(x: layout.x(string: 5), y: barre.rect.midY)))
        XCTAssertEqual(layout.markers.filter { $0.kind == .muted }.map(\.string), [5])
    }

    func testMovedBarreShapeShiftsEveryPosition() throws {
        // "Movable shape: 5th fret = G" — the F-shape from fret 3 up two.
        let f = ChordCatalog.named("F-Shape Barre")!
        let atG = try XCTUnwrap(f.shifted(by: 2))
        XCTAssertEqual(atG.gridFrets, frets([7, 5, 6, 5, nil]))
        XCTAssertEqual(atG.barres.first?.fret, 5)
        XCTAssertEqual(atG.startFret, 3)

        // A shape with a fretted drone cannot descend below its peg.
        let d = ChordCatalog.named("d-5th-fret-barre")!
        XCTAssertNil(d.shifted(by: -1), "drone fret 4 does not exist")
        XCTAssertNotNil(d.shifted(by: 15))
        XCTAssertNil(d.shifted(by: 18), "fret 23 is past the neck")
    }

    // MARK: - Shapes emit real geometry

    func testGridShapeDrawsSixRowsAndFiveColumns() {
        let c = ChordCatalog.named("c")!
        let map = ChordDiagramMap.make(rect: CGRect(x: 0, y: 0, width: 100, height: 200),
                                       layout: ChordDiagramLayout(diagram: c))
        let path = ChordGridShape(map: map).path(in: CGRect(x: 0, y: 0, width: 100, height: 200))
        let box = path.cgPath.boundingBox
        // Six wires + four full strings + one short drone line.
        var moves = 0, strokes = 0
        path.cgPath.applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint: moves += 1
            case .addLineToPoint: strokes += 1
            default: break
            }
        }
        XCTAssertEqual(moves, 11, "6 fret rows + 5 string columns")
        XCTAssertEqual(strokes, 11)
        // Independent recomputation of the map's plot rect and row spacing.
        let plot = CGRect(x: 10, y: 8, width: 84, height: 160)
        let wire0 = plot.minY + 0.20 * plot.height
        let wire5 = plot.maxY
        XCTAssertEqual(box.minX, plot.minX, accuracy: 0.01)
        XCTAssertEqual(box.maxX, plot.maxX, accuracy: 0.01)
        XCTAssertEqual(box.minY, wire0, accuracy: 0.01, "top fret wire")
        XCTAssertEqual(box.maxY, wire5, accuracy: 0.01, "fifth fret wire (drone peg line)")
    }

    func testDotsShapeCentresOnLayoutDots() {
        let c = ChordCatalog.named("c")!
        let rect = CGRect(x: 0, y: 0, width: 100, height: 200)
        let map = ChordDiagramMap.make(rect: rect, layout: ChordDiagramLayout(diagram: c))
        let dots = ChordDotsShape(map: map).path(in: rect)
        // Outer dots: string 1 at x=1, string 4 at x=0.25, rows 0.28…0.44.
        let box = dots.cgPath.boundingBox
        let radius = map.dotDiameter / 2
        XCTAssertEqual(box.minX, map.point(x: 0.25, y: 0.44).x - radius, accuracy: 0.01)
        XCTAssertEqual(box.maxX, map.point(x: 1.0, y: 0.44).x + radius, accuracy: 0.01)
        XCTAssertEqual(box.minY, map.point(x: 1.0, y: 0.28).y - radius, accuracy: 0.01)
        XCTAssertEqual(box.maxY, map.point(x: 0.25, y: 0.44).y + radius, accuracy: 0.01)
        XCTAssertGreaterThan(radius, 0, "dots are visible at the default size")
    }

    func testNutShapeOnlyWhenGridStartsAtFretOne() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 200)
        let gMap = ChordDiagramMap.make(rect: rect,
                                        layout: ChordDiagramLayout(diagram: ChordCatalog.named("g")!))
        XCTAssertFalse(ChordNutShape(map: gMap).path(in: rect).cgPath.boundingBox.isNull,
                       "a nut-position grid draws the nut")
        let eMap = ChordDiagramMap.make(rect: rect,
                                        layout: ChordDiagramLayout(diagram: ChordCatalog.named("d-tuning-shape")!))
        XCTAssertTrue(ChordNutShape(map: eMap).path(in: rect).cgPath.boundingBox.isNull,
                      "a floating grid has no nut — labelling one would mislead")
    }

    // MARK: - View contracts

    func testViewsHoldNoState() {
        let view = ChordDiagramView(diagram: ChordCatalog.named("g")!)
        XCTAssertEqual(Mirror(reflecting: view).children.compactMap(\.label),
                       ["diagram", "theme", "showsCaption"],
                       "ChordDiagramView must not hold view-local state")
        let block = ChordDiagramInlineBlock(diagram: view.diagram, code: "D ─0──")
        XCTAssertEqual(Mirror(reflecting: block).children.compactMap(\.label),
                       ["diagram", "code", "theme"],
                       "ChordDiagramInlineBlock must not hold view-local state")
    }

    func testStringLettersRunDroneToFirst() {
        XCTAssertEqual(ChordDiagramView.stringLabels, ["g", "D", "G", "B", "D"])
    }

    func testAccessibilitySummaryDescribesTheFretting() {
        let c = ChordCatalog.named("c")!
        let view = ChordDiagramView(diagram: c)
        let summary = view.accessibilitySummary
        XCTAssertTrue(summary.contains("C Major chord"))
        XCTAssertTrue(summary.contains("string 1 fret 2"))
        XCTAssertTrue(summary.contains("string 3 open"))
        let f = ChordDiagramView(diagram: ChordCatalog.named("F-Shape Barre")!)
        XCTAssertTrue(f.accessibilitySummary.contains("string 5 muted"))
    }
}
