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
            // are unaffected.
            if let diagram = ChordCatalog.diagram(forGridText: code) {
                ChordDiagramInlineBlock(diagram: diagram, code: code)
            } else {
                codeBlock(code)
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
                        .foregroundColor(Color(hex: "8B5A2B"))
                        .frame(minWidth: 18, alignment: .trailing)
                    inline(row.text, base: .body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Fenced tab/ASCII blocks: monospaced, panel background, horizontal scroll
    /// so a wide banjo tab line stays on one line.
    private func codeBlock(_ code: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(verbatim: code)
                .font(.callout.monospaced())
                .foregroundColor(Color(hex: "E6E6E6"))
                .multilineTextAlignment(.leading)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(hex: "2A2A2A"))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color(hex: "8B5A2B").opacity(0.4), lineWidth: 1)
        )
        .accessibilityIdentifier("markdown.codeBlock")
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
