import SwiftUI

/// Module browser (ban-02f.1): the Rudiments → Rolls → Chords → Songs path as
/// cards, each showing its unlock state and completion.
///
/// The states come from `LearningViewModel.modules`, i.e. from `LearningPath`
/// gating on the observed `lessons` / `user_progress` rows, so a card changes the
/// moment a completion is written. Locked cards are dimmed, refuse selection, and
/// say which module and percentage opens them.
///
/// Selecting an unlocked card stores `selectedModuleID` on the model; the lesson
/// list for that module is ban-02f.2's destination.
struct ModuleBrowserView: View {
    let model: LearningViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                pathStrip

                if !model.isAvailable {
                    storeBanner
                }

                cards
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(hex: "1E1E1E"))
    }

    // MARK: - Path breadcrumb

    /// One line that reads like the learning path: name + lock state per module.
    private var pathStrip: some View {
        HStack(spacing: 10) {
            ForEach(Array(model.modules.enumerated()), id: \.element.id) { index, module in
                if index > 0 {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Color(hex: "9A9A9A"))
                }
                HStack(spacing: 4) {
                    Image(systemName: module.isUnlocked ? "lock.open" : "lock.fill")
                        .font(.caption2)
                    Text(module.title)
                        .font(.callout)
                }
                .foregroundColor(module.isUnlocked ? Color(hex: "F5A623") : Color(hex: "9A9A9A"))
            }
            Spacer()
        }
        .accessibilityIdentifier("moduleBrowser.pathStrip")
    }

    // MARK: - Cards

    private var cards: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 280, maximum: 420), spacing: 16)],
            alignment: .leading,
            spacing: 16
        ) {
            ForEach(model.modules) { module in
                ModuleCardView(
                    module: module,
                    isSelected: model.selectedModuleID == module.id,
                    isNext: model.continueModuleID == module.id
                ) {
                    model.select(moduleID: module.id)
                }
            }
        }
    }

    private var storeBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundColor(Color(hex: "FFC107"))
            Text(model.errorMessage ?? LearningViewModel.storeUnavailableMessage)
                .font(.callout)
                .foregroundColor(Color(hex: "9A9A9A"))
        }
        .padding(12)
        .background(Color(hex: "2A2A2A"))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityIdentifier("moduleBrowser.storeBanner")
    }
}

/// One module card: title, state badge, progress bar, and what is left to do.
struct ModuleCardView: View {
    let module: LearningModule
    let isSelected: Bool
    /// `true` for the module "Continue" opens, so the next step stands out.
    let isNext: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(module.title)
                        .font(.headline)
                        .foregroundColor(titleColor)
                    if isNext && module.isUnlocked {
                        Text("Next")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(Color(hex: "1E1E1E"))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(hex: "F5A623"))
                            .clipShape(Capsule())
                    }
                    Spacer()
                    Image(systemName: badgeSymbol)
                        .foregroundColor(badgeColor)
                }

                ProgressBarView(value: module.progress, color: badgeColor)

                HStack {
                    Text(module.status.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(badgeColor)
                    Spacer()
                    Text("\(module.percentComplete)%")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(Color(hex: "9A9A9A"))
                }

                Text(module.statusHint)
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .background(Color(hex: "2A2A2A"))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(borderColor, lineWidth: isSelected ? 2 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(module.isUnlocked ? 1 : 0.6)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("moduleBrowser.card.\(module.id)")
        .accessibilityHint(module.isUnlocked ? "Opens \(module.title)" : module.statusHint)
    }

    private var titleColor: Color {
        module.isUnlocked ? Color(hex: "E6E6E6") : Color(hex: "9A9A9A")
    }

    private var badgeSymbol: String {
        switch module.status {
        case .locked: return "lock.fill"
        case .available: return "lock.open"
        case .inProgress: return "circle.dotted"
        case .complete: return "checkmark.seal.fill"
        }
    }

    private var badgeColor: Color {
        switch module.status {
        case .locked: return Color(hex: "9A9A9A")
        case .available: return Color(hex: "F5A623")
        case .inProgress: return Color(hex: "FFC107")
        case .complete: return Color(hex: "4CAF50")
        }
    }

    private var borderColor: Color {
        if isSelected { return Color(hex: "F5A623") }
        return Color(hex: "8B5A2B").opacity(module.isUnlocked ? 0.5 : 0.25)
    }
}

/// Thin completion bar in the app's palette (`ProgressView`'s tint is not
/// reliable for a 4pt track on macOS).
struct ProgressBarView: View {
    let value: Double
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(hex: "1E1E1E"))
                Capsule()
                    .fill(color)
                    .frame(width: max(0, min(1, value)) * geometry.size.width)
            }
        }
        .frame(height: 4)
    }
}

#Preview {
    ModuleBrowserView(model: LearningViewModel(database: nil))
}
