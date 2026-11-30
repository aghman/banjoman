import Foundation

/// Every chord the seeded lessons reference, as a diagram (ban-3pc.3).
///
/// The catalogue is data, not theory: each entry reproduces the fret grid the
/// lesson prints (same frets, same finger annotations), so the acceptance bar
/// — "all chords referenced by seeded lessons render correctly" — means every
/// grid found in `seed_data.json` resolves to a named diagram that draws
/// exactly that grid. Several entries (the movable barre shapes) additionally
/// carry barre capsules the ASCII grid cannot express.
///
/// A physically impossible position — the D-shape barre once marked the drone
/// at fret 2 — is now a mute marker in the seed (ban-3pc.4); `ChordGridParser`
/// still normalises any grid that prints one.
enum ChordCatalog {

    /// One catalogue entry with its lookup aliases.
    struct Entry {
        let diagram: ChordDiagram
        let aliases: [String]
    }

    // MARK: - Entries

    private static func position(_ fret: Int?, finger: Int? = nil) -> ChordStringPosition {
        switch fret {
        case nil: return .muted
        case .some(0): return .open
        case let .some(value): return .fret(value, finger: finger)
        }
    }

    static let entries: [Entry] = [
        Entry(diagram: ChordDiagram(
            key: "g", title: "G Major (Open)",
            positions: [.open, .open, .open, .open, .open])!,
            aliases: ["G", "G Major", "Open G", "Home chord"]),

        Entry(diagram: ChordDiagram(
            key: "c", title: "C Major",
            positions: [position(2, finger: 1), position(1, finger: 2), .open,
                        position(2, finger: 3), .open])!,
            aliases: ["C", "C Major"]),

        Entry(diagram: ChordDiagram(
            key: "d7", title: "D7 (Dominant 7th)",
            positions: [.open, position(1, finger: 1), position(2, finger: 2), .open, .open])!,
            aliases: ["D7", "D Seventh", "Five chord"]),

        Entry(diagram: ChordDiagram(
            key: "f-shape-barre", title: "F-Shape Barre (Major)",
            positions: [position(3, finger: 3), position(1, finger: 1),
                        position(2, finger: 2), position(3, finger: 4), .muted],
            movable: true)!,
            // The printed grid is the F-position major shape (F A C F), rooted
            // on the 4th string; the old [5,3,4,3] grid sounded G7, not F
            // (content bug ban-3pc.4). No single-fret barre exists in this
            // fingering, so the entry carries no capsule.
            aliases: ["F-Shape Barre", "F Shape Barre", "F-Shape Barre (Major)",
                      "F", "A", "Bb", "Root on 4th"]),

        Entry(diagram: ChordDiagram(
            key: "d-shape-barre", title: "D-Shape Barre (Major)",
            positions: [position(2, finger: 1), position(3, finger: 2),
                        position(2, finger: 1), position(4, finger: 4), .muted],
            barres: [ChordBarre(fret: 2, strings: 1...3, finger: 1)],
            movable: true)!,
            // The seed prints `g ─x──`: the drone has no frets 1–4, so the
            // shape never frets it (ban-3pc.4 replaced the old `g ─2──`).
            aliases: ["D-Shape Barre", "D Shape Barre", "D-Shape Barre (Major)",
                      "Root on 2nd"]),

        Entry(diagram: ChordDiagram(
            key: "gm", title: "G Minor",
            positions: [position(3, finger: 4), position(3, finger: 3),
                        position(3, finger: 2), .open, .open])!,
            aliases: ["Gm", "G Minor"]),

        Entry(diagram: ChordDiagram(
            key: "em", title: "E Minor",
            positions: [.open, .open, .open, position(2, finger: 1), .open])!,
            aliases: ["Em", "E Minor"]),

        Entry(diagram: ChordDiagram(
            key: "am", title: "A Minor",
            positions: [position(5, finger: 4), position(4, finger: 3),
                        position(3, finger: 2), position(4, finger: 3), .muted],
            barres: [ChordBarre(fret: 4, strings: 2...4, finger: 3)])!,
            aliases: ["Am", "A Minor"]),

        Entry(diagram: ChordDiagram(
            key: "g7", title: "G7 (Dominant 7th of G)",
            positions: [position(3, finger: 3), .open, .open, .open, .open])!,
            aliases: ["G7", "G Seventh"]),

        Entry(diagram: ChordDiagram(
            key: "d-5th-fret-barre", title: "C Major (5th Fret Barre)",
            positions: [position(5, finger: 1), position(5, finger: 1), position(5, finger: 1),
                        position(5, finger: 1), position(5, finger: 1)],
            barres: [ChordBarre(fret: 5, strings: 1...5, finger: 1)])!,
            // The full barre at fret 5 sounds C–E–G (C major), not D; the
            // lesson's old "D Position" label was content bug ban-3pc.4.
            aliases: ["5th Fret Barre", "Full Barre 5", "C Position"]),

        Entry(diagram: ChordDiagram(
            key: "d-tuning-shape", title: "The \u{201C}D-Tuning\u{201D} Shape (7th Fret)",
            positions: [position(7, finger: 1), position(7, finger: 1),
                        position(7, finger: 1), position(7, finger: 1), .open],
            barres: [ChordBarre(fret: 7, strings: 1...4, finger: 1)],
            startFret: 4)!,
            aliases: ["D-Tuning Shape", "7th Fret Barre", "Up-the-Neck Barre"]),
    ]

    /// Every catalogue diagram, in lesson order.
    static var all: [ChordDiagram] { entries.map(\.diagram) }

    // MARK: - Lookup

    /// Lookup by key, title or alias (case- and punctuation-insensitive).
    static func named(_ query: String) -> ChordDiagram? {
        let target = normalize(query)
        guard !target.isEmpty else { return nil }
        for entry in entries {
            if normalize(entry.diagram.key) == target
                || normalize(entry.diagram.title) == target
                || entry.aliases.contains(where: { normalize($0) == target }) {
                return entry.diagram
            }
        }
        return nil
    }

    /// The named diagram whose fret pattern equals `grid`, `nil` when the
    /// catalogue has no entry for it.
    static func diagram(matching grid: ChordGrid) -> ChordDiagram? {
        all.first { $0.matches(grid: grid) }
    }

    /// Diagram for a code-block's text: the catalogue entry when it names the
    /// grid, otherwise an anonymous diagram of the printed positions, so a
    /// new lesson chord still renders. `nil` when the block is not a chord grid.
    static func diagram(forGridText text: String) -> ChordDiagram? {
        guard let grid = ChordGridParser.grid(in: text) else { return nil }
        if let known = diagram(matching: grid) { return known }
        let pattern = grid.frets.map { $0.map(String.init) ?? "x" }.joined(separator: "-")
        return ChordDiagram(grid: grid, key: "lesson-\(pattern)")
    }

    /// All chord diagrams referenced by a lesson body, in document order,
    /// deduplicated by diagram key.
    static func diagrams(in lessonMarkdown: String) -> [ChordDiagram] {
        var seen = Set<String>()
        var result: [ChordDiagram] = []
        for grid in ChordGridParser.grids(in: lessonMarkdown) {
            guard let diagram = diagram(matching: grid)
                ?? ChordDiagram(grid: grid,
                                key: "lesson-\(grid.frets.map { $0.map(String.init) ?? "x" }.joined(separator: "-"))",
                                title: "Chord")
            else { continue }
            if seen.insert(diagram.key).inserted { result.append(diagram) }
        }
        return result
    }

    /// Match-insensitive normalisation: lowercase, keep alphanumerics only.
    private static func normalize(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
