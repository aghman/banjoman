import SwiftUI

// MARK: - Theme

/// Palette for chord diagrams, from the app theme (ARCHITECTURE.md "Color
/// Scheme"), mirroring `FretboardTheme` / `TablatureTheme`.
struct ChordDiagramTheme: Equatable {
    /// Panel behind the grid — `BG panel`.
    let panel: Color
    /// Fret wires and string columns — `Text dim`.
    let grid: Color
    /// The nut.
    let nut: Color
    /// Fretted-position dots and barre capsules — `Accent` amber.
    let dot: Color
    /// Finger number printed on a dot.
    let dotLabel: Color
    /// Open-string circle and string-letter labels.
    let marker: Color
    /// Muted-string cross.
    let mute: Color
    /// Chord name caption.
    let caption: Color

    static let dark = ChordDiagramTheme(
        panel: Color(hex: "2A2A2A"),
        grid: Color(hex: "9A9A9A"),
        nut: Color(hex: "E6E6E6"),
        dot: Color(hex: "F5A623"),
        dotLabel: Color(hex: "1E1E1E"),
        marker: Color(hex: "E6E6E6").opacity(0.8),
        mute: Color(hex: "F44336").opacity(0.9),
        caption: Color(hex: "F5A623"))
}

// MARK: - Map

/// Plots normalized `ChordDiagramLayout` coordinates into a pixel rect.
///
/// One mapping shared by every shape, the overlay labels and the tests, so a
/// dot's `Text` lands exactly on its `Path` circle. The plot reserves a left
/// gutter for the floating-fret number and a bottom strip for the string
/// letters; `markerBand` (layout) reserves the top strip for open/mute markers.
struct ChordDiagramMap: Equatable {
    let plot: CGRect
    let layout: ChordDiagramLayout

    /// Left/right/bottom/top insets as fractions of the frame.
    static let leftGutter: CGFloat = 0.10
    static let rightPad: CGFloat = 0.06
    static let topPad: CGFloat = 0.04
    static let labelStrip: CGFloat = 0.16

    static func make(rect: CGRect, layout: ChordDiagramLayout) -> ChordDiagramMap {
        let plot = CGRect(
            x: rect.minX + rect.width * leftGutter,
            y: rect.minY + rect.height * topPad,
            width: rect.width * (1 - leftGutter - rightPad),
            height: rect.height * (1 - topPad - labelStrip))
        return ChordDiagramMap(plot: plot, layout: layout)
    }

    func point(x: Double, y: Double) -> CGPoint {
        CGPoint(x: plot.minX + CGFloat(x) * plot.width,
                y: plot.minY + CGFloat(y) * plot.height)
    }

    /// Diameter of a position dot: fits the tighter of column spacing and
    /// fret-row height, so five dots never touch.
    var dotDiameter: CGFloat {
        let columnSpacing = plot.width / CGFloat(ChordDiagram.stringCount - 1)
        let rowHeight = plot.height * CGFloat(layout.rowHeight)
        return min(columnSpacing, rowHeight) * 0.78
    }
}

// MARK: - Shapes

/// Fret wires and string columns. The 5th-string line starts at its 5th-fret
/// position when the window includes the lower neck — the drone has no
/// frets 1–4, and drawing its column to the nut would print a position that
/// cannot exist.
struct ChordGridShape: Shape {
    let map: ChordDiagramMap

    func path(in rect: CGRect) -> Path {
        let layout = map.layout
        var path = Path()

        // Grid vertical extent: top wire to bottom wire (normalized), not the
        // marker band above it.
        let top = layout.y(wire: layout.startFret - 1)
        let bottom = layout.y(wire: layout.startFret - 1 + layout.windowFrets)

        // Fret wires (rows), top to bottom.
        for row in 0...layout.windowFrets {
            let y = layout.y(wire: layout.startFret - 1 + row)
            path.move(to: CGPoint(x: map.plot.minX, y: map.point(x: 0, y: y).y))
            path.addLine(to: CGPoint(x: map.plot.maxX, y: map.point(x: 0, y: y).y))
        }
        // Strings 4…1 run the full grid height.
        for string in 1...4 {
            let x = layout.x(string: string)
            path.move(to: map.point(x: x, y: top))
            path.addLine(to: map.point(x: x, y: bottom))
        }
        // The drone, short: from its 5th-fret wire down.
        let droneX = layout.x(string: TablatureDocument.droneString)
        path.move(to: map.point(x: droneX, y: layout.droneLineTopY))
        path.addLine(to: map.point(x: droneX, y: bottom))
        return path
    }
}

/// The nut (only when the grid starts at fret 1) or the open top wire.
struct ChordNutShape: Shape {
    let map: ChordDiagramMap

    func path(in rect: CGRect) -> Path {
        guard map.layout.startFret == 1 else { return Path() }
        let y = map.layout.y(wire: 0)
        var path = Path()
        path.move(to: map.point(x: 0, y: y))
        path.addLine(to: map.point(x: 1, y: y))
        return path
    }
}

/// Fretted-position dots.
struct ChordDotsShape: Shape {
    let map: ChordDiagramMap

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = map.dotDiameter / 2
        for dot in map.layout.dots {
            let center = map.point(x: dot.x, y: dot.y)
            path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                       width: radius * 2, height: radius * 2))
        }
        return path
    }
}

/// Barre capsules, drawn under the dots.
struct ChordBarresShape: Shape {
    let map: ChordDiagramMap

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for barre in map.layout.barreRects {
            let r = barre.rect
            let pixel = CGRect(
                x: map.plot.minX + CGFloat(r.minX) * map.plot.width,
                y: map.plot.minY + CGFloat(r.minY) * map.plot.height,
                width: CGFloat(r.width) * map.plot.width,
                height: CGFloat(r.height) * map.plot.height)
            path.addRoundedRect(in: pixel,
                                cornerSize: CGSize(width: pixel.height / 2,
                                                   height: pixel.height / 2))
        }
        return path
    }
}

/// Open (○) and muted (✕) markers above the top wire.
struct ChordMarkersShape: Shape {
    let map: ChordDiagramMap

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = map.dotDiameter * 0.36
        for marker in map.layout.markers {
            let center = map.point(x: marker.x, y: marker.y)
            switch marker.kind {
            case .open:
                path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                           width: radius * 2, height: radius * 2))
            case .muted:
                path.move(to: CGPoint(x: center.x - radius, y: center.y - radius))
                path.addLine(to: CGPoint(x: center.x + radius, y: center.y + radius))
                path.move(to: CGPoint(x: center.x + radius, y: center.y - radius))
                path.addLine(to: CGPoint(x: center.x - radius, y: center.y + radius))
            }
        }
        return path
    }
}

// MARK: - View

/// A chord diagram: grid, dot markers with finger numbers, barre capsules,
/// open/mute markers and string letters (ban-3pc.3).
///
/// Custom `Shape`s + `Path`s per TECH_STACK — no renderer library. All the
/// numbers live in `ChordDiagramLayout`/`ChordDiagramMap`, so the view draws
/// exactly what the tests assert. Holds no `@State` (project rule: view state
/// lives in app-owned models; a diagram is value data anyway).
struct ChordDiagramView: View {
    let diagram: ChordDiagram
    var theme: ChordDiagramTheme = .dark
    var showsCaption = true

    /// String letters left to right: 5th (drone) to 1st, the order banjo
    /// charts print and the mirror of a tab staff.
    static let stringLabels: [String] = ["g", "D", "G", "B", "D"]

    var body: some View {
        let layout = ChordDiagramLayout(diagram: diagram)

        VStack(spacing: 4) {
            GeometryReader { proxy in
                let map = ChordDiagramMap.make(rect: CGRect(origin: .zero, size: proxy.size),
                                               layout: layout)
                ZStack(alignment: .topLeading) {
                    ChordBarresShape(map: map)
                        .fill(theme.dot.opacity(0.85))
                    ChordGridShape(map: map)
                        .stroke(theme.grid.opacity(0.8), lineWidth: 1)
                    ChordNutShape(map: map)
                        .stroke(theme.nut, lineWidth: 3)
                    ChordDotsShape(map: map)
                        .fill(theme.dot)
                    ChordMarkersShape(map: map)
                        .stroke(theme.marker, style: StrokeStyle(lineWidth: 1.4))

                    // Finger numbers ride the dot centers.
                    ForEach(Array(layout.dots.enumerated()), id: \.offset) { _, dot in
                        if let finger = dot.finger {
                            Text(verbatim: "\(finger)")
                                .font(.system(size: map.dotDiameter * 0.56,
                                              weight: .bold, design: .rounded))
                                .foregroundColor(theme.dotLabel)
                                .position(map.point(x: dot.x, y: dot.y))
                        }
                    }

                    // Floating-grid fret number, beside the first row.
                    if let label = layout.firstFretLabel {
                        Text(verbatim: label)
                            .font(.caption2)
                            .foregroundColor(theme.grid)
                            .position(
                                x: map.plot.minX - map.plot.width * 0.07,
                                y: map.point(x: 0, y: layout.firstRowCenterY).y)
                    }

                    // String letters under the grid, 5th → 1st.
                    ForEach(Array(Self.stringLabels.enumerated()), id: \.offset) { index, name in
                        Text(verbatim: name)
                            .font(.caption2)
                            .foregroundColor(theme.grid)
                            .position(x: map.point(x: Double(index) / 4, y: 1).x,
                                      y: map.plot.maxY + map.plot.height * 0.075)
                    }
                }
            }
            .aspectRatio(0.78, contentMode: .fit)

            if showsCaption {
                Text(verbatim: diagram.title)
                    .font(.caption)
                    .foregroundColor(theme.caption)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(8)
        .background(theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityIdentifier("chordDiagram.\(diagram.key)")
    }

    /// "G Major (Open): string 1 open …" — the fretting as text, so VoiceOver
    /// gets the same information the Path draws.
    var accessibilitySummary: String {
        var parts: [String] = ["\(diagram.title) chord"]
        for string in 1...ChordDiagram.stringCount {
            let label: String
            switch diagram.position(string: string) {
            case .open: label = "open"
            case .muted: label = "muted"
            case let .fret(fret, _): label = "fret \(fret)"
            }
            parts.append("string \(string) \(label)")
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Inline lesson rendering

/// A lesson's chord grid, drawn: the diagram next to the original ASCII grid.
///
/// `MarkdownBlockView` substitutes this for a fenced block that parses as a
/// chord grid (ban-3pc.3 "rendered inline in lesson content"). The code text
/// stays visible — `MarkdownDocument`'s contract is that nothing is dropped —
/// and the grid's numbers now have a picture beside them.
struct ChordDiagramInlineBlock: View {
    let diagram: ChordDiagram
    let code: String
    var theme: ChordDiagramTheme = .dark

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ChordDiagramView(diagram: diagram, theme: theme)
                .frame(width: 150)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: code)
                    .font(.callout.monospaced())
                    .foregroundColor(Color(hex: "E6E6E6"))
                    .multilineTextAlignment(.leading)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chordDiagram.inline.\(diagram.key)")
    }
}

#Preview {
    HStack(alignment: .top, spacing: 16) {
        ChordDiagramView(diagram: ChordCatalog.named("C")!)
        ChordDiagramView(diagram: ChordCatalog.named("F-Shape Barre")!)
        ChordDiagramView(diagram: ChordCatalog.named("d-tuning-shape")!)
    }
    .padding(20)
    .frame(width: 640)
    .background(Color(hex: "1E1E1E"))
}
