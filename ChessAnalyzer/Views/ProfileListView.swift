import SwiftUI
import UniformTypeIdentifiers

struct ProfileListView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingAdd = false
    @State private var speechVoiceId = UserDefaults.standard.string(forKey: "speechVoiceId") ?? ""
    /// Board color scheme (BoardView reads the same key) and the sound
    /// effects toggle.
    @AppStorage("boardPalette") private var boardPalette = BoardPalette.classic.rawValue
    @State private var soundEffectsOn = UserDefaults.standard.object(forKey: "soundEffectsEnabled") as? Bool ?? true
    /// PGN import: the file picker, busy state, and the last outcome.
    @State private var showPGNImporter = false
    @State private var pgnImportBusy = false
    @State private var pgnImportMessage: String?
    @State private var pgnImportError: String?
    /// Automatic backup UI state.
    @State private var showFolderPicker = false
    @State private var autoBackupBusy = false
    @State private var autoBackupStatus: String?
    @State private var autoBackupFolder = AutoBackup.folderName
    /// Manual export progress: games decoded / total.
    @State private var backupDone = 0
    @State private var backupTotal = 0
    /// Backed by AppStorage so selecting a speed re-renders the picker
    /// immediately (a plain UserDefaults binding does not invalidate the view).
    @AppStorage("analysisSpeed") private var speedName: String = AnalysisSettings.defaultSpeedName
    /// Account awaiting delete confirmation; deletion also wipes its
    /// downloaded games and analyses, so it is always confirmed.
    @State private var pendingDeletion: PlayerProfile? = nil
    /// Backup state: the zip being shared (sheet), import progress, and the
    /// last import's outcome message.
    @State private var backupZipURL: URL?
    @State private var backupBusy = false
    @State private var showImporter = false
    @State private var backupMessage: String?
    @State private var backupError: String?

    var body: some View {
        // Path-based so the app can resume the last game review after a cold
        // launch (AppModel.gamePath persists its last step).
        NavigationStack(
            path: Binding(get: { model.gamePath }, set: { model.gamePath = $0 })
        ) {
            List {
                Section("Accounts") {
                    if model.profiles.isEmpty {
                        Text("Add a chess.com or Lichess account to start downloading games.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.profiles) { profile in
                        NavigationLink(value: GameRoute.games(profile.id)) {
                            ProfileRow(profile: profile, syncState: model.syncStates[profile.id])
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                pendingDeletion = profile
                            } label: {
                                Label("Delete Account…", systemImage: "trash")
                            }
                        }
                    }
                    // Swipe-to-delete routes through the same confirmation.
                    .onDelete { offsets in
                        if let index = offsets.first {
                            pendingDeletion = model.profiles[index]
                        }
                    }
                }

                Section("Analysis") {
                    Picker("Speed per Position", selection: $speedName) {
                        ForEach(Array(AnalysisSettings.movetimeDefaults.keys).sorted(), id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    // Applies to games without their own setting; individual
                    // games can pin a speed from the review toolbar, and
                    // that choice survives re-downloads.
                    Text("Default for new analyses — a game can set its own speed while you review it.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Toggle("Pause to find better moves", isOn: trainingEnabledBinding)
                    Toggle("Include inaccuracies", isOn: inaccuraciesBinding)
                        .disabled(!AnalysisSettings.trainingEnabled)
                    Toggle("Include opponent's moves", isOn: opponentMovesBinding)
                        .disabled(!AnalysisSettings.trainingEnabled)

                    // Text-to-speech voice for training feedback; empty = off.
                    Picker("Spoken feedback", selection: $speechVoiceId) {
                        Text("Off").tag("")
                        ForEach(VoiceCatalog.options) { option in
                            Text(option.displayName).tag(option.id)
                        }
                    }
                    .onChange(of: speechVoiceId) { _ in
                        UserDefaults.standard.set(speechVoiceId, forKey: "speechVoiceId")
                    }
                    // The built-in engine's realism ceiling is the best
                    // installed voice; Premium voices are markedly more
                    // natural but must be downloaded through Settings — no
                    // API can trigger it — so point the way when none exist.
                    if !VoiceCatalog.hasPremiumVoices {
                        // The Settings path to the Voices screen has moved
                        // between iOS versions; search is the stable way in,
                        // and the result list needs disambiguating (Live
                        // Speech and Switch Control also match "Voices").
                        Text("Tip: Premium voices sound much more natural. In Settings, search for “Voices” and open the one under Read & Speak (Spoken Content on older iOS) to download one, then pick it here.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Appearance & Sound") {
                    Picker("Board colors", selection: $boardPalette) {
                        ForEach(BoardPalette.allCases) { palette in
                            Text(palette.label).tag(palette.rawValue)
                        }
                    }

                    Toggle("Sound effects", isOn: $soundEffectsOn)
                        .onChange(of: soundEffectsOn) { enabled in
                            UserDefaults.standard.set(enabled, forKey: "soundEffectsEnabled")
                            if enabled { SoundManager.shared.play(.move) }
                        }
                }

                Section("PGN Files") {
                    Button {
                        showPGNImporter = true
                    } label: {
                        Label("Import PGN…", systemImage: "doc.badge.plus")
                    }
                    .disabled(pgnImportBusy)
                    if pgnImportBusy {
                        Text("Importing…").font(.caption).foregroundStyle(.secondary)
                    }
                    if let pgnImportMessage {
                        Text(pgnImportMessage).font(.caption).foregroundStyle(.secondary)
                    }
                    if let pgnImportError {
                        Text(pgnImportError).font(.caption).foregroundStyle(.red)
                    }
                    Text("Analyze games from any PGN file — a friend's games, a bulk export, a famous game. Re-importing the same file replaces its games.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section("Backup") {
                    // Automatic daily backups into a user-chosen folder
                    // (iCloud Drive's folder included — a Files grant needs
                    // no cloud entitlement).
                    Toggle("Auto-backup daily", isOn: autoBackupToggle)

                    if showFolderPicker {
                        FolderPicker { url in
                            showFolderPicker = false
                            guard let url, url.startAccessingSecurityScopedResource() else { return }
                            defer { url.stopAccessingSecurityScopedResource() }
                            try? AutoBackup.setFolder(url)
                            autoBackupFolder = AutoBackup.folderName ?? url.lastPathComponent
                        }
                    }

                    Button {
                        showFolderPicker = true
                    } label: {
                        Label(autoBackupFolder.map { "Folder: \($0)" } ?? "Choose backup folder…",
                              systemImage: "folder")
                    }

                    Button {
                        autoBackupBusy = true
                        Task {
                            do {
                                try await model.runAutoBackup()
                                autoBackupStatus = "Backed up to \(AutoBackup.folderName ?? "your folder")."
                                backupError = nil
                            } catch {
                                backupError = error.localizedDescription
                            }
                            autoBackupBusy = false
                        }
                    } label: {
                        Label(autoBackupBusy ? "Backing up…" : "Back Up Now",
                              systemImage: "arrow.down.doc")
                    }
                    .disabled(autoBackupBusy || AutoBackup.folderURL() == nil)

                    if let autoBackupStatus {
                        Text(autoBackupStatus).font(.caption).foregroundStyle(.secondary)
                    }
                    if let last = AutoBackup.lastRun {
                        Text("Last automatic backup run: \(last.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        backupBusy = true
                        backupDone = 0
                        backupTotal = 0
                        Task {
                            do {
                                let url = try await model.makeBackupFile { done, total in
                                    Task { @MainActor in
                                        backupDone = done
                                        backupTotal = total
                                    }
                                }
                                backupZipURL = url
                            } catch {
                                backupError = "Could not create the backup: \(error.localizedDescription)"
                            }
                            backupBusy = false
                        }
                    } label: {
                        Label(backupBusy ? "Creating backup…" : "Export Backup", systemImage: "square.and.arrow.up")
                    }
                    .disabled(backupBusy)

                    if backupBusy {
                        // The export decodes every stored game file; an
                        // 8,000-game library is minutes of work, so show the
                        // count rather than a bare spinner.
                        ProgressView(value: Double(backupDone), total: Double(max(backupTotal, 1)))
                        Text("Backing up… \(backupDone) / \(max(backupTotal, 1)) games")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        showImporter = true
                    } label: {
                        Label("Import Backup…", systemImage: "square.and.arrow.down")
                    }
                    .disabled(backupBusy)

                    if let backupMessage {
                        Text(backupMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let backupError {
                        Text(backupError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    NavigationLink(value: GameRoute.scout) {
                        Label("Scout an opponent", systemImage: "binoculars")
                    }
                    NavigationLink(value: GameRoute.play) {
                        Label("Play vs Stockfish", systemImage: "gamecontroller")
                    }
                    NavigationLink {
                        AboutView()
                    } label: {
                        Label("About", systemImage: "info.circle")
                    }
                }
            }
            .fileImporter(
                isPresented: $showPGNImporter,
                allowedContentTypes: [.plainText, .text, .sourceCode, .content],
                allowsMultipleSelection: true
            ) { result in
                pgnImportBusy = true
                pgnImportMessage = nil
                pgnImportError = nil
                Task {
                    do {
                        let urls = try result.get()
                        let count = try await model.importPGNFiles(urls)
                        pgnImportMessage = count > 0
                            ? "Imported \(count) game\(count == 1 ? "" : "s")."
                            : "No games found in the selected files."
                    } catch {
                        pgnImportError = "Import failed: \(error.localizedDescription)"
                    }
                    pgnImportBusy = false
                }
            }
            .navigationDestination(for: GameRoute.self) { route in
                switch route {
                case .games(let profileId):
                    if let profile = model.profiles.first(where: { $0.id == profileId }) {
                        GameListView(profile: profile)
                    }
                case .review(let profileId, let gameId):
                    if let profile = model.profiles.first(where: { $0.id == profileId }),
                       let game = model.games[profileId]?.first(where: { $0.id == gameId }) {
                        GameReviewView(game: game, profile: profile)
                    }
                case .scout:
                    ScoutingView()
                case .scoutFamily(let key):
                    // The scouted family's games, from the in-memory session;
                    // reviewed with the synthetic scouted-handle profile.
                    if let session = model.scoutSession,
                       let profile = model.scoutProfile(),
                       let family = OpeningFamilies.build(
                           games: session.games, username: session.username)
                           .first(where: { $0.key == key }) {
                        OpeningFamilyGamesView(family: family, profile: profile)
                    } else {
                        Text("The scout session has ended — scout the opponent again.")
                            .foregroundStyle(.secondary)
                    }
                case .play:
                    PlayView()
                }
            }
            .navigationTitle("Chess Analyzer")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingAdd = true
                    } label: {
                        Label("Add Account", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingAdd) {
                AddProfileView()
            }
            // The finished backup, ready to hand to Files/AirDrop/mail.
            .sheet(isPresented: Binding(
                get: { backupZipURL != nil },
                set: { if !$0 { backupZipURL = nil } }
            )) {
                VStack(spacing: 16) {
                    Text("Backup ready")
                        .font(.headline)
                    if let url = backupZipURL {
                        ShareLink(item: url) {
                            Label("Share Backup", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Button("Done") { backupZipURL = nil }
                }
                .padding()
                .presentationDetents([.height(220)])
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.json]
            ) { result in
                guard case .success(let url) = result else { return }
                // Security-scoped access for the picked file.
                guard url.startAccessingSecurityScopedResource() else {
                    backupError = "Could not open that file."
                    return
                }
                backupBusy = true
                Task {
                    // The scope must stay open for the whole import, which
                    // runs after this closure returns.
                    defer { url.stopAccessingSecurityScopedResource() }
                    do {
                        let imported = try await model.importBackup(from: url)
                        backupMessage = "Imported \(imported) games."
                        backupError = nil
                    } catch {
                        backupError = "Import failed: \(error.localizedDescription)"
                    }
                    backupBusy = false
                }
            }
            .onAppear {
                // Automatic backup: run the daily backup when due (a revoked
                // folder grant fails silently here; "Back Up Now" reports it).
                if AutoBackup.needsRun() {
                    Task {
                        try? await model.runAutoBackup()
                        autoBackupFolder = AutoBackup.folderName
                    }
                }
                // Names stored by older versions are no longer options; reset.
                if AnalysisSettings.movetimeDefaults[speedName] == nil {
                    speedName = AnalysisSettings.defaultSpeedName
                }
                // Same for voices: a stored selection whose voice left the
                // catalog (Tessa was swapped out for Nicky) shows an empty
                // picker until reset.
                if !speechVoiceId.isEmpty,
                   !VoiceCatalog.options.contains(where: { $0.id == speechVoiceId }) {
                    speechVoiceId = ""
                    UserDefaults.standard.set("", forKey: "speechVoiceId")
                }
            }
            .refreshable {
                await model.syncOnForeground()
            }
            .alert(
                "Delete \(pendingDeletion?.username ?? "")?",
                isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { if !$0 { pendingDeletion = nil } }
                )
            ) {
                Button("Delete", role: .destructive) {
                    if let profile = pendingDeletion {
                        model.removeProfile(profile)
                    }
                    pendingDeletion = nil
                }
                Button("Cancel", role: .cancel) { pendingDeletion = nil }
            } message: {
                if let profile = pendingDeletion {
                    Text("This removes the account and deletes its \(profile.gameCount) downloaded games and analyses from this device. This cannot be undone.")
                }
            }
        }
    }

    private var autoBackupToggle: Binding<Bool> {
        Binding(
            get: { AutoBackup.isEnabled },
            set: { enabled in
                AutoBackup.setEnabled(enabled)
                if enabled, AutoBackup.folderURL() == nil {
                    showFolderPicker = true
                }
                if enabled, AutoBackup.needsRun() {
                    Task { try? await model.runAutoBackup() }
                }
            }
        )
    }

    private var trainingEnabledBinding: Binding<Bool> {
        Binding(
            get: { AnalysisSettings.trainingEnabled },
            set: { AnalysisSettings.trainingEnabled = $0 }
        )
    }

    private var inaccuraciesBinding: Binding<Bool> {
        Binding(
            get: { AnalysisSettings.trainingIncludesInaccuracies },
            set: { AnalysisSettings.trainingIncludesInaccuracies = $0 }
        )
    }

    private var opponentMovesBinding: Binding<Bool> {
        Binding(
            get: { AnalysisSettings.trainingIncludesOpponentMoves },
            set: { AnalysisSettings.trainingIncludesOpponentMoves = $0 }
        )
    }
}

private struct ProfileRow: View {
    let profile: PlayerProfile
    let syncState: SyncState?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(profile.platform == .lichess ? Color.black : Color.green)
                    .overlay(Circle().stroke(Theme.gold.opacity(0.55), lineWidth: 1.2))
                    .frame(width: 38, height: 38)
                // Vector pieces (font glyphs would hit the emoji-rendering bug).
                ChessPieceShape(piece: Character(profile.platform == .lichess ? "N" : "p"))
                    .frame(width: 26, height: 26)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.displayName ?? profile.username)
                    .font(.headline)
                Text("\(profile.platform.displayName) · \(profile.gameCount) games")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                statusLine
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var statusLine: some View {
        switch syncState {
        case .syncing(let message):
            HStack(spacing: 4) {
                ProgressView().controlSize(.small)
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        case .downloading(let fraction, let games):
            HStack(spacing: 6) {
                ProgressView(value: fraction).frame(width: 60)
                Text("Downloading… \(games)").font(.caption).foregroundStyle(.secondary)
            }
        case .analyzing(let done, let total):
            HStack(spacing: 6) {
                ProgressView(value: Double(done) / Double(max(total, 1))).frame(width: 60)
                Text("Analyzing… \(done)/\(total)").font(.caption).foregroundStyle(.secondary)
            }
        case .error(let message):
            Text(message).font(.caption).foregroundStyle(.red).lineLimit(2)
        case .idle, .none:
            if let last = profile.lastSyncAt {
                Text("Synced \(last.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct AddProfileView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    /// Chess.com is the primary platform; it leads the segmented picker.
    @State private var platform: Platform = .chesscom
    @State private var username = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Platform") {
                    Picker("Platform", selection: $platform) {
                        // .imported and .play have no account to add; the
                        // import flow and the play screen create those.
                        ForEach(Platform.allCases.filter { $0 != .imported && $0 != .play }) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Username") {
                    TextField(platform == .lichess ? "e.g. doctoroyale" : "e.g. hikaru", text: $username)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if let error {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                    Text("Public games only — no password or token is needed. Every game is downloaded automatically when the account is added.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section {
                    Button {
                        Task { await add() }
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView() } else { Text("Add Account").bold() }
                            Spacer()
                        }
                    }
                    .disabled(busy || username.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle("Add Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func add() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await model.addProfile(platform: platform, username: username)
            dismiss()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}