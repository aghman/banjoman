import SwiftUI
import Charts

/// Progress tab (ban-02f.5): Swift Charts views over the practice log —
/// accuracy over time, tempo milestones, and weekly practice hours — with
/// module/exercise filters and explicit empty states.
///
/// Like every hub view this one stores nothing: the filters, the joins and the
/// series all live on the app-owned `ProgressViewModel` (`LearningViewModel
/// .progress`), so tab switches keep the learner's filters and the view stays
/// testable by `Mirror` exactly like `PracticeLogView`.
struct LearningProgressView: View {
    let model: ProgressViewModel

    var body: some View {
        Group {
            if !model.isAvailable {
                messagePanel(
                    title: "Progress unavailable",
                    detail: ProgressViewModel.storeUnavailableMessage)
            } else if model.isLoading {
                messagePanel(title: "Loading progress", detail: "Reading the practice log…")
            } else if !model.hasStoredPractice {
                messagePanel(
                    title: "No practice yet",
                    detail: "Log a session in the Practice Log tab — or finish a "
                        + "play-along — and your accuracy, tempo and weekly hours "
                        + "charts will appear here.")
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: "1E1E1E"))
    }

    // MARK: - Main content

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                filterBar
                summaryChips

                chartPanel(
                    title: "Accuracy over time",
                    caption: accuracyCaption,
                    seriesIsEmpty: model.accuracySeries.isEmpty,
                    identifier: "accuracy") {
                        accuracyChart
                    }

                chartPanel(
                    title: "Tempo milestones",
                    caption: "Attempts by date; highlighted dots set a new best BPM.",
                    seriesIsEmpty: model.tempoSeries.isEmpty,
                    identifier: "tempo") {
                        tempoChart
                    }

                chartPanel(
                    title: "Weekly practice hours",
                    caption: weeklyCaption,
                    seriesIsEmpty: model.weeklyHours.isEmpty,
                    identifier: "weekly") {
                        weeklyChart
                    }
            }
            .padding(20)
            .frame(maxWidth: 900)
        }
    }

    // MARK: - Filters

    private var filterBar: some View {
        HStack(spacing: 12) {
            Picker("Module", selection: Binding(
                get: { model.moduleFilter },
                set: { model.selectModule($0) })) {
                Text("All modules").tag(String?.none)
                ForEach(model.moduleOptions) { option in
                    Text(option.title).tag(String?.some(option.id))
                }
            }
            .frame(maxWidth: 220)

            Picker("Exercise", selection: Binding(
                get: { model.exerciseFilter },
                set: { model.selectExercise($0) })) {
                Text("All exercises").tag(Int64?.none)
                ForEach(model.exerciseOptions) { option in
                    Text(option.title).tag(Int64?.some(option.id))
                }
            }
            .frame(maxWidth: 260)

            if model.isFiltering {
                Button("Reset") { model.resetFilters() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("progress.filters.reset")
            }

            Spacer()
        }
        .pickerStyle(.menu)
        .controlSize(.regular)
        .accessibilityIdentifier("progress.filters")
    }

    private var summaryChips: some View {
        HStack(spacing: 10) {
            chip(PracticeLogViewModel.formattedDuration(seconds: model.visibleDurationSeconds),
                 label: "practice")
            chip("\(model.filteredSessions.count)", label: "sessions")
            if let accuracy = model.bestVisibleAccuracy {
                chip("\(Int((accuracy * 100).rounded()))%", label: "best accuracy")
            }
            if let tempo = model.bestVisibleTempo {
                chip("\(Int(tempo.rounded())) BPM", label: "best tempo")
            }
            Spacer()
        }
        .accessibilityIdentifier("progress.summary")
    }

    private func chip(_ value: String, label: String) -> some View {
        HStack(spacing: 5) {
            Text(value).font(.callout.weight(.semibold))
            Text(label).font(.caption).foregroundColor(Color(hex: "9A9A9A"))
        }
        .foregroundColor(Color(hex: "E6E6E6"))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(hex: "2A2A2A"))
        .clipShape(Capsule())
    }

    // MARK: - Chart panels

    private func chartPanel<Content: View>(
        title: String,
        caption: String,
        seriesIsEmpty: Bool,
        identifier: String,
        @ViewBuilder chart: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
                .foregroundColor(Color(hex: "E6E6E6"))
            Text(caption)
                .font(.caption)
                .foregroundColor(Color(hex: "9A9A9A"))

            if seriesIsEmpty {
                Text("No practice matches these filters.")
                    .font(.callout)
                    .foregroundColor(Color(hex: "9A9A9A"))
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                chart()
                    .frame(height: 180)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: "2A2A2A"))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityIdentifier("progress.chart.\(identifier)")
    }

    // MARK: - Charts

    private var accuracyChart: some View {
        Chart(model.accuracySeries) { point in
            LineMark(
                x: .value("Day", point.day),
                y: .value("Accuracy", point.accuracy))
                .foregroundStyle(Color(hex: "F5A623"))
                .interpolationMethod(.monotone)
            PointMark(
                x: .value("Day", point.day),
                y: .value("Accuracy", point.accuracy))
                .foregroundStyle(Color(hex: "F5A623"))
                .annotation(position: .top, spacing: 2) {
                    Text("\(Int((point.accuracy * 100).rounded()))%")
                        .font(.caption2)
                        .foregroundColor(Color(hex: "9A9A9A"))
                }
        }
        .chartYScale(domain: 0...1)
        .modifier(ProgressAxisStyling())
    }

    private var tempoChart: some View {
        Chart(model.tempoSeries) { point in
            LineMark(
                x: .value("Date", point.date),
                y: .value("Best BPM", point.bestTempo))
                .foregroundStyle(Color(hex: "8B5A2B"))
                .interpolationMethod(.stepEnd)
            PointMark(
                x: .value("Date", point.date),
                y: .value("BPM", point.tempo))
                .foregroundStyle(point.isRecord
                    ? Color(hex: "F5A623")
                    : Color(hex: "9A9A9A").opacity(0.6))
                .symbolSize(point.isRecord ? 90 : 30)
        }
        .chartYAxisLabel("BPM", position: .leading)
        .modifier(ProgressAxisStyling())
    }

    private var weeklyChart: some View {
        Chart(model.weeklyHours) { bar in
            BarMark(
                x: .value("Week of", bar.weekStart, unit: .weekOfYear),
                y: .value("Hours", bar.hours))
                .foregroundStyle(Color(hex: "8B5A2B"))
        }
        .chartYAxisLabel("hours", position: .leading)
        .modifier(ProgressAxisStyling())
    }

    // MARK: - Copy

    private var accuracyCaption: String {
        if let filter = model.moduleFilter {
            return "Daily mean of scored attempts · \(model.moduleTitle(id: filter))"
        }
        return "Daily mean of scored attempts, all practice"
    }

    private var weeklyCaption: String {
        model.lastPracticeDate.map { "Last session \(Self.dayFormatter.string(from: $0))" }
            ?? "Sessions logged by calendar week"
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    private func messagePanel(title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 34))
                // ban-0mv: header-role glyph on the panel; accent (7.08:1)
                // replaces wood (2.46:1), which failed AA as a foreground.
                .foregroundColor(Color(hex: "F5A623"))
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundColor(Color(hex: "E6E6E6"))
            Text(detail)
                .font(.callout)
                .foregroundColor(Color(hex: "9A9A9A"))
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: 460)
        .background(Color(hex: "2A2A2A"))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityIdentifier("progress.message")
    }
}

/// Shared dark-mode axis treatment for the three progress charts.
private struct ProgressAxisStyling: ViewModifier {
    func body(content: Content) -> some View {
        content
            .chartXAxis {
                AxisMarks { _ in
                    AxisGridLine().foregroundStyle(Color(hex: "9A9A9A").opacity(0.25))
                    AxisValueLabel()
                        .font(.caption2)
                        .foregroundStyle(Color(hex: "9A9A9A"))
                }
            }
            .chartYAxis {
                AxisMarks { _ in
                    AxisGridLine().foregroundStyle(Color(hex: "9A9A9A").opacity(0.25))
                    AxisValueLabel()
                        .font(.caption2)
                        .foregroundStyle(Color(hex: "9A9A9A"))
                }
            }
    }
}

#Preview {
    LearningProgressView(model: ProgressViewModel(database: nil))
        .frame(width: 900, height: 700)
}
