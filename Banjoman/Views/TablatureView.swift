import SwiftUI

/// Scrolling 5-string banjo tablature (ban-3pc.1).
///
/// Replaces the placeholder sketch with a real renderer: five tab lines with
/// printed fret numbers, bar lines from the file's own tempo, the playhead, and
/// a note highlight that tracks what is sounding.
///
/// Scroll sync has exactly one path: this view reports the player's position
/// and its own width to `TablatureViewModel` in change handlers, and the body
/// renders the frame the model derives from them. Because
/// `PlaybackViewModel` is the single source of timeline truth (updated by its
/// 0.1 s tick, by `seek(to:)` and by transport changes), a scrub in this view,
/// in the preview pane or in the player moves the tab the same way, with no
/// second clock to drift.
///
/// Holds no `@State`, per the project rule that view state lives in the
/// app-owned models.
struct TablatureView: View {
    let tablature: TablatureViewModel
    let playback: PlaybackViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header

            GeometryReader { geometry in
                let width = geometry.size.width
                let frame = tablature.currentFrame()
                ZStack(alignment: .topLeading) {
                    staff(frame: frame)
                    playhead(frame: frame, height: geometry.size.height)
                }
                // Sync happens in change handlers, never in the body: the model
                // owns the scroll, the view only reports the playhead and the
                // width it was given. This is the "scroll follows seek" link —
                // `PlaybackViewModel.seek(to:)` publishes a new position, this
                // fires, and the window moves with it. Verified: deleting these
                // modifiers fails `testSeekInPlayerScrollsTheHostedTab` with the
                // scroll pinned at 0.
                .onChange(of: playback.position) { _, newValue in
                    tablature.sync(to: newValue, viewportWidth: width)
                }
                // A resize while paused changes how much music fits the window,
                // so the anchor has to be recomputed even though the playhead
                // did not move. Verified: removing this fails
                // `testResizeWhilePausedReAnchorsTheHostedTab` with the origin
                // frozen at its pre-resize value.
                .onChange(of: width) { _, newWidth in
                    tablature.sync(to: playback.position, viewportWidth: newWidth)
                }
                .onAppear {
                    tablature.sync(to: playback.position, viewportWidth: width)
                }
            }
            .frame(height: tablature.layout.height + 12)
            .background(tablature.theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            status
        }
        .padding(10)
        .background(tablature.theme.background)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tablature")
        .accessibilityIdentifier("tablature.view")
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Text(tablature.tuning.name)
                .font(.caption)
                .foregroundColor(tablature.theme.glyph)
            Text(tablature.document.map { "\($0.notes.count) notes" } ?? "no tab")
                .font(.caption)
                .foregroundColor(tablature.theme.glyph)
            Spacer()
            Button {
                tablature.setFollowing(!tablature.isFollowing)
            } label: {
                Label(
                    tablature.isFollowing ? "Auto-scroll" : "Scroll paused",
                    systemImage: tablature.isFollowing ? "arrow.left.right" : "pause")
                    .font(.caption2)
            }
            .buttonStyle(.plain)
            .foregroundColor(
                tablature.isFollowing
                    ? tablature.theme.activeGlyph
                    : tablature.theme.glyph)
            .accessibilityIdentifier("tablature.follow")
        }
        .padding(.horizontal, 2)
    }

    // MARK: - Staff

    /// Five tab lines, bar lines and fret numbers. Geometry comes from the
    /// frame; the Canvas's own size supplies the right edge.
    private func staff(frame: TablatureFrame) -> some View {
        Canvas { context, size in
            let theme = tablature.theme
            let layout = tablature.layout

            // Tab lines: one per string, top line is the 5th (short drone).
            // The drone is drawn separately, so it is skipped here.
            var lines = Path()
            for y in frame.stringLines.dropFirst() {
                let y = y + layout.stringSpacing / 2
                lines.move(to: CGPoint(x: layout.stringLabelGutter, y: y))
                lines.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(lines, with: .color(theme.string.opacity(0.85)), lineWidth: 1)

            // The drone string starts at the 5th-fret position, so its line is
            // drawn short — the one visual that tells a reader this is banjo.
            if let droneY = frame.stringLines.first {
                let y = droneY + layout.stringSpacing / 2
                let droneStart = frame.droneStartX
                var drone = Path()
                drone.move(to: CGPoint(x: droneStart, y: y))
                drone.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(drone, with: .color(theme.string.opacity(0.85)), lineWidth: 1)

                // A tick where the drone begins: that position is the 5th fret,
                // which is what makes the line stop short.
                var marker = Path()
                marker.move(to: CGPoint(x: droneStart, y: y - layout.stringSpacing * 0.35))
                marker.addLine(to: CGPoint(x: droneStart, y: y + layout.stringSpacing * 0.35))
                context.stroke(marker, with: .color(theme.droneMarker.opacity(0.6)), lineWidth: 1)
            }

            // Bar lines.
            var bars = Path()
            for x in frame.barLines {
                bars.move(to: CGPoint(x: x, y: 0))
                bars.addLine(to: CGPoint(x: x, y: size.height))
            }
            context.stroke(bars, with: .color(theme.barLine), lineWidth: 1)

            // String numbers in the gutter.
            for (index, y) in frame.stringLines.enumerated() {
                let number = TablatureDocument.droneString - index
                let text = Text(verbatim: "\(number)")
                    .font(.caption2)
                    .foregroundColor(theme.glyph)
                context.draw(
                    context.resolve(text),
                    at: CGPoint(x: layout.stringLabelGutter / 2,
                                y: y + layout.stringSpacing / 2),
                    anchor: .center)
            }

            // Fret numbers. The sounding note is drawn on a chip so the eye
            // catches it without needing color alone.
            for glyph in frame.glyphs {
                let y = glyph.y + layout.stringSpacing / 2
                if glyph.isSounding {
                    let chip = CGRect(
                        x: glyph.x - layout.glyphWidth / 2,
                        y: y - layout.stringSpacing / 2,
                        width: layout.glyphWidth,
                        height: layout.stringSpacing)
                    context.fill(
                        Path(roundedRect: chip, cornerRadius: 3),
                        with: .color(theme.activeGlyph.opacity(0.22)))
                }
                // Knock a white gap into the line behind the number, the way
                // printed tab does, so the digit stays legible.
                let gap = CGRect(
                    x: glyph.x - layout.glyphWidth / 2 + 2,
                    y: y - 5,
                    width: layout.glyphWidth - 4,
                    height: 10)
                context.fill(Path(gap), with: .color(theme.panel))

                let text = Text(verbatim: glyph.label)
                    .font(.caption.bold())
                    .foregroundColor(glyph.isSounding ? theme.activeGlyph : theme.glyph)
                context.draw(context.resolve(text), at: CGPoint(x: glyph.x, y: y), anchor: .center)
            }
        }
    }

    // MARK: - Playhead

    private func playhead(frame: TablatureFrame, height: Double) -> some View {
        Rectangle()
            .fill(tablature.theme.playhead)
            .frame(width: 2, height: height)
            .offset(x: frame.playheadX)
            .accessibilityHidden(true)
    }

    // MARK: - Status

    @ViewBuilder
    private var status: some View {
        if let message = tablature.errorMessage {
            Text(message)
                .font(.caption)
                .foregroundColor(Color(hex: "F44336"))
                .accessibilityIdentifier("tablature.error")
        } else if let notice = tablature.notice {
            Text(notice)
                .font(.caption)
                .foregroundColor(tablature.theme.glyph)
                .accessibilityIdentifier("tablature.notice")
        } else if let document = tablature.document, document.unplayableNoteCount > 0 {
            Text("\(document.unplayableNoteCount) notes are outside the banjo's range")
                .font(.caption2)
                .foregroundColor(tablature.theme.glyph)
                .accessibilityIdentifier("tablature.unplayable")
        }
    }
}
