import SwiftUI

@main
struct BanjomanApp: App {
    @State private var tunerModel = TunerViewModel()
    @State private var playbackModel = PlaybackViewModel()
    // Owned here (not by MetronomeView) so metronome state survives view switches — ban-959.2.
    @State private var metronomeModel = MetronomeViewModel()
    // Same reason for the Lessons hub: tab and module selection survive switching
    // sidebar modules (ban-02f.1).
    @State private var learningModel = LearningViewModel.live()
    @State private var selectedModule: Module = .dashboard

    init() {
        // Open (or create) the local GRDB store and run migrations before the
        // first window appears. Failures are logged, not fatal — the UI still
        // launches if the store cannot be opened.
        guard let database = AppDatabase.bootstrap() else { return }

        // First launch: fill the lessons table from the bundled seed content.
        // No-op once lessons exist, so relaunches never duplicate it.
        do {
            try SeedDataLoader.bundled().seed(into: database)
        } catch {
            NSLog("Banjoman: could not seed learning content: \(error)")
        }

        // Practice log (ban-02f.4): when a player session closes, log the time
        // actually played. The practice log model is owned by the hub model, so
        // the session appears in the tab live.
        let practiceLog = learningModel.practiceLog
        playbackModel.onSessionEnded = { summary in
            practiceLog.recordPlayback(summary)
        }
    }

    enum Module: String, CaseIterable {
        case dashboard
        case tuner
        case library
        case lessons
        case metronome
    }

    var body: some Scene {
        WindowGroup {
            NavigationSplitView {
                sidebar
                    .navigationSplitViewColumnWidth(200)
            } detail: {
                detailView
            }
            .preferredColorScheme(.dark)
            .frame(minWidth: 900, minHeight: 600)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $selectedModule) {
            Section {
                Label("Dashboard", systemImage: "house")
                    .tag(Module.dashboard)
                Label("Tuner", systemImage: "tuningfork")
                    .tag(Module.tuner)
                Label("Library", systemImage: "music.note.list")
                    .tag(Module.library)
                Label("Lessons", systemImage: "book")
                    .tag(Module.lessons)
                Label("Metronome", systemImage: "metronome")
                    .tag(Module.metronome)
            }
        }
        .listStyle(SidebarListStyle())
        .background(Color(hex: "8B5A2B").opacity(0.15))
    }

    // MARK: - Detail

    @ViewBuilder
    private var detailView: some View {
        switch selectedModule {
        case .dashboard:
            DashboardView()
        case .tuner:
            TunerView()
        case .library:
            LibraryView(playbackModel: playbackModel)
        case .lessons:
            LessonsHubView(model: learningModel)
        case .metronome:
            MetronomeView(model: metronomeModel)
        }
    }
}

// MARK: - Placeholders

struct DashboardView: View {
    var body: some View {
        VStack {
            Text("Dashboard")
                .font(.largeTitle)
                .foregroundColor(Color(hex: "E6E6E6"))
            Text("Practice summary, quick tune, recent imports")
                .foregroundColor(Color(hex: "9A9A9A"))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: "1E1E1E"))
    }
}

struct LibraryView: View {
    let playbackModel: PlaybackViewModel
    @State private var importModel = ImportViewModel.live()
    @State private var isImportSheetPresented = false

    var body: some View {
        HSplitView {
            // List
            VStack {
                Text("Library")
                    .font(.largeTitle)
                    .foregroundColor(Color(hex: "E6E6E6"))
                Text("Import .tef, .musicxml, .gp5, .mid files")
                    .foregroundColor(Color(hex: "9A9A9A"))
                Button("Import…") { isImportSheetPresented = true }
                    .padding(.top, 8)
                Spacer()
            }
            .frame(minWidth: 300)
            .background(Color(hex: "1E1E1E"))

            // Preview with playback controls
            VStack {
                PlaybackControlsView(model: playbackModel)
                    .frame(width: 400)
                Spacer()
            }
            .background(Color(hex: "1E1E1E"))
        }
        .sheet(isPresented: $isImportSheetPresented) {
            ImportSheet(model: importModel)
        }
    }
}

struct LessonsPlaceholderView: View {
    var body: some View {
        Text("Lessons — coming soon")
            .foregroundColor(Color(hex: "9A9A9A"))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(hex: "1E1E1E"))
    }
}

struct MetronomePlaceholderView: View {
    var body: some View {
        Text("Metronome — coming soon")
            .foregroundColor(Color(hex: "9A9A9A"))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(hex: "1E1E1E"))
    }
}