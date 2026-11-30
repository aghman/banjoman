import SwiftUI

/// Right-hand preview pane of the music library (ban-9af.7).
///
/// Shows the selected song's metadata, a mini tab placeholder (the real
/// AudioKit/Tablature renderer is a separate module), and the shared
/// `PlaybackControlsView` transport — play/pause, seek, tempo and loop range
/// all drive the app-owned `PlaybackViewModel`, which `LibraryView` has
/// already loaded with the selected track. "Open Player" presents the full
/// player view, which drives the same model, so transport state is identical
/// in both views.
struct TrackPreviewPane: View {
    let song: Song?
    let playback: PlaybackViewModel
    var openPlayer: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let song {
                header(song)
                MiniTabPreview(notes: song.title,
                               lineCount: 5,
                               showsLabel: true)
            } else {
                emptyState
            }

            PlaybackControlsView(model: playback)

            Button(action: openPlayer) {
                Label("Open Player", systemImage: "play.rectangle.on.rectangle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(hex: "8B5A2B"))
            .disabled(playback.currentTrack == nil)
            .accessibilityIdentifier("preview.openPlayer")

            if let notice = playback.previewNotice {
                Text(notice)
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))
                    .accessibilityIdentifier("preview.notice")
            }
            if let message = playback.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundColor(Color(hex: "F44336"))
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(hex: "1E1E1E"))
        .accessibilityIdentifier("trackPreview")
    }

    // MARK: - Header

    private func header(_ song: Song) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(song.title)
                .font(.headline)
                .foregroundColor(Color(hex: "E6E6E6"))
                .lineLimit(2)
            if let artist = song.artist, !artist.isEmpty {
                Text(artist)
                    .font(.subheadline)
                    .foregroundColor(Color(hex: "9A9A9A"))
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                if let tuning = song.tuning, !tuning.isEmpty {
                    metaChip(tuning)
                }
                if let difficulty = song.difficulty {
                    metaChip("Level \(difficulty)")
                }
                if let format = song.fileFormat {
                    metaChip(format.uppercased())
                }
            }
        }
    }

    private func metaChip(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundColor(Color(hex: "E6E6E6"))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color(hex: "2A2A2A"))
            .clipShape(Capsule())
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "music.note.list")
                .font(.system(size: 28))
                .foregroundColor(Color(hex: "9A9A9A"))
            Text("Select a song to preview")
                .font(.callout)
                .foregroundColor(Color(hex: "9A9A9A"))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}

/// Stand-in for the tab roll in the narrow preview pane: a small fretboard
/// sketch plus a status label. Sized by the container, so the pane and any
/// compact host can share it.
///
/// The real renderer is `TablatureView` (ban-3pc.1), which the full player now
/// uses. This sketch stays because the preview column is too narrow to read a
/// scrolling roll; swapping it is a layout call, not a renderer gap.
struct MiniTabPreview: View {
    let notes: String
    var lineCount: Int = 5
    var showsLabel = false

    var body: some View {
        VStack(spacing: 6) {
            Canvas { context, size in
                let step = size.height / CGFloat(max(lineCount - 1, 1))
                var lines = Path()
                for row in 0..<lineCount {
                    let y = CGFloat(row) * step
                    lines.move(to: CGPoint(x: 0, y: y))
                    lines.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(lines, with: .color(Color(hex: "9A9A9A").opacity(0.5)),
                               lineWidth: 1)

                // Fret ticks, evenly spaced.
                var ticks = Path()
                let fretWidth: CGFloat = 26
                var x: CGFloat = fretWidth
                while x < size.width {
                    ticks.move(to: CGPoint(x: x, y: 0))
                    ticks.addLine(to: CGPoint(x: x, y: size.height))
                    x += fretWidth
                }
                context.stroke(ticks, with: .color(Color(hex: "8B5A2B").opacity(0.35)),
                               lineWidth: 1)

                // A few "note" dots so the sketch reads as tablature.
                let dot = Color(hex: "F5A623").opacity(0.8)
                for (index, row) in [1, 3, 2, 4, 0].enumerated() {
                    let center = CGPoint(x: fretWidth * CGFloat(index * 2 + 1),
                                         y: CGFloat(row) * step)
                    context.fill(Path(ellipseIn: CGRect(x: center.x - 3, y: center.y - 3,
                                                        width: 6, height: 6)),
                                 with: .color(dot))
                }
            }
            .frame(height: 64)
            .padding(8)
            .background(Color(hex: "2A2A2A"))
            .clipShape(RoundedRectangle(cornerRadius: 8))

            if showsLabel {
                Text("Compact preview — open the player for scrolling tab")
                    .font(.caption2)
                    .foregroundColor(Color(hex: "9A9A9A"))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tab preview placeholder for \(notes)")
        .accessibilityIdentifier("preview.tabPlaceholder")
    }
}

#Preview {
    TrackPreviewPane(song: nil, playback: PlaybackViewModel())
        .frame(width: 360)
}
