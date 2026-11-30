import Foundation

// MARK: - Block model

/// One block-level element of lesson markdown.
///
/// The block text keeps its inline markdown syntax (`**bold**`, `` `code` ``):
/// `MarkdownInline` resolves that at render time, which is why there is no
/// inline parser here.
enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(text: String)
    case unorderedList(items: [String])
    case orderedList(start: Int, items: [String])
    case codeBlock(language: String?, text: String)
    case quote(text: String)
    /// A `---` / `***` / `___` line.
    case thematicBreak
}

// MARK: - Document

/// Block-level parse of a lesson's `content_markdown` (ban-02f.2).
///
/// Third-party markdown libraries are off-limits for this app, so this is a
/// deliberately small parser covering what the seeded curriculum uses: ATX
/// headings (`#`…`######`), fenced code (``` or `~~~`, with or without an info
/// string), bullet lists (`-`, `*`, `+`), ordered lists (`1.` / `1)`), block
/// quotes, thematic breaks and paragraphs. Inline styling (bold, italic, code,
/// links) is Foundation's job — see `MarkdownInline`.
///
/// Two behaviours are worth stating because they are load-bearing for the
/// lesson detail:
///
/// - *Nothing is dropped.* A construct the parser does not model (a pipe table,
///   raw HTML, an image) still reaches the screen as paragraph text, so unusual
///   or hand-edited content degrades into readable text rather than a blank
///   pane or a crash.
/// - *An unterminated fence ends at the document.* CommonMark says the same, and
///   one seeded lesson (`rolls/foward-roll-ariations`) has a mangled closing
///   fence, so this path is exercised by real content, not just by tests.
///
/// Nested lists are flattened to one level and a blank line ends a list: the
/// curriculum uses single-line items, and a flatter model keeps the renderer
/// honest about what it guarantees.
struct MarkdownDocument: Equatable, Sendable {

    /// The document's blocks, in reading order.
    let blocks: [MarkdownBlock]

    init(markdown: String) {
        blocks = Self.parse(markdown)
    }

    /// `true` when the source had no renderable content at all.
    var isEmpty: Bool { blocks.isEmpty }

    /// Plain rendering of the document: inline markers resolved, list markers and
    /// code bodies literal. Used for accessibility summaries and by the tests
    /// that assert no content is lost.
    var plainText: String {
        blocks.compactMap { block -> String? in
            switch block {
            case .thematicBreak:
                return nil
            case let .codeBlock(_, text):
                return text
            case let .heading(_, text):
                return MarkdownInline.plainText(text)
            case let .paragraph(text):
                return MarkdownInline.plainText(text)
            case let .quote(text):
                return MarkdownInline.plainText(text)
            case let .unorderedList(items):
                return items.map { "• " + MarkdownInline.plainText($0) }.joined(separator: "\n")
            case let .orderedList(start, items):
                return items.enumerated()
                    .map { "\((start + $0.offset)). " + MarkdownInline.plainText($0.element) }
                    .joined(separator: "\n")
            }
        }
        .joined(separator: "\n\n")
    }

    /// Headings, as `(level, text)` with inline markers resolved — the outline a
    /// lesson shows above the body.
    var outline: [(level: Int, text: String)] {
        blocks.compactMap {
            guard case let .heading(level, text) = $0 else { return nil }
            return (level, MarkdownInline.plainText(text))
        }
    }

    // MARK: - Parsing

    private static func parse(_ markdown: String) -> [MarkdownBlock] {
        let source = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var blocks: [MarkdownBlock] = []
        var index = 0

        while index < source.count {
            let raw = source[index]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                index += 1
                continue
            }
            if let opener = fence(in: raw) {
                let block = codeBlock(opener: opener, from: index, in: source, next: &index)
                if !block.text.isEmpty { blocks.append(.codeBlock(language: block.language, text: block.text)) }
                continue
            }
            if let heading = heading(in: raw) {
                if !heading.text.isEmpty { blocks.append(.heading(level: heading.level, text: heading.text)) }
                index += 1
                continue
            }
            if isThematicBreak(trimmed) {
                blocks.append(.thematicBreak)
                index += 1
                continue
            }
            if trimmed.hasPrefix(">") {
                var parts: [String] = []
                while index < source.count {
                    let line = source[index].trimmingCharacters(in: .whitespaces)
                    guard line.hasPrefix(">") else { break }
                    parts.append(String(line.dropFirst()).trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                let text = parts.filter { !$0.isEmpty }.joined(separator: "\n")
                if !text.isEmpty { blocks.append(.quote(text: text)) }
                continue
            }
            if let item = listItem(in: raw) {
                let block = list(startingAt: index, in: source, kind: item.kind, next: &index)
                blocks.append(block)
                continue
            }

            // Paragraph: consecutive plain lines, folded into one (CommonMark).
            var parts: [String] = []
            while index < source.count {
                let line = source[index]
                let lineText = line.trimmingCharacters(in: .whitespaces)
                if lineText.isEmpty { break }
                if !parts.isEmpty && isBlockStart(line) { break }
                parts.append(lineText)
                index += 1
            }
            let text = parts.joined(separator: " ")
            if !text.isEmpty { blocks.append(.paragraph(text: text)) }
        }

        return blocks
    }

    /// Collects a list of `kind`, starting at `index`. A wrapped item continues
    /// on the next plain line (lazy continuation); a blank line, or a heading,
    /// fence, quote or item of another kind ends it.
    private static func list(
        startingAt index: Int,
        in source: [String],
        kind: ListMarkerKind,
        next: inout Int
    ) -> MarkdownBlock {
        var i = index
        var items: [String] = []
        var start = 1

        while i < source.count {
            let raw = source[i]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { break }
            guard let item = listItem(in: raw) else {
                if let last = items.last, !isBlockStart(raw) {
                    items[items.count - 1] = last + " " + trimmed
                    i += 1
                    continue
                }
                break
            }
            guard item.kind == kind else { break }
            if items.isEmpty { start = item.number ?? 1 }
            items.append(item.text)
            i += 1
        }

        next = i
        switch kind {
        case .bullet: return .unorderedList(items: items)
        case .ordered: return .orderedList(start: start, items: items)
        }
    }

    /// Reads a fenced block; `next` comes back pointing past the closing fence
    /// (or past the end of the document when there is none).
    private static func codeBlock(
        opener: FenceMarker,
        from index: Int,
        in source: [String],
        next: inout Int
    ) -> (language: String?, text: String) {
        var content: [String] = []
        var i = index + 1
        while i < source.count {
            if let close = fence(in: source[i]),
               close.marker == opener.marker,
               close.count >= opener.count,
               close.info.isEmpty {
                i += 1
                break
            }
            content.append(stripIndent(source[i], upTo: opener.indent))
            i += 1
        }
        next = i
        return (opener.info.isEmpty ? nil : opener.info, content.joined(separator: "\n"))
    }

    // MARK: - Line tests

    /// `true` for any line that starts a block, i.e. one that must never be
    /// folded into the paragraph or list item above it.
    private static func isBlockStart(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        return fence(in: line) != nil
            || heading(in: line) != nil
            || listItem(in: line) != nil
            || trimmed.hasPrefix(">")
            || isThematicBreak(trimmed)
    }

    /// An ATX heading: 1–6 `#` at ≤3 spaces of indent, then a space (so `#tag`
    /// stays a paragraph) and the text, with any trailing `###` removed.
    static func heading(in line: String) -> (level: Int, text: String)? {
        let indent = leadingSpaces(line)
        guard indent <= 3 else { return nil }
        let rest = String(line.dropFirst(indent))
        let level = rest.prefix(while: { $0 == "#" }).count
        guard level >= 1, level <= 6 else { return nil }
        let after = rest.dropFirst(level)
        if let first = after.first, first != " " && first != "\t" { return nil }
        var text = after.trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("#") { text.removeLast() }
        return (level, text.trimmingCharacters(in: .whitespaces))
    }

    static func isThematicBreak(_ trimmed: String) -> Bool {
        guard let marker = trimmed.first(where: { $0 == "*" || $0 == "-" || $0 == "_" }) else {
            return false
        }
        let marks = trimmed.filter { !$0.isWhitespace }
        return marks.count >= 3 && marks.allSatisfy { $0 == marker }
    }

    /// A `-`, `*` or `+` bullet, or `1.` / `1)` — always followed by whitespace.
    static func listItem(in line: String) -> (kind: ListMarkerKind, number: Int?, text: String)? {
        let indent = leadingSpaces(line)
        guard indent <= 3 else { return nil }
        let rest = String(line.dropFirst(indent))
        guard let marker = rest.first else { return nil }

        if marker == "-" || marker == "*" || marker == "+" {
            let after = rest.dropFirst()
            guard after.first == " " || after.first == "\t" else { return nil }
            return (.bullet, nil, after.trimmingCharacters(in: .whitespaces))
        }
        guard marker.isNumber else { return nil }
        let digits = rest.prefix(while: { $0.isNumber })
        guard digits.count <= 9, let number = Int(digits) else { return nil }
        let after = rest.dropFirst(digits.count)
        guard let punct = after.first, punct == "." || punct == ")" else { return nil }
        let tail = after.dropFirst()
        guard tail.first == " " || tail.first == "\t" else { return nil }
        return (.ordered, number, tail.trimmingCharacters(in: .whitespaces))
    }

    /// The ``` / `~~~` marker of a fence line, with its info string.
    static func fence(in line: String) -> FenceMarker? {
        let indent = leadingSpaces(line)
        guard indent <= 3, let first = line.dropFirst(indent).first else { return nil }
        guard first == "`" || first == "~" else { return nil }
        let count = line.dropFirst(indent).prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        let info = String(line.dropFirst(indent).dropFirst(count)).trimmingCharacters(in: .whitespaces)
        // A closing fence is bare; a backtick fence's info string holds no backtick.
        if info.isEmpty { return FenceMarker(marker: first, count: count, info: "", indent: indent) }
        if first == "`" && info.contains("`") { return nil }
        return FenceMarker(marker: first, count: count, info: info, indent: indent)
    }

    private static func leadingSpaces(_ line: String) -> Int {
        var count = 0
        for character in line {
            if character == " " { count += 1 } else { break }
        }
        return count
    }

    private static func stripIndent(_ line: String, upTo spaces: Int) -> String {
        guard spaces > 0 else { return line }
        let actual = leadingSpaces(line)
        return String(line.dropFirst(min(actual, spaces)))
    }
}

/// Which bullet a list item used. Ordered items also carry their number.
enum ListMarkerKind: Equatable, Sendable {
    case bullet
    case ordered
}

/// A fence opener or closer: its character, run length, info string and indent.
struct FenceMarker: Equatable, Sendable {
    var marker: Character
    var count: Int
    var info: String
    var indent: Int
}

// MARK: - Inline content

/// One styled run of inline markdown, as Foundation parses it.
struct MarkdownInlineRun: Equatable, Sendable {
    var text: String
    var isBold = false
    var isItalic = false
    var isCode = false
    var isStruck = false
    /// Link destination, when the run is a `[label](url)` link.
    var link: String?

    /// `true` when only `text` differs, i.e. two runs can be merged.
    func hasSameStyle(as other: MarkdownInlineRun) -> Bool {
        isBold == other.isBold && isItalic == other.isItalic && isCode == other.isCode
            && isStruck == other.isStruck && link == other.link
    }
}

/// Inline markdown, resolved by `Foundation`'s `AttributedString` parser.
///
/// Block structure comes from `MarkdownDocument`; this type turns one block's
/// text into styled runs, so the view layer applies fonts instead of guessing
/// them. `interpretedSyntax: .inlineOnlyPreservingWhitespace` is what makes
/// that safe: block syntax is never re-interpreted, and anything the parser
/// does not recognise (an unpaired `**`, a bare `<`) stays literal text rather
/// than throwing or swallowing the rest of the block.
enum MarkdownInline {

    /// Attributed string for a block's inline text (SwiftUI attribute scope).
    static func attributedString(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options))
            ?? AttributedString(markdown)
    }

    /// Styled runs, adjacent runs of equal style merged.
    static func runs(_ markdown: String) -> [MarkdownInlineRun] {
        let attributed = attributedString(markdown)
        var runs: [MarkdownInlineRun] = []

        for run in attributed.runs {
            let text = String(attributed[run.range].characters)
            guard !text.isEmpty else { continue }
            let intent = run.inlinePresentationIntent ?? []
            let next = MarkdownInlineRun(
                text: text,
                isBold: intent.contains(.stronglyEmphasized),
                isItalic: intent.contains(.emphasized),
                isCode: intent.contains(.code),
                isStruck: intent.contains(.strikethrough),
                link: run.link?.absoluteString)
            if var last = runs.last, last.hasSameStyle(as: next) {
                last.text += next.text
                runs[runs.count - 1] = last
            } else {
                runs.append(next)
            }
        }
        return runs
    }

    /// The block's text with inline markers removed.
    static func plainText(_ markdown: String) -> String {
        runs(markdown).map(\.text).joined()
    }
}
