import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct LearningSettingsView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var learningService: LearningService
    @ObservedObject private var favorites: WordFavoriteStore
    let hidesScrollIndicator: Bool
    @State private var searchText = ""
    @State private var filterMode: LearningWordFilter = .all
    @State private var showsFavorites = false
    @State private var sourceLanguageFilter: String?
    @State private var showingDisableConfirmation = false
    @State private var showingClearConfirmation = false
    @State private var showingClearFavoritesConfirmation = false
    @State private var showingCleanupConfirmation = false
    @State private var showingCleanupSettings = false
    @State private var disableRecordCount = 0
    @State private var isCheckingDisableAvailability = false
    @State private var cleanupResultMessage: String?
    @State private var cleanupResultIsError = false
    @State private var exportResultMessage: String?
    @State private var searchTask: Task<Void, Never>?

    init(learningService: LearningService, hidesScrollIndicator: Bool = false) {
        self.learningService = learningService
        self.favorites = learningService.favorites
        self.hidesScrollIndicator = hidesScrollIndicator
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerRow
            collectionPicker
            searchAndFilterBar
            if showsFavorites {
                favoriteList
            } else {
                wordListView
            }
        }
        .onAppear {
            if !model.settings.learningEnabled && !favorites.records.isEmpty { showsFavorites = true }
            Task {
                await reloadWords()
                await Task.yield()
                await learningService.refreshSummaryCounts()
                await Task.yield()
                await learningService.refreshAvailableLanguageIdentifiers()
            }
        }
        .onChange(of: searchText) { _, _ in
            scheduleSearchReload()
        }
        .onChange(of: filterMode) { _, _ in
            reloadWordsImmediately()
        }
        .onChange(of: availableLanguages) { _, languages in
            if let sourceLanguageFilter, !languages.contains(sourceLanguageFilter) {
                self.sourceLanguageFilter = nil
            }
        }
        .onChange(of: showsFavorites) { _, _ in
            reloadWordsImmediately()
        }
        .onChange(of: sourceLanguageFilter) { _, _ in
            reloadWordsImmediately()
        }
        .onDisappear {
            searchTask?.cancel()
        }
        .sheet(isPresented: $showingCleanupSettings) {
            cleanupSettingsSheet
        }
        .confirmationDialog(
            L("Cleanup Old Records?"),
            isPresented: $showingCleanupConfirmation,
            titleVisibility: .visible
        ) {
            Button(L("Cleanup"), role: .destructive) {
                cleanupOldRecords()
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("This will delete mastered words older than %lld days and remove excess records beyond %lld.", model.settings.learningCleanupDays, model.settings.learningMaxRecords))
        }
        .confirmationDialog(
            L("Clear lookup history"),
            isPresented: $showingClearConfirmation,
            titleVisibility: .visible
        ) {
            Button(L("Clear All"), role: .destructive) {
                Task {
                    let cleared = await learningService.clearAllData()
                    cleanupResultIsError = !cleared
                    cleanupResultMessage = cleared
                        ? L("Lookup history cleared")
                        : L("Failed to clear learning data")
                }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Delete lookup history? Favorites will be kept."))
        }
        .confirmationDialog(
            L("Clear favorites"),
            isPresented: $showingClearFavoritesConfirmation,
            titleVisibility: .visible
        ) {
            Button(L("Clear favorites"), role: .destructive) { favorites.clear() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Delete all favorites and saved excerpts? This cannot be undone."))
        }
        .confirmationDialog(
            L("Stop recording lookups?"),
            isPresented: $showingDisableConfirmation,
            titleVisibility: .visible
        ) {
            Button(L("Turn Off and Keep Records")) {
                model.settings.learningEnabled = false
            }
            Button(L("Turn Off and Clear Records"), role: .destructive) {
                turnOffLearningAndClearRecords()
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Keep or clear %lld existing records. Favorites will be kept.", disableRecordCount))
        }
    }

    private var cleanupSettingsSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Auto Cleanup"))
                        .font(.headline)
                    Text(L("This will delete mastered words older than %lld days and remove excess records beyond %lld.", model.settings.learningCleanupDays, model.settings.learningMaxRecords))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(L("Close")) {
                    showingCleanupSettings = false
                }
                .keyboardShortcut(.cancelAction)
            }

            Divider()

            cleanupToggle

            HStack(alignment: .bottom, spacing: 16) {
                cleanupFields
                Spacer()
                cleanupNowButton
            }

            if let message = cleanupResultMessage {
                statusMessage(message, color: cleanupResultIsError ? .red : .green) {
                    cleanupResultMessage = nil
                }
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private var cleanupToggle: some View {
        Toggle(L("Enable"), isOn: $model.settings.learningAutoCleanup)
            .toggleStyle(.switch)
            .controlSize(.small)
    }

    private var cleanupFields: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(L("Max Records:"))
                    .font(.caption)
                TextField("", value: $model.settings.learningMaxRecords, formatter: NumberFormatter())
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 60)
                    .controlSize(.small)
            }

            HStack(spacing: 8) {
                Text(L("Cleanup Days:"))
                    .font(.caption)
                TextField("", value: $model.settings.learningCleanupDays, formatter: NumberFormatter())
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 60)
                    .controlSize(.small)
            }
        }
    }

    private var cleanupNowButton: some View {
        Button {
            presentCleanupConfirmation()
        } label: {
            Text(L("Cleanup Now"))
                .font(.caption)
        }
        .controlSize(.small)
    }

    private var headerRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(L("Word Learning"))
                    .font(.headline)
                    .fixedSize()
                Spacer(minLength: 4)
                Toggle(L("Record lookups on this Mac"), isOn: learningEnabledBinding)
                    .font(.callout)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .layoutPriority(1)
                    .disabled(isCheckingDisableAvailability)
                managementMenu
            }
            Text(model.settings.learningEnabled
                ? L("Favorites are separate from lookup history and are never removed by automatic cleanup.")
                : L("You can still bookmark, review, and export words."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var collectionPicker: some View {
        HStack {
            Picker(L("Word Learning"), selection: $showsFavorites) {
                Text(L("Lookup history")).tag(false)
                Text("\(L("Favorites")) \(favorites.records.count)").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            Spacer(minLength: 4)
            Button {
                QuickReviewWindowController.show(service: learningService)
            } label: {
                Label(L("Review 3 Words"), systemImage: "rectangle.stack")
            }
        }
    }

    private var searchAndFilterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                searchAndFilterControlsRow
                searchAndFilterControlsStack
            }

            if !showsFavorites { filterPicker }
            if let error = favorites.errorMessage {
                Text(error).font(.caption).foregroundStyle(.red)
            }

            if let message = exportResultMessage {
                statusMessage(message, color: message.hasPrefix(L("Export failed")) ? .red : .green) {
                    exportResultMessage = nil
                }
            }

            if let message = cleanupResultMessage, !showingCleanupSettings {
                statusMessage(message, color: cleanupResultIsError ? .red : .green) {
                    cleanupResultMessage = nil
                }
            }
        }
    }

    private var searchAndFilterControlsRow: some View {
        HStack(spacing: 12) {
            searchField
                .frame(minWidth: 220, maxWidth: .infinity)

            languagePicker
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var searchAndFilterControlsStack: some View {
        VStack(alignment: .leading, spacing: 8) {
            searchField
                .frame(maxWidth: .infinity)

            languagePicker
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(L("Search words..."), text: $searchText)
                .textFieldStyle(.plain)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(8)
    }

    private var filterPicker: some View {
        Picker(L("Lookup history"), selection: $filterMode) {
            ForEach(LearningWordFilter.allCases, id: \.self) { mode in
                Text(filterTitle(for: mode)).tag(mode)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
    }

    private var languagePicker: some View {
        Picker(L("Language"), selection: $sourceLanguageFilter) {
            Text(L("All Languages")).tag(String?.none)
            ForEach(availableLanguages, id: \.self) { identifier in
                Text(LearningLanguageDisplay.name(for: identifier)).tag(Optional(identifier))
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(width: 130)
    }

    private var availableLanguages: [String] {
        if showsFavorites {
            return Set(favorites.records.values.compactMap(\.sourceLanguageIdentifier)).sorted()
        }
        return learningService.availableLanguageIdentifiers
    }

    private var matchingFavorites: [WordFavorite] {
        favorites.matching(searchText: searchText, language: sourceLanguageFilter)
    }

    private var managementMenu: some View {
        Menu {
            Menu(L("Export")) {
                Button {
                    exportWords(format: .plainText)
                } label: {
                    Label(L("TXT"), systemImage: "doc.text")
                }

                Button {
                    exportWords(format: .ankiTSV)
                } label: {
                    Label(L("Anki"), systemImage: "square.and.arrow.up")
                }

                Button {
                    exportWords(format: .csv)
                } label: {
                    Label(L("CSV"), systemImage: "tablecells")
                }
            }
            .disabled(showsFavorites ? matchingFavorites.isEmpty : learningService.visibleRows.isEmpty)

            Divider()

            if showsFavorites {
                Button(role: .destructive) {
                    showingClearFavoritesConfirmation = true
                } label: {
                    Label(L("Clear favorites"), systemImage: "trash")
                }
                .disabled(favorites.records.isEmpty)
            } else {
                Button {
                    showingCleanupSettings = true
                } label: {
                    Label(L("Auto Cleanup"), systemImage: "clock.arrow.circlepath")
                }

                Button {
                    presentCleanupConfirmation()
                } label: {
                    Label(L("Cleanup Now"), systemImage: "trash.slash")
                }

                Divider()

                Button(role: .destructive) {
                    showingClearConfirmation = true
                } label: {
                    Label(L("Clear lookup history"), systemImage: "trash")
                }
            }
        } label: {
            Label(L("Manage"), systemImage: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func filterTitle(for mode: LearningWordFilter) -> String {
        let count: Int
        switch mode {
        case .all:
            count = learningService.totalWordCount
        case .pendingReview:
            count = learningService.pendingReviewCount
        case .mastered:
            count = learningService.masteredCount
        }
        return "\(mode.title) \(count)"
    }

    @ViewBuilder
    private var favoriteList: some View {
        let matches = matchingFavorites
        if matches.isEmpty {
            ContentUnavailableView {
                Label(favorites.records.isEmpty ? L("No favorites yet") : L("No matching words"), systemImage: "bookmark")
            } description: {
                if favorites.records.isEmpty {
                    Text(L("Select the bookmark on a word card to save it on this Mac."))
                }
            }
            .frame(maxHeight: .infinity)
        } else {
            List(matches, id: \.key) { favorite in
                let key = favorite.key
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(favorite.word).font(.headline)
                            Text(LearningLanguageDisplay.name(for: favorite.sourceLanguageIdentifier))
                                .foregroundStyle(.secondary)
                            if let date = favorite.nextReviewDate {
                                Label(WordRecordRowModel.formatReviewDate(date) ?? "", systemImage: "calendar")
                                    .font(.caption)
                                    .foregroundStyle(date <= Date() ? Color.orange : Color.secondary)
                            } else {
                                Text(L("Mastered")).font(.caption).foregroundStyle(.green)
                            }
                        }
                        Text(favorite.definitionText ?? L("No saved meaning"))
                            .foregroundStyle(.secondary)
                        if let example = favorite.example {
                            Text(example).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .textSelection(.enabled)
                    Spacer()
                    Menu {
                        if favorite.example != nil {
                            Button(L("Remove saved excerpt")) { favorites.removeExample(key: key) }
                        }
                        Button(L("Remove from Favorites"), role: .destructive) { favorites.remove(key: key) }
                    } label: {
                        Image(systemName: "ellipsis.circle").frame(width: 22, height: 22)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .accessibilityLabel(L("More"))
                }
                .padding(.vertical, 5)
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .scrollIndicators(hidesScrollIndicator ? .hidden : .automatic, axes: .vertical)
        }
    }

    private var wordListView: some View {
        Group {
            if learningService.visibleRows.isEmpty {
                if learningService.isLoadingPage {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    emptyStateView
                }
            } else {
                List {
                    ForEach(learningService.visibleRows) { row in
                        wordRow(for: row)
                            .equatable()
                            .onAppear {
                                requestNextPageIfNeeded(after: row)
                            }
                    }

                    if learningService.isLoadingPage {
                        HStack {
                            Spacer()
                            ProgressView()
                                .controlSize(.small)
                            Spacer()
                        }
                        .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
                .scrollIndicators(hidesScrollIndicator ? .hidden : .automatic, axes: .vertical)
                .background(
                    ScrollViewScrollerConfigurator(
                        hidesVerticalScroller: hidesScrollIndicator
                    )
                )
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func wordRow(for row: WordRecordRowModel) -> WordRecordRow {
        WordRecordRow(
            row: row,
            onMarkMastered: {
                guard let record = learningService.wordRecord(for: row.id) else { return }
                Task {
                    await learningService.markAsMastered(record)
                }
            },
            onMarkReviewed: {
                guard let record = learningService.wordRecord(for: row.id) else { return }
                Task {
                    await learningService.markAsReviewed(record)
                }
            },
            onReset: {
                guard let record = learningService.wordRecord(for: row.id) else { return }
                Task {
                    await learningService.resetReview(record)
                }
            },
            onDelete: {
                guard let record = learningService.wordRecord(for: row.id) else { return }
                Task {
                    await learningService.deleteWord(record)
                }
            }
        )
    }

    private var emptyStateView: some View {
        let filtered = !searchText.isEmpty || sourceLanguageFilter != nil || filterMode != .all
        return VStack(spacing: 12) {
            Image(systemName: filtered ? "magnifyingglass" : (model.settings.learningEnabled ? "book.closed" : "pause.circle"))
                .font(.system(size: 48))
                .foregroundStyle(.tertiary)
            Text(filtered ? L("No matching words") : (model.settings.learningEnabled ? L("No words yet") : L("Lookup history is off")))
                .font(.headline)
                .foregroundStyle(.secondary)
            if !filtered {
                Text(model.settings.learningEnabled
                    ? L("Move your cursor over a word and press the shortcut")
                    : L("Select the bookmark on a word card to save it on this Mac."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func requestNextPageIfNeeded(after row: WordRecordRowModel) {
        guard row.id == paginationTriggerRowID else { return }
        Task {
            await learningService.loadMoreWords()
        }
    }

    private var paginationTriggerRowID: String? {
        guard learningService.hasMoreWords,
              !learningService.isLoadingPage,
              !learningService.visibleRows.isEmpty else {
            return nil
        }

        let triggerIndex = max(learningService.visibleRows.count - 10, 0)
        return learningService.visibleRows[triggerIndex].id
    }

    private func reloadWords() async {
        guard !showsFavorites else { return }
        await learningService.reloadWords(
            filter: filterMode,
            searchText: searchText,
            sourceLanguageIdentifier: sourceLanguageFilter
        )
    }

    private func scheduleSearchReload() {
        searchTask?.cancel()
        searchTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                return
            }

            guard !Task.isCancelled else { return }
            await reloadWords()
        }
    }

    private func reloadWordsImmediately() {
        searchTask?.cancel()
        Task {
            await reloadWords()
        }
    }

    private func cleanupOldRecords() {
        Task {
            let deleted = await learningService.cleanupOldRecords(
                maxRecords: model.settings.learningMaxRecords,
                cleanupDays: model.settings.learningCleanupDays
            )
            cleanupResultIsError = false
            cleanupResultMessage = L("Deleted %lld records", deleted)
        }
    }

    private var learningEnabledBinding: Binding<Bool> {
        Binding(
            get: { model.settings.learningEnabled },
            set: { isEnabled in
                if isEnabled {
                    model.settings.learningEnabled = true
                } else {
                    requestDisableLearning()
                }
            }
        )
    }

    private func requestDisableLearning() {
        guard model.settings.learningEnabled, !isCheckingDisableAvailability else { return }
        isCheckingDisableAvailability = true

        Task {
            let count = await learningService.fetchTotalCount()
            isCheckingDisableAvailability = false

            guard model.settings.learningEnabled else { return }
            guard count > 0 else {
                model.settings.learningEnabled = false
                return
            }

            disableRecordCount = count
            showingDisableConfirmation = true
        }
    }

    private func turnOffLearningAndClearRecords() {
        model.settings.learningEnabled = false

        Task {
            let cleared = await learningService.clearAllData()
            cleanupResultIsError = !cleared
            cleanupResultMessage = cleared
                ? L("Lookup history cleared")
                : L("Failed to clear learning data")
        }
    }

    private func presentCleanupConfirmation() {
        guard showingCleanupSettings else {
            showingCleanupConfirmation = true
            return
        }

        showingCleanupSettings = false
        DispatchQueue.main.async {
            showingCleanupConfirmation = true
        }
    }

    private func exportWords(format: LearningExportFormat) {
        Task {
            let rows: [LearningExportRow]
            if showsFavorites {
                rows = matchingFavorites.map { LearningExportRow(record: $0) }
            } else {
                rows = await learningService.exportRows(
                    filter: filterMode,
                    searchText: searchText,
                    sourceLanguageIdentifier: sourceLanguageFilter
                )
            }
            guard !rows.isEmpty else { return }

            let panel = NSSavePanel()
            panel.title = L("Export Learning Words")
            let name = showsFavorites ? "snaptra-favorites" : "snaptra-learning-words"
            panel.nameFieldStringValue = "\(name).\(format.fileExtension)"
            panel.canCreateDirectories = true
            panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .plainText]

            let response = panel.runModal()
            guard response == .OK, let url = panel.url else { return }

            do {
                let content = LearningExportService.export(rows: rows, format: format)
                try content.write(to: url, atomically: true, encoding: .utf8)
                exportResultMessage = L("Exported %lld words", rows.count)
            } catch {
                exportResultMessage = L("Export failed: %@", error.localizedDescription)
            }
        }
    }

    private func statusMessage(_ message: String, color: Color, clear: @escaping () -> Void) -> some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(color)
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    clear()
                }
            }
    }
}

struct WordRecordRowModel: Identifiable, Equatable {
    let id: String
    let word: String
    let sourceLanguageName: String
    let definitionText: String?
    let lookupCount: Int
    let reviewDateText: String?
    let isMastered: Bool
    let needsReview: Bool

    init(record: WordRecord, now: Date) {
        id = record.word
        word = record.word
        sourceLanguageName = LearningLanguageDisplay.name(for: record.sourceLanguageIdentifier)
        definitionText = record.definitionText?
            .replacingOccurrences(of: "\n", with: " · ")
        lookupCount = record.lookupCount
        reviewDateText = Self.formatReviewDate(record.nextReviewDate)
        isMastered = record.isMastered
        needsReview = !record.isMastered && (record.nextReviewDate ?? .distantFuture) <= now
    }

    fileprivate static func formatReviewDate(_ date: Date?) -> String? {
        guard let date else { return nil }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return L("Today")
        } else if calendar.isDateInTomorrow(date) {
            return L("Tomorrow")
        } else {
            return reviewDateFormatter.string(from: date)
        }
    }

    private static let reviewDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd"
        return formatter
    }()
}

struct WordRecordRow: View, Equatable {
    let row: WordRecordRowModel
    let onMarkMastered: () -> Void
    let onMarkReviewed: () -> Void
    let onReset: () -> Void
    let onDelete: () -> Void

    static func == (lhs: WordRecordRow, rhs: WordRecordRow) -> Bool {
        lhs.row == rhs.row
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(row.word)
                        .font(.system(size: 14, weight: .medium))

                    Text(row.sourceLanguageName)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(nsColor: .tertiarySystemFill))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                    if row.isMastered {
                        Text(L("Mastered"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.12))
                            .clipShape(Capsule())
                    } else if row.needsReview {
                        Text(L("Review"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }

                if let definitionText = row.definitionText,
                   !definitionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(definitionText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 12) {
                    Label("\(row.lookupCount)", systemImage: "eye.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    if let reviewDateText = row.reviewDateText {
                        Label(reviewDateText, systemImage: "calendar")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            HStack(spacing: 8) {
                if row.needsReview {
                    Button {
                        onMarkReviewed()
                    } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    .buttonStyle(.plain)
                    .help(L("Mark as reviewed"))
                    .accessibilityLabel(L("Mark as reviewed"))
                }

                Menu {
                    actionMenuItems
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(L("More"))
                .accessibilityLabel(L("More"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .contextMenu {
            actionMenuItems
        }
    }

    @ViewBuilder
    private var actionMenuItems: some View {
        if !row.isMastered {
            if row.needsReview {
                Button {
                    onMarkReviewed()
                } label: {
                    Label(L("Mark as reviewed"), systemImage: "checkmark.circle")
                }
            }

            Button {
                onMarkMastered()
            } label: {
                Label(L("Mark as mastered"), systemImage: "star")
            }
        } else {
            Button {
                onReset()
            } label: {
                Label(L("Reset review progress"), systemImage: "arrow.counterclockwise")
            }
        }

        Divider()

        Button(role: .destructive) {
            onDelete()
        } label: {
            Label(L("Delete"), systemImage: "trash")
        }
    }
}
