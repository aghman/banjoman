import SwiftUI

/// Renders lesson markdown in the app's palette (ban-02f.2).
///
/// `MarkdownDocument` supplies the block structure; this view supplies only the
/// typography, so what a learner sees is a direct function of the parsed
/// document and the rendering can be reasoned about (and tested) without a
/// window. Any construct the parser does not model arrives as a `.paragraph`
/// and is drawn as text, which is the point: unsupported syntax degrades to
/// readable content instead of vanishing.
struct MarkdownContentView: View {
    let document: MarkdownDocument

    init(document: MarkdownDocument) {
        self.document = document
    }

    init(markdown: String) {
        self.init(document: MarkdownDocument(markdown: markdown))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(document.blocks.enumerated()), id: \.offset) { _, block in
                MarkdownBlockView(block: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("markdown.body")
    }
}

/// One block of a lesson body.
struct MarkdownBlockView: View {
    let block: MarkdownBlock

    /// Accessibility identifier every fenced block publishes, chord grids
    /// included, so VoiceOver and query tests still see a code fence after
    /// ban-3pc.5 MINOR 3.
    static let codeBlockIdentifier = "markdown.codeBlock"
    /// Wood hairline around a fenced block (`Primary` at 40%, the plain code
    /// block's original border).
    static let codeBlockBorder = Color(hex: "8B5A2B").opacity(0.4)
    /// Panel behind a fenced block (`BG panel`).
    static let codeBlockPanel = Color(hex: "2A2A2A")
    /// Shared corner radius for the fenced-block panel and its border.
    static let codeBlockRadius: CGFloat = 8

    var body: some View {
        switch block {
        case let .heading(level, text):
            heading(text, level: level)

        case let .paragraph(text):
            inline(text, base: .body)
                .fixedSize(horizontal: false, vertical: true)

        case let .unorderedList(items):
            list(items.map { (bullet: "•", text: $0) })

        case let .orderedList(start, items):
            list(items.enumerated().map { (bullet: "\(start + $0.offset).", text: $0.element) })

        case let .codeBlock(_, code):
            // ban-3pc.3: a fenced block that parses as a chord grid gains its
            // diagram next to the (untouched) grid text; anything else renders
            // as before, so tab blocks and MarkdownDocument's no-drop contract
            // are unaffected. `codeBranch(for:)` is the single decision `body`
            // reads, pinned by ChordDiagramTests (ban-3pc.5 MINOR 4).
            switch Self.codeBranch(for: code) {
            case let .chordDiagram(diagram):
                ChordDiagramInlineBlock(diagram: diagram, code: code)
            case let .plainCode(text):
                codeBlock(text)
            }

        case let .quote(text):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color(hex: "8B5A2B"))
                    .frame(width: 3)
                inline(text, base: .body, color: Color(hex: "9A9A9A"))
                    .italic()
                    .fixedSize(horizontal: false, vertical: true)
            }

        case .thematicBreak:
            Divider()
        }
    }

    // MARK: - Pieces

    /// Where a fenced block goes: the chord-diagram branch or plain code.
    ///
    /// `body` switches on exactly this value, so the wiring ban-3pc.3 added is
    /// assertable without a window: the test names the branch a seeded grid and
    /// a roll block each take (ban-3pc.5 MINOR 4), and the diagram it resolves
    /// to is the same one `ChordDiagramInlineBlock` receives.
    enum CodeBranch: Equatable {
        case chordDiagram(ChordDiagram)
        case plainCode(String)
    }

    static func codeBranch(for code: String) -> CodeBranch {
        guard let diagram = ChordCatalog.diagram(forGridText: code) else {
            return .plainCode(code)
        }
        return .chordDiagram(diagram)
    }

    /// A fenced block drawn beside a chord diagram: the plain code panel with the
    /// diagram in front of it.
    @ViewBuilder
    private func codePanel(_ code: String) -> some View {
        MarkdownCodePanel(code: code, panel: Self.codeBlockPanel,
                          border: Self.codeBlockBorder,
                          radius: Self.codeBlockRadius,
                          identifier: Self.codeBlockIdentifier)
    }

    @ViewBuilder
    private func heading(_ text: String, level: Int) -> some View {
        switch level {
        case 1:
            VStack(alignment: .leading, spacing: 6) {
                inline(text, base: .title2.weight(.bold))
                Rectangle()
                    .fill(Color(hex: "F5A623").opacity(0.55))
                    .frame(height: 1)
            }
            .padding(.bottom, 2)
        case 2:
            inline(text, base: .headline)
                .foregroundColor(Color(hex: "F5A623"))
                .padding(.top, 4)
        default:
            inline(text, base: .subheadline.weight(.semibold))
                .foregroundColor(Color(hex: "E6E6E6"))
        }
    }

    /// Bullet/ordered list with a hanging marker column.
    private func list(_ rows: [(bullet: String, text: String)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 8) {
                    Text(verbatim: row.bullet)
                        .font(.body.monospacedDigit())
                        // ban-0mv: a body-text marker; wood is 2.85:1 on the
                        // lesson background and fails AA, textDim is 5.92:1.
                        .foregroundColor(Color(hex: "9A9A9A"))
                        .frame(minWidth: 18, alignment: .trailing)
                    inline(row.text, base: .body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Fenced tab/ASCII blocks: monospaced, panel background, horizontal scroll
    /// so a wide banjo tab line stays on one line. The same panel the chord
    /// branch draws beside its diagram (ban-3pc.5 MINOR 3), so both fences carry
    /// the `markdown.codeBlock` identifier and the wood border.
    private func codeBlock(_ code: String) -> some View {
        codePanel(code)
    }

    /// Inline markdown (bold, italic, code, links) resolved by Foundation.
    private func inline(_ markdown: String, base: Font, color: Color = Color(hex: "E6E6E6")) -> Text {
        var result = Text(verbatim: "")
        for run in MarkdownInline.runs(markdown) {
            result = result + piece(for: run, base: base, color: color)
        }
        return result
    }

    private func piece(for run: MarkdownInlineRun, base: Font, color: Color) -> Text {
        var font = run.isCode ? base.monospaced() : base
        if run.isBold { font = font.weight(.bold) }

        var piece: Text
        if let destination = run.link, let url = URL(string: destination) {
            // Text(AttributedString) keeps the run tappable; the styling below
            // still applies, so links read as links and open in the browser.
            var linkText = AttributedString(run.text)
            linkText.link = url
            piece = Text(linkText)
        } else {
            piece = Text(verbatim: run.text)
        }

        piece = piece.font(font)
        if run.isItalic { piece = piece.italic() }
        if run.isStruck { piece = piece.strikethrough() }
        return piece.foregroundColor(run.link == nil ? color : Color(hex: "F5A623"))
    }
}

/// The panel every fenced block in a lesson is drawn on.
///
/// Single source of the code-fence look and its accessibility contract:
/// monospaced text on `BG panel`, a wood hairline, horizontal scroll so a wide
/// banjo tab line stays on one line, and the `markdown.codeBlock` identifier.
/// `MarkdownBlockView`'s plain branch and `ChordDiagramInlineBlock` both render
/// through it, which is why a chord fence is still a code block to VoiceOver and
/// to identifier queries (ban-3pc.5 MINOR 3).
struct MarkdownCodePanel: View {
    let code: String
    var panel: Color = Color(hex: "2A2A2A")
    var border: Color = Color(hex: "8B5A2B").opacity(0.4)
    var radius: CGFloat = 8
    var identifier: String = MarkdownBlockView.codeBlockIdentifier

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(verbatim: code)
                .font(.callout.monospaced())
                .foregroundColor(Color(hex: "E6E6E6"))
                .multilineTextAlignment(.leading)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(panel)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(border, lineWidth: 1)
        )
        .accessibilityIdentifier(identifier)
    }
}

#Preview {
    MarkdownContentView(markdown: """
    # Parts of the Banjo

    ## The Pot
    - **Open-back** — lighter, quieter.
    - **Resonator** — louder, brighter.

    1. Tune the 5th string
    2. Check the 1st

    ```
    D ───0───│
    g ───0───│
    ```
    """)
    .padding(20)
    .frame(width: 640)
    .background(Color(hex: "1E1E1E"))
}
