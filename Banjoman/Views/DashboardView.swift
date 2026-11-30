import SwiftUI
import Charts

/// Dashboard (ban-47e.1): the real home pane — practice summary card (hours
/// this week, streak, accuracy trend via Swift Charts), quick-tune button,
/// recent imports, and the next-lesson recommendation.
///
/// Layout only, per the layering rule: every value comes from
/// `DashboardViewModel`, which observes the practice log, library and learning
/// tables, so the cards update live when another module writes. Navigation is
/// injected as closures — the shell owns the sidebar selection (ARCHITECTURE.md
/// navigation map: Quick Tune → Tuner, recent imports → Library, Continue
/// Learning → LessonDetailView).
struct DashboardView: View {
    let model: DashboardViewModel

    /// Quick Tune → the shell selects the Tuner module.
    var onQuickTune: () -> Void = {}
    /// "Open Library" → the shell selects the Library module.
    var onOpenLibrary: () -> Void = {}
    /// "Continue" → the shell selects the Lessons module and opens this
    /// recommendation in the lesson detail view (ARCHITECTURE.md:299,
    /// review MINOR 4).
    var onOpenLesson: (DashboardViewModel.NextLesson) -> Void = { _ in }

    var body: some View {
        Group {
            if !model.isAvailable {
                messagePanel(
                    title: "Dashboard unavailable",
                    detail: DashboardViewModel.storeUnavailableMessage)
            } else if model.isLoading {
                messagePanel(title: "Loading dashboard", detail: "Reading the practice log…")
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: "1E1E1E"))
    }

    // MARK: - Layout

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Dashboard")
                    .font(.largeTitle.weight(.semibold))
                    .foregroundColor(Color(hex: "E6E6E6"))

                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 16) {
                        practiceSummaryCard
                        nextLessonCard
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 16) {
                        quickTuneCard
                        recentImportsCard
                    }
                    .frame(width: 300)
                }
            }
            .padding(20)
            .frame(maxWidth: 1_000)
        }
    }

    // MARK: - Practice summary card

    private var practiceSummaryCard: some View {
        card(identifier: "dashboard.practiceSummary") {
            VStack(alignment: .leading, spacing: 12) {
                Text("This Week")
                    .font(.headline)
                    .foregroundColor(Color(hex: "F5A623"))

                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    metric(
                        value: model.formattedHoursThisWeek,
                        label: "practised")
                    metric(
                        value: "\(model.streakDays)",
                        label: "day streak")
                    Spacer()
                }

                // The tested streak copy, as a secondary line — the big
                // number plus a plain label, no doubled-up digits
                // (review rev-20261130-174517-1262 MINOR).
                Text(model.streakCaption)
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))

                Divider().overlay(Color(hex: "9A9A9A").opacity(0.3))

                Text("Accuracy trend")
                    .font(.subheadline)
                    .foregroundColor(Color(hex: "E6E6E6"))
                if model.hasAccuracyTrend {
                    accuracyChart
                        .frame(height: 120)
                } else if model.hasStoredPractice {
                    Text("Score at least two practice days (play-along or quiz) to see a trend.")
                        .font(.callout)
                        .foregroundColor(Color(hex: "9A9A9A"))
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .top)
                } else {
                    Text("No practice logged yet — sessions you add in the Practice "
                         + "Log or time you spend playing will show up here.")
                        .font(.callout)
                        .foregroundColor(Color(hex: "9A9A9A"))
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .top)
                }
            }
        }
    }

    private func metric(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundColor(Color(hex: "E6E6E6"))
            Text(label)
                .font(.caption)
                .foregroundColor(Color(hex: "9A9A9A"))
        }
    }

    /// Sparkline of the daily-mean accuracy series — the Progress tab's join,
    /// so a point here equals the point there.
    private var accuracyChart: some View {
        Chart(model.accuracyTrend) { point in
            LineMark(
                x: .value("Day", point.day),
                y: .value("Accuracy", point.accuracy))
                .foregroundStyle(Color(hex: "F5A623"))
                .interpolationMethod(.monotone)
        }
        .chartYScale(domain: 0...1)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 0.5, 1.0]) { value in
                AxisGridLine().foregroundStyle(Color(hex: "9A9A9A").opacity(0.2))
                AxisValueLabel() {
                    if let fraction = value.as(Double.self) {
                        Text("\(Int(fraction * 100))%")
                            .font(.caption2)
                            .foregroundColor(Color(hex: "9A9A9A"))
                    }
                }
            }
        }
        .accessibilityIdentifier("dashboard.accuracyTrend")
    }

    // MARK: - Quick tune card

    private var quickTuneCard: some View {
        card(identifier: "dashboard.quickTune") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Ready to play?")
                    .font(.headline)
                    .foregroundColor(Color(hex: "E6E6E6"))
                Text("Check all five strings before you start.")
                    .font(.callout)
                    .foregroundColor(Color(hex: "9A9A9A"))
                Button(action: onQuickTune) {
                    Label("Quick Tune", systemImage: "tuningfork")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: "8B5A2B"))
                .controlSize(.large)
                .accessibilityIdentifier("dashboard.quickTuneButton")
            }
        }
    }

    // MARK: - Recent imports card

    private var recentImportsCard: some View {
        card(identifier: "dashboard.recentImports") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Recent Imports")
                        .font(.headline)
                        .foregroundColor(Color(hex: "E6E6E6"))
                    Spacer()
                    Button("Open Library", action: onOpenLibrary)
                        .buttonStyle(.link)
                        .tint(Color(hex: "F5A623"))
                        .accessibilityIdentifier("dashboard.openLibrary")
                }

                if model.recentImports.isEmpty {
                    Text("Nothing imported yet — drag files into the Library to see them here.")
                        .font(.callout)
                        .foregroundColor(Color(hex: "9A9A9A"))
                } else {
                    ForEach(model.recentImports) { song in
                        HStack(spacing: 8) {
                            Image(systemName: "music.note")
                                .foregroundColor(Color(hex: "F5A623"))
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(song.title)
                                    .font(.callout)
                                    .foregroundColor(Color(hex: "E6E6E6"))
                                    .lineLimit(1)
                                if let artist = song.artist, !artist.isEmpty {
                                    Text(artist)
                                        .font(.caption)
                                        .foregroundColor(Color(hex: "9A9A9A"))
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Text(Self.relativeFormatter.localizedString(
                                for: song.importedAt, relativeTo: model.now))
                                .font(.caption)
                                .foregroundColor(Color(hex: "9A9A9A"))
                        }
                        .accessibilityIdentifier(
                            song.id.map { "dashboard.import.\($0)" }
                                ?? "dashboard.import.unsaved")  // no -1 sentinel (review NIT 7)
                    }
                }
            }
        }
    }

    // MARK: - Next lesson card

    private var nextLessonCard: some View {
        card(identifier: "dashboard.nextLesson") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Next Lesson")
                    .font(.headline)
                    .foregroundColor(Color(hex: "F5A623"))

                if let lesson = model.nextLesson {
                    Text(lesson.title)
                        .font(.title3.weight(.medium))
                        .foregroundColor(Color(hex: "E6E6E6"))
                        .accessibilityIdentifier("dashboard.nextLessonTitle")
                    HStack(spacing: 6) {
                        Text(lesson.moduleTitle)
                            .font(.caption)
                            .foregroundColor(Color(hex: "9A9A9A"))
                        if let minutes = lesson.estMinutes, minutes > 0 {
                            Text("· ≈\(minutes) min")
                                .font(.caption)
                                .foregroundColor(Color(hex: "9A9A9A"))
                        }
                    }
                    Button { onOpenLesson(lesson) } label: {
                        Label("Continue", systemImage: "book")
                    }
                    .buttonStyle(.bordered)
                    .tint(Color(hex: "8B5A2B"))
                    .accessibilityIdentifier("dashboard.continueLearning")
                } else if !model.hasStoredLessons {
                    Text("Learning content has not been seeded yet.")
                        .font(.callout)
                        .foregroundColor(Color(hex: "9A9A9A"))
                } else {
                    Text("Every unlocked lesson is complete — nice work!")
                        .font(.callout)
                        .foregroundColor(Color(hex: "9A9A9A"))
                }
            }
        }
    }

    // MARK: - Shared chrome

    private func card<Content: View>(
        identifier: String,
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: "2A2A2A"))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityIdentifier(identifier)
    }

    private func messagePanel(title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.title2)
                .foregroundColor(Color(hex: "E6E6E6"))
            Text(detail)
                .font(.callout)
                .foregroundColor(Color(hex: "9A9A9A"))
                .multilineTextAlignment(.center)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// "2 h ago"-style stamps on the import rows.
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()
}
