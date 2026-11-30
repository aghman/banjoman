import SwiftUI

/// Lessons hub shell (ban-02f.1): the three tabs described in UI_WIREFRAMES.md §4
/// — Lessons, Practice Log, Progress — over the module browser.
///
/// The Lessons tab is ban-02f.1's feature; the Practice Log tab ships the
/// editor (ban-02f.4) and the Progress tab the Swift Charts views (ban-02f.5),
/// so the hub is one navigable screen.
///
/// The view stores nothing: `model` is app-owned (`BanjomanApp`) so tab
/// selection and module selection survive switching to another sidebar module,
/// exactly like `MetronomeView`. The selected module id is the hook ban-02f.2
/// uses to present the lesson list for that module.
struct LessonsHubView: View {
    let model: LearningViewModel

    var body: some View {
        VStack(spacing: 0) {
            header

            tabStrip

            Divider()

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(hex: "1E1E1E"))
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Lessons")
                    .font(.title2.weight(.semibold))
                    .foregroundColor(Color(hex: "E6E6E6"))
                Text(summaryLine)
                    .font(.subheadline)
                    .foregroundColor(Color(hex: "9A9A9A"))
            }

            Spacer()

            if let notice = model.lockedNotice {
                Text(notice)
                    .font(.callout)
                    .foregroundColor(Color(hex: "FFC107"))
                    .lineLimit(2)
                    .frame(maxWidth: 340, alignment: .trailing)
            }

            if model.continueModuleID != nil {
                Button("Continue") {
                    model.continueLearning()
                }
                .buttonStyle(.bordered)
                .tint(Color(hex: "8B5A2B"))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var summaryLine: String {
        guard model.isAvailable else {
            return "Learning store unavailable"
        }
        let summary = model.overallSummary
        guard summary.totalLessons > 0 else {
            return "No lessons seeded yet"
        }
        let modules = model.modules
        let unlocked = modules.filter(\.isUnlocked).count
        return "\(summary.completedLessons) of \(summary.totalLessons) lessons · "
            + "\(unlocked) of \(modules.count) modules unlocked"
    }

    // MARK: - Tabs

    private var tabStrip: some View {
        HStack(spacing: 8) {
            ForEach(LearningViewModel.HubTab.allCases) { tab in
                tabButton(tab)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }

    private func tabButton(_ tab: LearningViewModel.HubTab) -> some View {
        let isSelected = model.tab == tab
        return Button {
            model.selectTab(tab)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: tab.systemImage)
                Text(tab.title)
            }
            .font(.callout.weight(isSelected ? .semibold : .regular))
            .foregroundColor(isSelected ? Color(hex: "F5A623") : Color(hex: "9A9A9A"))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color(hex: "8B5A2B").opacity(0.28) : Color(hex: "2A2A2A"))
            )
        }
        .buttonStyle(.plain)
        // Cmd+Shift+1…3 mirrors the sidebar's Cmd+1…5 while the hub is visible.
        .keyboardShortcut(KeyEquivalent(tab.keyboardKey), modifiers: [.command, .shift])
        .accessibilityIdentifier("lessonsHub.tab.\(tab.rawValue)")
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch model.tab {
        case .lessons:
            lessonContent
        case .practiceLog:
            PracticeLogView(model: model.practiceLog)
        case .progress:
            LearningProgressView(model: model.progress)
        }
    }

    /// The Lessons tab's drill-down (ban-02f.2): module browser → lesson list →
    /// lesson detail. Which pane is live is `model.lessonPane`, derived from the
    /// selections the model already owns, so a sidebar switch never loses the
    /// learner's place and the views keep no local state of their own.
    @ViewBuilder
    private var lessonContent: some View {
        switch model.lessonPane {
        case .modules:
            ModuleBrowserView(model: model)
        case .lessonList:
            LessonListView(model: model)
        case .lessonDetail:
            LessonDetailView(model: model)
        }
    }
}

#Preview {
    LessonsHubView(model: LearningViewModel(database: nil))
}
