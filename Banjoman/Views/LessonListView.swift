import SwiftUI

/// The lesson list for the selected module (ban-02f.2).
///
/// Reached from `ModuleBrowserView`: tapping an unlocked module card stores
/// `selectedModuleID` on the app-owned model and the hub switches to this pane.
/// Rows come from `LearningViewModel.lessonListings`, i.e. the observed `lessons`
/// rows joined with the observed `user_progress` rows, so a checkmark appears the
/// moment a completion is written — including the one made in the detail view.
///
/// Progress % is the module's, from `LearningModule`, the same value the card
/// shows: one source of truth for the gate, the card and this header.
struct LessonListView: View {
    let model: LearningViewModel

    var body: some View {
        Group {
            if let module = model.selectedModule {
                content(module)
            } else {
                noModule
            }
        }
        .background(Color(hex: "1E1E1E"))
        .accessibilityIdentifier("lessonList")
    }

    // MARK: - Header

    private func content(_ module: LearningModule) -> some View {
        VStack(spacing: 0) {
            header(module)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if model.lessonListings.isEmpty {
                        emptyModule(module)
                    } else {
                        rows(module)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func header(_ module: LearningModule) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button {
                model.backToModules()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text("Modules")
                }
            }
            .buttonStyle(.plain)
            .foregroundColor(Color(hex: "9A9A9A"))
            .accessibilityIdentifier("lessonList.back")
            .keyboardShortcut(.leftArrow, modifiers: .command)

            VStack(alignment: .leading, spacing: 2) {
                Text(module.title)
                    .font(.title2.weight(.semibold))
                    .foregroundColor(Color(hex: "E6E6E6"))
                Text(module.statusHint)
                    .font(.subheadline)
                    .foregroundColor(Color(hex: "9A9A9A"))
                    .accessibilityIdentifier("lessonList.progressLabel")
            }

            Spacer(minLength: 16)

            VStack(alignment: .trailing, spacing: 6) {
                Text("\(module.percentComplete)%")
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundColor(Color(hex: "F5A623"))
                ProgressBarView(value: module.progress, color: Color(hex: "F5A623"))
                    .frame(width: 140)
            }
            .accessibilityIdentifier("lessonList.percent")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - Rows

    private func rows(_ module: LearningModule) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(model.lessonListings) { listing in
                LessonRowView(
                    listing: listing,
                    isUpNext: model.nextIncompleteListing?.id == listing.id
                ) {
                    model.select(lessonID: listing.id)
                }
            }

            Text(footerLine(module))
                .font(.caption)
                .foregroundColor(Color(hex: "9A9A9A"))
                .padding(.top, 4)
        }
    }

    private func footerLine(_ module: LearningModule) -> String {
        if module.lessonsRemaining == 0 {
            return "Module complete."
        }
        let lessons = module.lessonsRemaining == 1 ? "lesson" : "lessons"
        return "\(module.lessonsRemaining) \(lessons) left · \(module.percentComplete)% of \(module.title) complete"
    }

    private func emptyModule(_ module: LearningModule) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No lessons in \(module.title) yet")
                .font(.headline)
                .foregroundColor(Color(hex: "E6E6E6"))
            Text("The seed content has no lessons for this module.")
                .font(.callout)
                .foregroundColor(Color(hex: "9A9A9A"))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: "2A2A2A"))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityIdentifier("lessonList.empty")
    }

    private var noModule: some View {
        VStack(spacing: 10) {
            Text("No module selected")
                .font(.title3.weight(.semibold))
                .foregroundColor(Color(hex: "E6E6E6"))
            Button("Choose a module") {
                model.selectTab(.lessons)
            }
            .buttonStyle(.bordered)
            .tint(Color(hex: "8B5A2B"))
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("lessonList.noModule")
    }
}

/// One lesson row: state, title, position/time summary, and an "Up next" badge.
struct LessonRowView: View {
    let listing: LessonListing
    /// `true` for the first incomplete lesson, so the list points at where to go.
    let isUpNext: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: listing.isCompleted ? "checkmark.seal.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(listing.isCompleted ? Color(hex: "4CAF50") : Color(hex: "9A9A9A"))
                    .accessibilityLabel(Text(listing.completionLabel))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(verbatim: listing.title)
                            .font(.headline)
                            .foregroundColor(Color(hex: "E6E6E6"))
                        if isUpNext && !listing.isCompleted {
                            Text("Up next")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(Color(hex: "1E1E1E"))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(hex: "F5A623"))
                                .clipShape(Capsule())
                        }
                    }
                    Text(verbatim: listing.summary)
                        .font(.caption)
                        .foregroundColor(Color(hex: "9A9A9A"))
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    // ban-0mv: wood (2.46:1 on the panel) failed AA as a
                    // foreground; textDim (5.10:1) keeps the affordance legible.
                    .foregroundColor(Color(hex: "9A9A9A"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: "2A2A2A"))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color(hex: "8B5A2B").opacity(0.45), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lessonList.row.\(listing.id)")
        .accessibilityHint("Opens \(listing.title)")
    }
}

#Preview {
    LessonListView(model: LearningViewModel(database: nil))
}
