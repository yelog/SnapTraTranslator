import SwiftUI
import Combine
import SwiftData

// Separate from the lookup log so disabling or clearing history cannot erase
// manually saved words, and two source languages can share the same spelling.
@Model
final class WordFavorite {
    @Attribute(.unique) var key: String
    var word: String
    var sourceLanguageIdentifier: String?
    var definitionText: String?
    var example: String?
    var savedAt: Date
    var nextReviewDate: Date?
    var reviewStage: Int

    init(word: String, language: String?, definition: String?, example: String? = nil, now: Date = Date()) {
        key = Self.key(for: word, language: language)
        self.word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        sourceLanguageIdentifier = language
        definitionText = definition
        self.example = example
        savedAt = now
        nextReviewDate = now
        reviewStage = 0
    }

    static func key(for word: String, language: String?) -> String {
        let normalized = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(language?.lowercased() ?? ""):\(normalized)"
    }
}

@MainActor
final class WordFavoriteStore: ObservableObject {
    private let container: ModelContainer?
    private let context: ModelContext?
    @Published private(set) var records: [String: WordFavorite] = [:]
    @Published private(set) var errorMessage: String?

    init(inMemory: Bool, storeURL: URL? = nil) {
        do {
            let schema = Schema([WordFavorite.self])
            let configuration: ModelConfiguration
            if let storeURL {
                configuration = ModelConfiguration(
                    "SnapTraFavorites", schema: schema, url: storeURL, cloudKitDatabase: .none
                )
            } else {
                configuration = ModelConfiguration(
                    "SnapTraFavorites", schema: schema, isStoredInMemoryOnly: inMemory, cloudKitDatabase: .none
                )
            }
            let container = try ModelContainer(for: schema, configurations: [configuration])
            let context = ModelContext(container)
            context.autosaveEnabled = false
            let favorites = try context.fetch(FetchDescriptor<WordFavorite>())
            self.container = container
            self.context = context
            records = Dictionary(uniqueKeysWithValues: favorites.map { ($0.key, $0) })
        } catch {
            container = nil
            context = nil
            errorMessage = L("Could not open favorites.")
        }
    }

    func matching(searchText: String, language: String?) -> [WordFavorite] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return records.values.filter {
            (language == nil || $0.sourceLanguageIdentifier == language) &&
            (query.isEmpty || $0.word.localizedCaseInsensitiveContains(query))
        }.sorted { $0.savedAt > $1.savedAt }
    }

    @discardableResult
    func save(word: String, language: String?, definition: String, example: String? = nil) -> Bool {
        let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        let definition = definition.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty, !definition.isEmpty else { return false }
        let key = WordFavorite.key(for: word, language: language)
        return mutate { context, records in
            if let existing = records[key] {
                existing.definitionText = definition
                if let example { existing.example = example }
            } else {
                let favorite = WordFavorite(word: word, language: language, definition: definition, example: example)
                context.insert(favorite)
                records[key] = favorite
            }
        }
    }

    @discardableResult
    func remove(key: String) -> Bool {
        mutate { context, records in
            if let favorite = records.removeValue(forKey: key) { context.delete(favorite) }
        }
    }

    @discardableResult
    func removeExample(key: String) -> Bool {
        mutate { _, records in records[key]?.example = nil }
    }

    @discardableResult
    func clear() -> Bool {
        mutate { context, records in
            for favorite in records.values { context.delete(favorite) }
            records.removeAll()
        }
    }

    @discardableResult
    func review(key: String, remembered: Bool) -> Bool {
        mutate { _, records in
            guard let favorite = records[key] else { return }
            if !remembered { favorite.reviewStage = 0 }
            if favorite.reviewStage < EbbinghausInterval.stages.count {
                favorite.nextReviewDate = EbbinghausInterval.nextReviewDate(for: favorite.reviewStage)
                if remembered { favorite.reviewStage += 1 }
            } else {
                favorite.nextReviewDate = nil
            }
        }
    }

    private func mutate(_ changes: (ModelContext, inout [String: WordFavorite]) -> Void) -> Bool {
        guard let context else { return false }
        var updated = records
        changes(context, &updated)
        do {
            try context.save()
            records = updated
            errorMessage = nil
            return true
        } catch {
            context.rollback()
            errorMessage = L("Could not save changes.")
            return false
        }
    }
}

struct WordFavoriteButton: View {
    @ObservedObject private var favorites: WordFavoriteStore
    let content: OverlayContent
    let example: String?

    init(service: LearningService, content: OverlayContent, example: String? = nil) {
        favorites = service.favorites
        self.content = content
        self.example = example
    }

    private var key: String {
        WordFavorite.key(for: content.word, language: content.sourceLanguageIdentifier)
    }

    var body: some View {
        let favorite = favorites.records[key]
        let definition = AppModel.learningDefinitionText(from: content) ?? favorite?.definitionText
        let label = favorite == nil ? L("Add to Favorites") : L("Remove from Favorites")
        let hint = example != nil && favorite?.example != example ? "\n" + L("Right-click to save the excerpt separately.") : ""
        let help = favorites.errorMessage ?? (definition == nil ? L("No saved meaning") : label + hint)
        Button {
            if favorite != nil {
                favorites.remove(key: key)
            } else if let definition {
                save(definition: definition)
            }
        } label: {
            Image(systemName: favorites.errorMessage != nil ? "exclamationmark.triangle" : (favorite == nil ? "bookmark" : "bookmark.fill"))
                .foregroundStyle(favorite == nil ? Color.secondary : Color.accentColor)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(definition == nil && favorite == nil)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityIdentifier("wordFavorite")
        .contextMenu {
            if let example, !example.isEmpty, let definition, favorite?.example != example {
                Text(example)
                    .lineLimit(2)
                Button(L("Save with this excerpt")) { save(definition: definition, example: example) }
            }
            if favorite?.example != nil {
                Button(L("Remove saved excerpt")) { favorites.removeExample(key: key) }
            }
        }
    }

    private func save(definition: String, example: String? = nil) {
        favorites.save(word: content.word, language: content.sourceLanguageIdentifier, definition: definition, example: example)
    }
}

/// The context toolbar saves the reviewed excerpt. The word card still
/// saves just the word unless the user explicitly includes its example.
struct FavoriteExcerptButton: View {
    @ObservedObject var favorites: WordFavoriteStore
    let word: OverlayContent
    let excerpt: String

    var body: some View {
        let key = WordFavorite.key(for: word.word, language: word.sourceLanguageIdentifier)
        let favorite = favorites.records[key]
        if let definition = AppModel.learningDefinitionText(from: word) ?? favorite?.definitionText {
            let saved = favorite?.example == excerpt
            let title = saved ? L("Remove saved excerpt") : L("Save with this excerpt")
            Button {
                if saved {
                    favorites.removeExample(key: key)
                } else {
                    favorites.save(
                        word: word.word, language: word.sourceLanguageIdentifier,
                        definition: definition, example: excerpt
                    )
                }
            } label: {
                Image(systemName: saved ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(saved ? Color.accentColor : Color.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityIdentifier("favoriteContextExcerpt")
            .help(favorites.errorMessage ?? title)
        }
    }
}

extension WordFavorite: LearningExportRecord {
    var exportWord: String { word }
    var exportSourceLanguageIdentifier: String? { sourceLanguageIdentifier }
    var exportDefinitionText: String? { [definitionText, example].compactMap { $0 }.joined(separator: "\n") }
    var exportLookupCount: Int { 0 }
    var exportReviewStage: Int { reviewStage }
    var exportIsMastered: Bool { nextReviewDate == nil }
}
