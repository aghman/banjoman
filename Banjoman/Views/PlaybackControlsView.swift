import SwiftUI

/// Play/Pause/Stop controls for MIDI playback.
/// Renders tempo slider, progress bar, and loop controls.
struct PlaybackControlsView: View {
    /// App-owned model. When supplied the controls drive it, so the time played
    /// can be logged to the practice log when playback stops (ban-02f.4).
    /// Without one the view keeps a private model, as before.
    var model: PlaybackViewModel? = nil
    @State private var localModel = PlaybackViewModel()

    private var viewModel: PlaybackViewModel { model ?? localModel }

    var body: some View {
        VStack(spacing: 12) {
            trackInfo

            progressBar

            transportControls

            tempoControl

            loopSection
        }
        .padding(16)
        .background(Color(hex: "2A2A2A"))
        .cornerRadius(12)
        .onAppear {
            viewModel.loadSoundFont()
        }
    }

    // MARK: - Track info

    @ViewBuilder
    private var trackInfo: some View {
        if let track = viewModel.currentTrack {
            VStack(spacing: 2) {
                Text(track.title)
                    .font(.headline)
                    .foregroundColor(Color(hex: "E6E6E6"))
                if let artist = track.artist {
                    Text(artist)
                        .font(.subheadline)
                        .foregroundColor(Color(hex: "9A9A9A"))
                }
            }
        } else {
            Text("No track loaded")
                .foregroundColor(Color(hex: "9A9A9A"))
                .font(.body)
        }
    }

    // MARK: - Progress

    private var progressBar: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let dur = duration
                let ratio = dur > 0 ? currentPosition / dur : 0
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(hex: "1E1E1E"))
                        .frame(height: 6)

                    // Loop band: the wrapped range, drawn under the playhead
                    // so both remain visible (ban-9af.7).
                    if viewModel.isLoopActive, dur > 0,
                       let loopStart = viewModel.loopStart,
                       let loopEnd = viewModel.loopEnd {
                        RoundedRectangle(cornerRadius: 3)
                            .stroke(Color(hex: "8B5A2B"), lineWidth: 1)
                            .frame(
                                width: max(2, geo.size.width * (loopEnd - loopStart) / dur),
                                height: 10)
                            .offset(x: geo.size.width * loopStart / dur)
                    }

                    if dur > 0 {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(viewModel.state.isPlaying
                                ? Color(hex: "F5A623")
                                : Color(hex: "9A9A9A"))
                            .frame(width: geo.size.width * ratio, height: 6)
                            .animation(.linear(duration: 0.1), value: currentPosition)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .center)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { value in
                            guard dur > 0 else { return }
                            let ratio = min(max(value.location.x / geo.size.width, 0), 1)
                            viewModel.seek(to: ratio * dur)
                        }
                )
                .accessibilityIdentifier("playback.seekBar")
                .accessibilityLabel("Seek position")
                .accessibilityValue(dur > 0
                    ? "\(Self.formatTime(currentPosition)) of \(Self.formatTime(dur))"
                    : "no track loaded")
            }
            .frame(height: 12)

            HStack {
                Text(Self.formatTime(currentPosition))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(Color(hex: "9A9A9A"))
                Spacer()
                Text(Self.formatTime(duration))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(Color(hex: "9A9A9A"))
            }
        }
    }

    // MARK: - Transport

    private var transportControls: some View {
        HStack(spacing: 24) {
            Button {
                viewModel.stop()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.title2)
            }
            .buttonStyle(.plain)
            .foregroundColor(Color(hex: "E6E6E6"))
            .disabled(!hasTrack())
            .accessibilityLabel("Stop")
            .accessibilityIdentifier("playback.stop")

            Button {
                viewModel.togglePlayPause()
            } label: {
                Image(systemName: playPauseIcon)
                    .font(.system(size: 32))
            }
            .buttonStyle(.plain)
            .foregroundColor(Color(hex: "F5A623"))
            .disabled(!hasTrack())
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(viewModel.state.isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("playback.playPause")
        }
    }

    // MARK: - Tempo

    private var tempoControl: some View {
        HStack {
            Image(systemName: "tortoise.fill")
                .foregroundColor(Color(hex: "9A9A9A"))
                .font(.caption)

            Slider(value: Binding(
                get: { viewModel.tempo },
                set: { viewModel.setTempo($0) }
            ), in: 0.5...2.0, step: 0.05)
                .disabled(!hasTrack())
                .accessibilityLabel("Tempo")
                .accessibilityIdentifier("playback.tempo")

            Image(systemName: "hare.fill")
                .foregroundColor(Color(hex: "9A9A9A"))
                .font(.caption)

            Text("\(Int(viewModel.tempo * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundColor(Color(hex: "E6E6E6"))
                .frame(width: 40)
        }
    }

    // MARK: - Loop

    /// Loop range controls (ban-9af.7): mark A/B at the playhead, see the
    /// active range, clear it. All drive `PlaybackViewModel`, so the preview
    /// pane and the full player share one loop state.
    private var loopSection: some View {
        HStack(spacing: 8) {
            Button("A") { viewModel.markLoopStart() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!hasTrack())
                .accessibilityLabel("Set loop start at playhead")

            Button("B") { viewModel.markLoopEnd() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!hasTrack())
                .accessibilityLabel("Set loop end at playhead")

            Text(loopStatusText)
                .font(.caption.monospacedDigit())
                .foregroundColor(viewModel.isLoopActive
                    ? Color(hex: "F5A623")
                    : Color(hex: "9A9A9A"))
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                viewModel.clearLoop()
            } label: {
                Image(systemName: viewModel.isLoopActive
                    ? "repeat.circle.fill" : "repeat.circle")
            }
            .buttonStyle(.plain)
            .foregroundColor(viewModel.isLoopActive
                ? Color(hex: "F5A623")
                : Color(hex: "9A9A9A"))
            .disabled(!hasTrack() && !viewModel.isLoopActive)
            .accessibilityLabel("Clear loop range")
        }
    }

    private var loopStatusText: String {
        if viewModel.isLoopActive, let start = viewModel.loopStart, let end = viewModel.loopEnd {
            return "Loop \(Self.formatTime(start))–\(Self.formatTime(end))"
        }
        return "No loop"
    }

    // MARK: - Helpers

    private var playPauseIcon: String {
        switch viewModel.state {
        case .playing: return "pause.circle.fill"
        case .paused, .stopped: return "play.circle.fill"
        case .idle: return "play.circle"
        }
    }

    /// Timeline values come from the model's published `position` /
    /// `duration`, which every transport change updates — including seeks
    /// while stopped, where the state enum carries no position (ban-9af.7).
    private var currentPosition: TimeInterval {
        viewModel.position
    }

    private var duration: TimeInterval {
        viewModel.duration
    }

    private func hasTrack() -> Bool {
        viewModel.currentTrack != nil
    }

    static func formatTime(_ t: TimeInterval) -> String {
        let m = Int(t) / 60
        let s = Int(t) % 60
        return String(format: "%d:%02d", m, s)
    }
}

#Preview {
    PlaybackControlsView()
        .frame(width: 400)
        .padding()
}