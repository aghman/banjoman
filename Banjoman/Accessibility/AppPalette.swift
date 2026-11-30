import Foundation

/// ban-if3.4 — the app's single (dark) palette, centralized for the
/// accessibility contrast audit, plus WCAG 2.1 relative-luminance /
/// contrast-ratio math so the audit is testable without a running UI.
///
/// The views still speak `Color(hex:)`; these constants are the canonical
/// source of truth for the audit pairs and for new code.
///
/// Audit results (computed by AccessibilityTests, WCAG 2.1):
///   text    #E6E6E6 on #1E1E1E 13.36  on #2A2A2A 11.50  → AA+ (normal text)
///   dim     #9A9A9A on #1E1E1E  5.92  on #2A2A2A  5.10  → AA  (normal text)
///   accent  #F5A623 on #1E1E1E  8.23  on #2A2A2A  7.08  → AAA (normal text)
///   in-tune #4CAF50 on #1E1E1E  6.00  on #2A2A2A  5.16  → AA  (normal text)
///   near    #FFC107 on #1E1E1E 10.23  on #2A2A2A  8.81  → AAA (normal text)
///   out     #F44336 on #1E1E1E  4.53  on #2A2A2A  3.90  → AA  on the window
///         background (cents labels sit on #1E1E1E at 18 pt, which is WCAG
///         "large text" needing only 3.0; on panels it clears the 3.0
///         large-text and non-text graphics minimums).
///   wood    #8B5A2B on #1E1E1E  2.85  on #2A2A2A  2.46  → decorative in the
///         shell/transport (sidebar tint, loop-band stroke). ban-0mv FIXED:
///         the four text-role usages in LessonListView, PracticeLogView,
///         LearningProgressView and MarkdownContentView now use textDim or
///         accent (see the ban-0mv pairs below); wood remains only for
///         strokes, tints and chart-mark graphics.
enum AppPalette {

    // MARK: - Roles (hex from ARCHITECTURE.md "Color Scheme")

    static let background = "1E1E1E"   // main window background
    static let panel      = "2A2A2A"   // cards, toolbars, sheets
    static let text       = "E6E6E6"   // primary text
    static let textDim    = "9A9A9A"   // secondary text, placeholders
    static let accent     = "F5A623"   // active/highlight, in-tune pulse
    static let wood       = "8B5A2B"   // sidebar accent, section headers
    static let inTune     = "4CAF50"   // ±5¢ green zone
    static let near       = "FFC107"   // ±15¢ yellow zone
    static let out        = "F44336"   // >±15¢ red zone

    /// Every palette role as (name, hex), for the audit table.
    static let roles: [(name: String, hex: String)] = [
        ("background", background), ("panel", panel),
        ("text", text), ("textDim", textDim), ("accent", accent),
        ("wood", wood), ("inTune", inTune), ("near", near), ("out", out),
    ]

    // MARK: - WCAG 2.1 math

    /// sRGB channels (0…1) parsed from a 6-digit hex string.
    static func rgb(hex: String) -> (r: Double, g: Double, b: Double)? {
        let cleaned = hex.trimmingCharacters(in: .alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255,
                Double((value >> 8) & 0xFF) / 255,
                Double(value & 0xFF) / 255)
    }

    /// WCAG 2.1 relative luminance (rec. ITU-R BT.709 linearization).
    static func relativeLuminance(hex: String) -> Double {
        guard let c = rgb(hex: hex) else { return 0 }
        func linearize(_ v: Double) -> Double {
            v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(c.r) + 0.7152 * linearize(c.g) + 0.0722 * linearize(c.b)
    }

    /// WCAG 2.1 contrast ratio between two hex colors (1.0…21.0).
    static func contrastRatio(foreground: String, background: String) -> Double {
        let a = relativeLuminance(hex: foreground)
        let b = relativeLuminance(hex: background)
        let hi = max(a, b), lo = min(a, b)
        return (hi + 0.05) / (lo + 0.05)
    }

    // MARK: - Audit pairs

    /// One declared foreground/background usage with the WCAG minimum it
    /// must meet (4.5 = AA normal text, 3.0 = AA large text / 1.4.11 graphics).
    struct ContrastPair {
        let name: String
        let foreground: String
        let background: String
        let minimum: Double
        let usage: String
    }

    /// Text and required-graphic pairs actually rendered by the shell,
    /// tuner and transport. Everything here must pass at `minimum`.
    static let auditedPairs: [ContrastPair] = [
        .init(name: "text/background", foreground: text, background: background,
              minimum: 4.5, usage: "primary body and label text"),
        .init(name: "text/panel", foreground: text, background: panel,
              minimum: 4.5, usage: "text on cards and toolbars"),
        .init(name: "textDim/background", foreground: textDim, background: background,
              minimum: 4.5, usage: "secondary captions"),
        .init(name: "textDim/panel", foreground: textDim, background: panel,
              minimum: 4.5, usage: "placeholder and dim captions"),
        .init(name: "accent/background", foreground: accent, background: background,
              minimum: 4.5, usage: "reference-tone status caption, cents highlight"),
        .init(name: "accent/panel", foreground: accent, background: panel,
              minimum: 4.5, usage: "active loop text in transport"),
        .init(name: "inTune/background", foreground: inTune, background: background,
              minimum: 4.5, usage: "green cents label (18 pt)"),
        .init(name: "near/background", foreground: near, background: background,
              minimum: 4.5, usage: "yellow cents label / warning icon"),
        .init(name: "out/background", foreground: out, background: background,
              minimum: 4.5, usage: "red cents label (18 pt)"),
        // Status needle is a required graphic (WCAG 1.4.11 → 3.0) drawn over
        // the meter track, which is panel-colored.
        .init(name: "inTune/panel-graphic", foreground: inTune, background: panel,
              minimum: 3.0, usage: "needle on meter track"),
        .init(name: "near/panel-graphic", foreground: near, background: panel,
              minimum: 3.0, usage: "needle on meter track"),
        .init(name: "out/panel-graphic", foreground: out, background: panel,
              minimum: 3.0, usage: "needle on meter track"),
        // ban-0mv: text-role foregrounds that used to paint wood (#8B5A2B,
        // 2.85/2.46 — AA failure) in the Lessons/Practice/Markdown views.
        // The replacements are audited here so a regression must re-audit.
        .init(name: "lessonRow.chevron/panel", foreground: textDim, background: panel,
              minimum: 4.5, usage: "LessonRowView affordance chevron (ban-0mv wood→textDim)"),
        .init(name: "markdown.bullet/background", foreground: textDim, background: background,
              minimum: 4.5, usage: "Markdown list bullet/number markers (ban-0mv wood→textDim)"),
        .init(name: "practice.messageIcon/background", foreground: accent, background: background,
              minimum: 4.5, usage: "PracticeLogView message header glyph (ban-0mv wood→accent)"),
        .init(name: "progress.messageIcon/panel", foreground: accent, background: panel,
              minimum: 4.5, usage: "LearningProgressView message-panel glyph (ban-0mv wood→accent)"),
    ]

    /// Pairs that fail their declared minimum. Empty == palette is AA-clean
    /// for everything this module renders.
    static func contrastFailures() -> [String] {
        auditedPairs
            .map { ($0.name, contrastRatio(foreground: $0.foreground, background: $0.background), $0.minimum) }
            .filter { $0.1 < $0.2 }
            .map { "\($0.0): \($0.1) < \($0.2)" }
    }
}
