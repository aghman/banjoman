import SwiftUI

/// ban-if3.4 — Cmd+1…5 sidebar navigation.
///
/// The shortcuts live in a menu (not on the sidebar rows) so keyboard-only
/// navigation reaches every module regardless of which control holds focus,
/// and so they are discoverable in the menu bar. The key table is exposed as
/// pure data (tested in AccessibilityTests) so the mapping can never drift
/// from the sidebar order.
extension BanjomanApp.Module {

    /// Sidebar order, == Cmd+1 through Cmd+5.
    static let navigationOrder: [BanjomanApp.Module] = [.dashboard, .tuner, .library, .lessons, .metronome]

    /// The digit this module answers to (Character, for testing).
    var navigationKey: Character {
        switch self {
        case .dashboard: return "1"
        case .tuner: return "2"
        case .library: return "3"
        case .lessons: return "4"
        case .metronome: return "5"
        }
    }

    /// Must match the sidebar `Label` text so the menu and list agree.
    var menuTitle: String {
        switch self {
        case .dashboard: return "Dashboard"
        case .tuner: return "Tuner"
        case .library: return "Library"
        case .lessons: return "Lessons"
        case .metronome: return "Metronome"
        }
    }

    var keyEquivalent: KeyEquivalent { KeyEquivalent(navigationKey) }
}

/// The "Go To" menu backing Cmd+1…5.
struct AppNavigationCommands: Commands {
    var selection: Binding<BanjomanApp.Module>

    var body: some Commands {
        CommandMenu("Go To") {
            Button("Dashboard") { selection.wrappedValue = .dashboard }
                .keyboardShortcut(BanjomanApp.Module.dashboard.keyEquivalent, modifiers: .command)
            Button("Tuner") { selection.wrappedValue = .tuner }
                .keyboardShortcut(BanjomanApp.Module.tuner.keyEquivalent, modifiers: .command)
            Button("Library") { selection.wrappedValue = .library }
                .keyboardShortcut(BanjomanApp.Module.library.keyEquivalent, modifiers: .command)
            Button("Lessons") { selection.wrappedValue = .lessons }
                .keyboardShortcut(BanjomanApp.Module.lessons.keyEquivalent, modifiers: .command)
            Button("Metronome") { selection.wrappedValue = .metronome }
                .keyboardShortcut(BanjomanApp.Module.metronome.keyEquivalent, modifiers: .command)
        }
    }
}
