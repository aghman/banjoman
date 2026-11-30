import SwiftUI

/// Animated 5-string / 22-fret banjo fretboard (ban-3pc.2).
///
/// A `Canvas` neck — five strings with the short 5th (drone) string starting at
/// the 5th fret, real diminishing fret spacing, inlay dots — that lights the
/// positions sounding at the current playback time.
///
/// Sync rule, one path only: the host view's change handlers keep
/// `FretboardViewModel.clock` anchored to the player's published position, and
/// this view renders `fretboard.frame(at:)` once per display frame from a
/// `TimelineView(.animation)`. The player tick (0.1 s) is far coarser than a
/// frame (≈1/60 s), so the per-frame interpolation is what puts the highlight
/// change on the same frame the note starts or stops — the acceptance window.
/// `isLive` freezes redraws while stopped.
///
/// Holds no `@State`, per the project rule that view state lives in the
/// app-owned models.
struct FretboardView: View {
    let fretboard: FretboardViewModel
    /// Whether the source clock is advancing (player playing / run running).
    let isLive: Bool

    /// Horizontal padding, fraction of view width. Open-string dots sit just
    /// left of the nut, so the neck needs room on both sides. Internal so the
    /// geometry tests can assert the open dot lands inside it.
    static let xPad: CGFloat = 0.05
    private static let yPad: CGFloat = 0.10

    var body: some View {
        // Reading the anchored position registers observation: a sync or seek
        // while stopped (no animation frames firing) still redraws the canvas.
        let _ = fretboard.clock.position

        VStack(alignment: .leading, spacing: 2) {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isLive)) { context in
                Canvas { graphics, size in
                    render(fretboard.frame(at: context.date), in: size, graphics: graphics)
                }
            }
            .onChange(of: isLive) { _, live in
                // Transport flipped without a position change: freeze or resume at
                // the interpolated time, not the stale tick. Attached outside the
                // timeline closure so the handler is registered once, not per frame.
                fretboard.setPlaying(live)
            }
            .background(fretboard.theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            // Surfaced, not silent: notes that exist but fit nowhere on the
            // neck must say so (review rev-20261130-082751-5086 MINOR — the
            // model computed the notice, this renders it, for both hosts).
            if let notice = fretboard.notice {
                Text(notice)
                    .font(.caption2)
                    .foregroundColor(Color(hex: "9A9A9A"))
                    .accessibilityIdentifier("fretboard.notice")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Fretboard")
        .accessibilityValue(fretboard.clock.isPlaying
                            ? "Playing, \(fretboard.events.count) positions"
                            : "Idle")
        .accessibilityIdentifier("fretboard.view")
    }

    // MARK: - Rendering

    private func render(_ frame: FretboardFrame, in size: CGSize, graphics: GraphicsContext) {
        let theme = fretboard.theme
        let geometry = fretboard.geometry
        let width = size.width
        let height = size.height
        guard width > 0, height > 0 else { return }

        func px(_ normalized: Double) -> CGFloat {
            CGFloat(Self.xPad) * width + CGFloat(normalized) * (width * (1 - 2 * Self.xPad))
        }
        func py(_ normalized: Double) -> CGFloat {
            CGFloat(Self.yPad) * height + CGFloat(normalized) * (height * (1 - 2 * Self.yPad))
        }

        let neckLeft = px(-0.01)
        let neckRight = px(1.005)
        let neckTop = py(-0.14)
        let neckBottom = py(1.14)

        // Neck: the wood the eye reads as "instrument", drawn edge to edge of
        // the usable area.
        let neck = Path(roundedRect: CGRect(x: neckLeft, y: neckTop,
                                            width: neckRight - neckLeft,
                                            height: neckBottom - neckTop),
                        cornerRadius: 6)
        graphics.fill(neck, with: .color(theme.wood.opacity(0.28)))

        // Fret wires: the nut thicker, one line per fret position.
        var wires = Path()
        for fret in FretboardGeometry.wireFrets {
            let x = px(geometry.x(wireFret: fret))
            wires.move(to: CGPoint(x: x, y: neckTop))
            wires.addLine(to: CGPoint(x: x, y: neckBottom))
        }
        graphics.stroke(wires, with: .color(theme.wire), lineWidth: 1)
        var nut = Path()
        let nutX = px(0)
        nut.move(to: CGPoint(x: nutX, y: neckTop))
        nut.addLine(to: CGPoint(x: nutX, y: neckBottom))
        graphics.stroke(nut, with: .color(theme.wire.opacity(1)), lineWidth: 3)

        // Inlay dots, between the wires they belong to.
        for fret in FretboardGeometry.inlayFrets where fret > 0 {
            let midY = (neckTop + neckBottom) / 2
            let x = px(geometry.x(fret: fret))
            if FretboardGeometry.doubleInlayFrets.contains(fret) {
                for offset in [-height * 0.11, height * 0.11] {
                    graphics.fill(Path(ellipseIn: CGRect(x: x - 3, y: midY + offset - 3,
                                                          width: 6, height: 6)),
                                  with: .color(theme.inlay))
                }
            } else {
                graphics.fill(Path(ellipseIn: CGRect(x: x - 3, y: midY - 3, width: 6, height: 6)),
                              with: .color(theme.inlay))
            }
        }

        // Which strings carry a sounding note this frame.
        let activeStrings = Set(frame.markers.map(\.string))

        // Strings: full length for 4–1, the drone drawn short from its 5th
        // fret (the banjo's one unmistakable silhouette).
        for string in 1...FretboardGeometry.stringCount {
            let y = py(geometry.y(string: string))
            let x0 = px(geometry.lineStartX(string: string))
            var line = Path()
            line.move(to: CGPoint(x: x0, y: y))
            line.addLine(to: CGPoint(x: px(1), y: y))
            let active = activeStrings.contains(string)
            graphics.stroke(line,
                            with: .color(active ? theme.stringActive : theme.stringIdle),
                            lineWidth: active ? 2 : 1.2)
            if string == TablatureDocument.droneString {
                // Tick where the drone begins: the 5th-fret start.
                var marker = Path()
                marker.move(to: CGPoint(x: x0, y: y - height * 0.06))
                marker.addLine(to: CGPoint(x: x0, y: y + height * 0.06))
                graphics.stroke(marker, with: .color(theme.wire), lineWidth: 1)
            }
        }

        // Sounding positions: amber dots with the fret number, sized to the
        // string spacing so five open strings never overlap.
        let rowSpacing = (height * (1 - 2 * Self.yPad)) / CGFloat(FretboardGeometry.stringCount - 1)
        let radius = min(rowSpacing, width * 0.028) * 0.62
        for marker in frame.markers {
            let center = CGPoint(x: px(marker.x), y: py(marker.y))
            let chip = CGRect(x: center.x - radius, y: center.y - radius,
                              width: radius * 2, height: radius * 2)
            // Halo first: catches the eye at 120 BPM without needing size.
            graphics.fill(Path(ellipseIn: chip.insetBy(dx: -radius * 0.55, dy: -radius * 0.55)),
                          with: .color(theme.marker.opacity(0.25)))
            graphics.fill(Path(ellipseIn: chip), with: .color(theme.marker))
            let text = Text(verbatim: marker.label)
                .font(.system(size: radius * 1.15, weight: .bold, design: .rounded))
                .foregroundColor(theme.markerLabel)
            graphics.draw(graphics.resolve(text), at: center, anchor: .center)
        }
    }
}

#Preview {
    FretboardView(fretboard: FretboardViewModel(), isLive: false)
        .frame(width: 720, height: 160)
}
