import SwiftUI

/// Metronome interface (ban-959.2): start/stop (Space bar), tap tempo, time
/// signature picker, subdivision and accent controls, volume, and a beat
/// indicator driven by the engine's `onBeat` callback.
///
/// The model is owned by `BanjomanApp` and this view stores nothing but the
/// reference — no `@State` for settings — so switching to another module and
/// back never resets the metronome and never stops a running click track.
/// (A unit test enforces the single-stored-property rule.)
struct MetronomeView: View {
    let model: MetronomeViewModel

    var body: some View {
        VStack(spacing: 0) {
            toolbar

            Divider()

            if let error = model.errorMessage {
                errorBanner(error)
            }

            beatIndicator

            Spacer(minLength: 12)

            tempoPanel

            Spacer()
        }
        .background(Color(hex: "1E1E1E"))
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 12) {
            Button {
                model.toggleRunning()
            } label: {
                Label(model.isRunning ? "Stop" : "Start",
                      systemImage: model.isRunning ? "stop.fill" : "play.fill")
                    .frame(width: 64)
            }
            // Space toggles the click track while this module is visible.
            .keyboardShortcut(.space, modifiers: [])
            .buttonStyle(.borderedProminent)
            .tint(model.isRunning ? Color(hex: "F44336") : Color(hex: "4CAF50"))

            Button("Tap Tempo") { model.registerTap() }
                .buttonStyle(.bordered)
                .tint(Color(hex: "8B5A2B"))

            Divider().frame(height: 24)

            Picker("Time", selection: Binding(
                get: { model.timeSignature },
                set: { model.setTimeSignature($0) }
            )) {
                ForEach(MetronomeTimeSignature.presets, id: \.self) { signature in
                    Text(signature.displayName).tag(signature)
                }
            }
            .labelsHidden()
            .frame(width: 80)

            Picker("Subdivision", selection: Binding(
                get: { model.subdivision },
                set: { model.setSubdivision($0) }
            )) {
                ForEach(MetronomeSubdivision.allCases, id: \.self) { subdivision in
                    Text(subdivision.displayName).tag(subdivision)
                }
            }
            .labelsHidden()
            .frame(width: 96)

            Toggle("Accent 1", isOn: Binding(
                get: { model.accentDownbeat },
                set: { model.setAccentDownbeat($0) }
            ))
            .toggleStyle(.checkbox)

            Spacer()

            Text(model.isRunning ? "Bar \(model.currentPosition?.bar ?? 1)" : "Stopped")
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(Color(hex: "9A9A9A"))
                .frame(width: 60, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(hex: "2A2A2A"))
    }

    // MARK: - Beat indicator

    private var beatIndicator: some View {
        HStack(spacing: 18) {
            ForEach(1...max(1, model.beatCount), id: \.self) { beat in
                beatDot(beat)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        // Pulse is driven by the engine's click boundary, not a free timer.
        .animation(.easeOut(duration: 0.1), value: model.currentPosition?.clickIndex)
    }

    private func beatDot(_ beat: Int) -> some View {
        let isActive = model.activeBeat == beat
        let isDownbeat = beat == 1
        let diameter: CGFloat = isDownbeat ? 44 : 34
        return ZStack {
            Circle()
                .fill(isActive ? Color(hex: "F5A623") : Color(hex: "2A2A2A"))
            Circle()
                .strokeBorder(
                    isActive ? Color(hex: "F5A623") : Color(hex: "9A9A9A").opacity(isDownbeat ? 0.8 : 0.4),
                    lineWidth: isDownbeat ? 2.5 : 1.5
                )
            Text("\(beat)")
                .font(.system(size: isDownbeat ? 16 : 13, weight: .bold))
                .foregroundColor(isActive ? Color(hex: "1E1E1E") : Color(hex: "9A9A9A"))
        }
        .frame(width: diameter, height: diameter)
        .scaleEffect(isActive ? 1.15 : 1.0)
    }

    // MARK: - Tempo & volume

    private var tempoPanel: some View {
        VStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(model.displayBPM)")
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .foregroundColor(Color(hex: "E6E6E6"))
                    .frame(width: 120, alignment: .trailing)
                Text("BPM")
                    .foregroundColor(Color(hex: "9A9A9A"))
                Stepper("", value: Binding(
                    get: { model.bpm },
                    set: { model.setBPM($0) }
                ), in: MetronomeTiming.bpmRange, step: 1)
                .labelsHidden()
            }

            HStack(spacing: 10) {
                Text("Tempo")
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))
                    .frame(width: 48, alignment: .leading)
                Slider(value: Binding(
                    get: { model.bpm },
                    set: { model.setBPM($0) }
                ), in: MetronomeTiming.bpmRange)
                .frame(width: 320)
            }

            HStack(spacing: 10) {
                Image(systemName: volumeIcon)
                    .foregroundColor(Color(hex: "9A9A9A"))
                    .frame(width: 48, alignment: .leading)
                Slider(value: Binding(
                    get: { model.volume },
                    set: { model.setVolume($0) }
                ), in: 0...1)
                .frame(width: 320)
                Text("\(Int((model.volume * 100).rounded()))%")
                    .font(.caption)
                    .foregroundColor(Color(hex: "E6E6E6"))
                    .frame(width: 40, alignment: .trailing)
            }

            Text("Space = start / stop")
                .font(.caption2)
                .foregroundColor(Color(hex: "9A9A9A"))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .background(Color(hex: "2A2A2A"), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 24)
    }

    private var volumeIcon: String {
        switch model.volume {
        case 0: return "speaker.slash.fill"
        case ..<0.5: return "speaker.wave.1.fill"
        default: return "speaker.wave.2.fill"
        }
    }

    // MARK: - Error banner

    private func errorBanner(_ message: String) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(Color(hex: "F44336"))
            Text(message)
                .foregroundColor(Color(hex: "E6E6E6"))
                .font(.caption)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(hex: "F44336").opacity(0.15))
    }
}

#Preview {
    MetronomeView(model: MetronomeViewModel())
        .frame(width: 900, height: 600)
}
