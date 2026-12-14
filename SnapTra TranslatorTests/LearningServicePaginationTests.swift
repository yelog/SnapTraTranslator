import SwiftData
import XCTest
@testable import SnapTra_Translator

@MainActor
final class LearningServicePaginationTests: XCTestCase {
    func testReloadLoadsFirstPageAndLoadMoreAppendsRemainingRecords() async throws {
        let context = try makeModelContext()
        try insertWords(count: 125, into: context)

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")

        XCTAssertEqual(service.visibleWords.count, 100)
        XCTAssertEqual(service.visibleRows.map(\.id), service.visibleWords.map(\.word))
        XCTAssertTrue(service.hasMoreWords)

        await service.loadMoreWords()

        XCTAssertEqual(service.visibleWords.count, 125)
        XCTAssertEqual(service.visibleRows.map(\.id), service.visibleWords.map(\.word))
        XCTAssertFalse(service.hasMoreWords)
    }

    func testLoadMoreCanAppendMultiplePages() async throws {
        let context = try makeModelContext()
        try insertWords(count: 275, into: context)

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")
        XCTAssertEqual(service.visibleWords.count, 100)
        XCTAssertTrue(service.hasMoreWords)

        await service.loadMoreWords()
        XCTAssertEqual(service.visibleWords.count, 200)
        XCTAssertEqual(service.visibleRows.count, 200)
        XCTAssertTrue(service.hasMoreWords)

        await service.loadMoreWords()
        XCTAssertEqual(service.visibleWords.count, 275)
        XCTAssertEqual(service.visibleRows.map(\.id), service.visibleWords.map(\.word))
        XCTAssertFalse(service.hasMoreWords)
    }

    func testLargeStoreStillLoadsOnlyTheFirstPageInitially() async throws {
        let context = try makeModelContext()
        try insertWords(count: 5_000, into: context)

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")

        XCTAssertEqual(service.visibleWords.count, 100)
        XCTAssertEqual(service.visibleRows.count, 100)
        XCTAssertTrue(service.hasMoreWords)
    }

    func testSearchFindsRecordOutsideInitialPage() async throws {
        let context = try makeModelContext()
        try insertWords(count: 100, into: context)
        let needle = WordRecord(word: "needle")
        needle.lookupCount = 0
        context.insert(needle)
        try context.save()

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "needle")

        XCTAssertEqual(service.visibleWords.map(\.word), ["needle"])
    }

    func testLoadMoreSkipsWhileAlreadyLoading() async throws {
        let context = try makeModelContext()
        try insertWords(count: 125, into: context)

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")
        service.isLoadingPage = true

        await service.loadMoreWords()

        XCTAssertEqual(service.visibleWords.count, 100)
        XCTAssertTrue(service.hasMoreWords)
    }

    func testDeleteReloadsRemainingWords() async throws {
        let context = try makeModelContext()
        try insertWords(count: 12, into: context)

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")
        let deletedWord = try XCTUnwrap(service.visibleWords.first)

        await service.deleteWord(deletedWord)

        XCTAssertEqual(service.visibleWords.count, 11)
        XCTAssertFalse(service.visibleWords.contains { $0.word == deletedWord.word })
    }

    func testSortsSameLookupCountByLastLookupDateDescending() async throws {
        let context = try makeModelContext()
        let older = WordRecord(word: "older")
        older.lookupCount = 3
        older.lastLookupDate = Date(timeIntervalSince1970: 100)
        context.insert(older)

        let newer = WordRecord(word: "newer")
        newer.lookupCount = 3
        newer.lastLookupDate = Date(timeIntervalSince1970: 200)
        context.insert(newer)

        try context.save()

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")

        XCTAssertEqual(service.visibleWords.map(\.word), ["newer", "older"])
    }

    func testSortUsesWordAsStableTieBreaker() async throws {
        let context = try makeModelContext()
        let sharedDate = Date(timeIntervalSince1970: 100)

        let zulu = WordRecord(word: "zulu")
        zulu.lookupCount = 3
        zulu.lastLookupDate = sharedDate
        context.insert(zulu)

        let alpha = WordRecord(word: "alpha")
        alpha.lookupCount = 3
        alpha.lastLookupDate = sharedDate
        context.insert(alpha)

        try context.save()

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")

        XCTAssertEqual(service.visibleWords.map(\.word), ["alpha", "zulu"])
    }

    func testExportIncludesAllMatchingRecordsBeyondVisiblePage() async throws {
        let context = try makeModelContext()
        try insertWords(count: 125, into: context)

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")
        let exportRows = await service.exportRows(filter: .all, searchText: "")

        XCTAssertEqual(service.visibleWords.count, 100)
        XCTAssertEqual(exportRows.count, 125)
    }

    func testFiltersReturnExpectedRecords() async throws {
        let context = try makeModelContext()

        let mastered = WordRecord(word: "mastered")
        mastered.isMastered = true
        mastered.nextReviewDate = nil
        context.insert(mastered)

        let pending = WordRecord(word: "pending")
        pending.nextReviewDate = Date(timeIntervalSinceNow: -60)
        context.insert(pending)

        let future = WordRecord(word: "future")
        future.nextReviewDate = Date(timeIntervalSinceNow: 60 * 60 * 24)
        context.insert(future)

        try context.save()

        let service = LearningService(modelContext: context)

        await service.reloadWords(filter: .mastered, searchText: "")
        XCTAssertEqual(service.visibleWords.map(\.word), ["mastered"])

        await service.reloadWords(filter: .pendingReview, searchText: "")
        XCTAssertEqual(service.visibleWords.map(\.word), ["pending"])
    }

    func testRecordLookupStoresSourceLanguage() async throws {
        let context = try makeModelContext()
        let service = LearningService(modelContext: context)

        await service.recordLookup(word: "hello", sourceLanguageIdentifier: "en")
        await service.reloadWords(filter: .all, searchText: "")

        XCTAssertEqual(service.visibleWords.first?.sourceLanguageIdentifier, "en")
    }

    func testLanguageFilterReturnsMatchingRecords() async throws {
        let context = try makeModelContext()
        context.insert(WordRecord(word: "hello", sourceLanguageIdentifier: "en"))
        context.insert(WordRecord(word: "你好", sourceLanguageIdentifier: "zh-Hans"))
        context.insert(WordRecord(word: "legacy"))
        try context.save()

        let service = LearningService(modelContext: context)

        await service.reloadWords(filter: .all, searchText: "", sourceLanguageIdentifier: "zh-Hans")

        XCTAssertEqual(service.visibleWords.map(\.word), ["你好"])
    }

    func testAvailableLanguageIdentifiersExcludeLegacyUnknownRecords() async throws {
        let context = try makeModelContext()
        context.insert(WordRecord(word: "hello", sourceLanguageIdentifier: "en"))
        context.insert(WordRecord(word: "legacy"))
        try context.save()

        let service = LearningService(modelContext: context)
        await service.refreshAvailableLanguageIdentifiers()

        XCTAssertEqual(service.availableLanguageIdentifiers, ["en"])
    }

    func testRecordLookupDoesNotRefreshLanguageSnapshot() async throws {
        let context = try makeModelContext()
        context.insert(WordRecord(word: "hello", sourceLanguageIdentifier: "en"))
        try context.save()
        let service = LearningService(modelContext: context)
        await service.refreshAvailableLanguageIdentifiers()

        await service.recordLookup(word: "bonjour", sourceLanguageIdentifier: "fr")

        XCTAssertEqual(service.availableLanguageIdentifiers, ["en"])
    }

    func testExplicitLanguageRefreshSeesNewLookupLanguage() async throws {
        let context = try makeModelContext()
        let service = LearningService(modelContext: context)

        await service.recordLookup(word: "bonjour", sourceLanguageIdentifier: "fr")
        XCTAssertTrue(service.availableLanguageIdentifiers.isEmpty)

        await service.refreshAvailableLanguageIdentifiers()

        XCTAssertEqual(service.availableLanguageIdentifiers, ["fr"])
    }

    func testRecordLookupAtFiveThousandRecordsUpdatesOnlyTargetWord() async throws {
        let context = try makeModelContext()
        try insertWords(count: 5_000, into: context)
        let untouchedDescriptor = FetchDescriptor<WordRecord>(
            predicate: #Predicate { $0.word == "word-4999" }
        )
        let targetDescriptor = FetchDescriptor<WordRecord>(
            predicate: #Predicate { $0.word == "word-0" }
        )
        let untouched = try XCTUnwrap(context.fetch(untouchedDescriptor).first)
        let target = try XCTUnwrap(context.fetch(targetDescriptor).first)
        let originalCount = untouched.lookupCount
        let targetOriginalCount = target.lookupCount
        let service = LearningService(modelContext: context)

        await service.recordLookup(word: "word-0", sourceLanguageIdentifier: "en")

        XCTAssertEqual(untouched.lookupCount, originalCount)
        XCTAssertEqual(target.lookupCount, targetOriginalCount + 1)
        XCTAssertEqual(target.sourceLanguageIdentifier, "en")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 5_000)
    }

    func testRecordLookupPreservesExistingAndNewWordLanguageSemantics() async throws {
        let context = try makeModelContext()
        context.insert(WordRecord(word: "hello", sourceLanguageIdentifier: "fr"))
        try context.save()
        let service = LearningService(modelContext: context)

        await service.recordLookup(word: "hello", sourceLanguageIdentifier: "en")
        await service.recordLookup(word: "bonjour", sourceLanguageIdentifier: "fr")
        await service.reloadWords(filter: .all, searchText: "")

        let records = Dictionary(uniqueKeysWithValues: service.visibleWords.map { ($0.word, $0) })
        XCTAssertEqual(records["hello"]?.lookupCount, 2)
        XCTAssertEqual(records["hello"]?.sourceLanguageIdentifier, "en")
        XCTAssertEqual(records["bonjour"]?.lookupCount, 1)
        XCTAssertEqual(records["bonjour"]?.sourceLanguageIdentifier, "fr")
    }

    func testIdenticalDefinitionUpdateReportsUnchanged() async throws {
        let context = try makeModelContext()
        context.insert(WordRecord(word: "hello", definitionText: "greeting"))
        try context.save()
        let service = LearningService(modelContext: context)

        let result = await service.updateDefinition(
            word: "hello",
            definitionText: "  greeting  "
        )

        XCTAssertEqual(result, .unchanged)
    }

    func testCorrectedLookupUpdatesLanguageAndDefinitionWithoutAnotherLookup() async throws {
        let context = try makeModelContext()
        let service = LearningService(modelContext: context)
        let original = LearningLookup()
        await service.recordLookup(word: "corner", definitionText: "角落", sourceLanguageIdentifier: "fr", lookup: original)
        let record = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first)
        let lookupDate = record.lastLookupDate
        let reviewDate = record.nextReviewDate

        // Opening a different word in a sentence must not invalidate this card.
        await service.recordLookup(word: "vertices", sourceLanguageIdentifier: "en", lookup: LearningLookup())
        let result = await service.updateDefinition(
            word: " Corner ", definitionText: "角落", lookup: original, correctedSourceLanguageIdentifier: "en"
        )
        XCTAssertEqual(result, .updated)
        XCTAssertEqual(record.sourceLanguageIdentifier, "en")
        let updated = await service.updateDefinition(
            word: "corner", definitionText: "拐角", lookup: original, correctedSourceLanguageIdentifier: "en"
        )
        XCTAssertEqual(updated, .updated)
        XCTAssertEqual(record.definitionText, "拐角")
        XCTAssertEqual(record.lookupCount, 1)
        XCTAssertEqual(record.lastLookupDate, lookupDate)
        XCTAssertEqual(record.nextReviewDate, reviewDate)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 2)
    }

    func testCorrectionIgnoresNewerLookupAndClearedHistory() async throws {
        let context = try makeModelContext()
        let service = LearningService(modelContext: context)
        let first = LearningLookup()
        let latest = LearningLookup()
        await service.recordLookup(word: "pain", sourceLanguageIdentifier: "en", lookup: first)
        await service.recordLookup(word: "pain", definitionText: "面包", sourceLanguageIdentifier: "fr", lookup: latest)

        let stale = await service.updateDefinition(
            word: "pain", definitionText: "疼痛", lookup: first, correctedSourceLanguageIdentifier: "en"
        )
        XCTAssertEqual(stale, .unchanged)
        let record = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first)
        XCTAssertEqual(record.lookupCount, 2)
        XCTAssertEqual(record.sourceLanguageIdentifier, "fr")
        XCTAssertEqual(record.definitionText, "面包")

        _ = await service.clearAllData()
        let deleted = await service.updateDefinition(
            word: "pain", definitionText: "疼痛", lookup: latest, correctedSourceLanguageIdentifier: "en"
        )
        XCTAssertEqual(deleted, .unchanged)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 0)
        await service.updateDefinition(word: "pain", definitionText: "面包")
        let recreated = await service.updateDefinition(
            word: "pain", definitionText: "疼痛", lookup: latest, correctedSourceLanguageIdentifier: "en"
        )
        XCTAssertEqual(recreated, .unchanged)
    }

    func testCorrectionRequiresDefinitionAndEnabledRecording() async throws {
        let context = try makeModelContext()
        var enabled = true
        let service = LearningService(modelContext: context, isRecordingEnabled: { enabled })
        let original = LearningLookup()
        await service.recordLookup(word: "gift", definitionText: "毒药", sourceLanguageIdentifier: "de", lookup: original)

        let empty = await service.updateDefinition(
            word: "gift", definitionText: "  ", lookup: original, correctedSourceLanguageIdentifier: "en"
        )
        XCTAssertEqual(empty, .unchanged)
        enabled = false
        let disabled = await service.updateDefinition(
            word: "gift", definitionText: "礼物", lookup: original, correctedSourceLanguageIdentifier: "en"
        )
        XCTAssertEqual(disabled, .unchanged)
        let record = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first)
        XCTAssertEqual(record.definitionText, "毒药")
        XCTAssertEqual(record.sourceLanguageIdentifier, "de")
    }

    func testDisablingRecordingPreventsNewLookupsAndLateDefinitionUpdates() async throws {
        let context = try makeModelContext()
        var isRecordingEnabled = true
        let service = LearningService(
            modelContext: context,
            isRecordingEnabled: { isRecordingEnabled }
        )

        await service.recordLookup(word: "hello", sourceLanguageIdentifier: "en")

        isRecordingEnabled = false
        await service.recordLookup(word: "hello", sourceLanguageIdentifier: "en")
        await service.recordLookup(word: "bonjour", sourceLanguageIdentifier: "fr")
        let updateResult = await service.updateDefinition(
            word: "hello",
            definitionText: "greeting"
        )

        let records = try context.fetch(FetchDescriptor<WordRecord>())
        XCTAssertEqual(updateResult, .unchanged)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.word, "hello")
        XCTAssertEqual(records.first?.lookupCount, 1)
        XCTAssertNil(records.first?.definitionText)
    }

    func testClearAllDataStillWorksWhenRecordingIsDisabled() async throws {
        let context = try makeModelContext()
        try insertWords(count: 3, into: context)
        let service = LearningService(
            modelContext: context,
            isRecordingEnabled: { false }
        )

        let cleared = await service.clearAllData()

        XCTAssertTrue(cleared)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 0)
        XCTAssertEqual(service.totalWordCount, 0)
        XCTAssertTrue(service.visibleRows.isEmpty)
    }

    func testDefinitionUpdateReportsInsertedUpdatedAndUnchanged() async throws {
        let context = try makeModelContext()
        let service = LearningService(modelContext: context)

        let inserted = await service.updateDefinition(word: "hello", definitionText: "greeting")
        let updated = await service.updateDefinition(word: "hello", definitionText: "salutation")
        let unchanged = await service.updateDefinition(word: "hello", definitionText: nil)

        XCTAssertEqual(inserted, .inserted)
        XCTAssertEqual(updated, .updated)
        XCTAssertEqual(unchanged, .unchanged)
        await service.reloadWords(filter: .all, searchText: "hello")
        XCTAssertEqual(service.visibleWords.first?.definitionText, "salutation")
    }

    func testWordRecordDefinitionMutationReportsNoOp() {
        let record = WordRecord(word: "hello", definitionText: "greeting")

        XCTAssertFalse(record.updateDefinition(nil))
        XCTAssertFalse(record.updateDefinition("  greeting  "))
        XCTAssertTrue(record.updateDefinition("salutation"))
        XCTAssertEqual(record.definitionText, "salutation")
    }

    private func makeModelContext() throws -> ModelContext {
        let schema = Schema([WordRecord.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return ModelContext(container)
    }

    private func insertWords(count: Int, into context: ModelContext) throws {
        for index in 0..<count {
            let record = WordRecord(word: "word-\(index)")
            record.lookupCount = count - index
            context.insert(record)
        }
        try context.save()
    }
}

extension LearningServicePaginationTests {
    func testManualFavoritesAreIndependentOfAutomaticHistoryAndCleanup() async throws {
        let context = try makeModelContext()
        try insertWords(count: 3, into: context)
        let service = LearningService(modelContext: context, isRecordingEnabled: { false })
        let store = service.favorites

        await service.recordLookup(word: "Gift", definitionText: "present", sourceLanguageIdentifier: "en")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 3)
        XCTAssertTrue(store.save(word: "Gift", language: "en", definition: "present"))
        XCTAssertTrue(store.save(word: "Gift", language: "de", definition: "poison"))
        XCTAssertTrue(store.save(word: " gift ", language: "en", definition: "a present"))
        XCTAssertEqual(store.records.count, 2)
        XCTAssertNil(store.records["en:gift"]?.example)
        XCTAssertEqual(store.records["en:gift"]?.definitionText, "a present")
        XCTAssertEqual(store.records["de:gift"]?.definitionText, "poison")

        _ = await service.cleanupOldRecords(maxRecords: 1, cleanupDays: 90)
        let cleared = await service.clearAllData()
        XCTAssertTrue(cleared)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 0)
        XCTAssertEqual(store.records.count, 2)
        XCTAssertTrue(store.remove(key: "de:gift"))
        XCTAssertEqual(Set(store.records.keys), ["en:gift"])
        XCTAssertTrue(store.clear())
        XCTAssertTrue(store.records.isEmpty)
    }

    func testFavoriteStoreReopensSeparatelyAndPreservesOnlyExplicitlySavedExcerpts() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Favorites.store")
        do {
            let store = WordFavoriteStore(inMemory: false, storeURL: url)
            XCTAssertNil(store.errorMessage)
            XCTAssertTrue(store.save(word: "Gift", language: "en", definition: "present"))
            XCTAssertTrue(store.save(word: "Gift", language: "de", definition: "poison", example: "Das Gift."))
            XCTAssertTrue(store.review(key: "de:gift", remembered: true))
        }
        do {
            let store = WordFavoriteStore(inMemory: false, storeURL: url)
            XCTAssertNil(store.errorMessage)
            XCTAssertEqual(store.records.count, 2)
            XCTAssertNil(store.records["en:gift"]?.example)
            let german = try XCTUnwrap(store.records["de:gift"])
            XCTAssertEqual(german.example, "Das Gift.")
            XCTAssertEqual(german.reviewStage, 1)
            XCTAssertGreaterThan(try XCTUnwrap(german.nextReviewDate), Date())
            XCTAssertTrue(store.removeExample(key: german.key))
        }
        let reopened = WordFavoriteStore(inMemory: false, storeURL: url)
        XCTAssertEqual(reopened.records.count, 2)
        XCTAssertNil(reopened.records["de:gift"]?.example)
    }

    func testFavoritesSearchAndExportUseAllMatchingWordsAndRespectExcerptRemoval() throws {
        let service = LearningService(modelContext: try makeModelContext())
        let store = service.favorites
        for index in 0..<105 {
            XCTAssertTrue(store.save(word: "term-\(index)", language: "en", definition: "meaning"))
        }
        XCTAssertTrue(store.save(word: "term-1", language: "de", definition: "Begriff", example: "a, b"))
        let matches = store.matching(searchText: " TERM- ", language: "en")
        let rows = matches.map { LearningExportRow(record: $0) }
        XCTAssertEqual(rows.count, 105)
        XCTAssertFalse(LearningExportService.export(rows: rows, format: .csv).contains("a, b"))
        let german = try XCTUnwrap(store.matching(searchText: "term", language: "de").first)
        let exported = LearningExportService.export(rows: [LearningExportRow(record: german)], format: .ankiTSV)
        XCTAssertTrue(exported.contains("Begriff<br>a, b"))
        XCTAssertTrue(store.removeExample(key: german.key))
        XCTAssertEqual(LearningExportRow(record: german).definitionText, "Begriff")
    }

    func testReviewIsOptInForRepeatedLookupsSkipsDuplicatesAndLimitsToThree() async throws {
        let context = try makeModelContext()
        let service = LearningService(modelContext: context)
        let store = service.favorites
        XCTAssertTrue(store.save(word: "Gift", language: "en", definition: "present"))
        XCTAssertTrue(store.save(word: "Gift", language: "de", definition: "poison"))
        XCTAssertTrue(store.review(key: "de:gift", remembered: true))
        for (index, word) in ["gift", "mastered", "empty", "first", "second", "third", "once"].enumerated() {
            let record = WordRecord(word: word, definitionText: word == "empty" ? nil : word, sourceLanguageIdentifier: "de")
            record.lookupCount = 7 - index
            if word == "mastered" { record.markAsMastered() }
            context.insert(record)
        }
        try context.save()
        XCTAssertEqual(try service.reviewCards(includeRepeated: false).map(\.id), ["en:gift"])
        let cards = try service.reviewCards(includeRepeated: true)
        XCTAssertEqual(cards.map(\.id), ["en:gift", "de:first", "de:second"])
        guard cards.count == 3 else { return }
        let saved = await service.answer(cards[0], remembered: true)
        XCTAssertTrue(saved)
        XCTAssertTrue(try service.reviewCards(includeRepeated: false).isEmpty)
        let missed = await service.answer(cards[1], remembered: false)
        XCTAssertTrue(missed)
        XCTAssertEqual(try service.reviewCards(includeRepeated: true).map(\.id), ["de:second", "de:third"])
    }

    func testFavoriteReviewsFollowIntervalsAndNeverExceedThreeWords() throws {
        let service = LearningService(modelContext: try makeModelContext())
        let store = service.favorites
        for word in ["one", "two", "three", "four"] {
            XCTAssertTrue(store.save(word: word, language: "en", definition: word))
        }
        let cards = try service.reviewCards(includeRepeated: true)
        XCTAssertEqual(cards.count, 3)
        let card = try XCTUnwrap(cards.first)
        let favorite = try XCTUnwrap(store.records[card.id])
        for (index, days) in EbbinghausInterval.stages.enumerated() {
            XCTAssertTrue(store.review(key: card.id, remembered: true))
            XCTAssertEqual(favorite.reviewStage, index + 1)
            let due = try XCTUnwrap(favorite.nextReviewDate)
            let expected = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: days, to: Date()))
            XCTAssertEqual(due.timeIntervalSince(expected), 0, accuracy: 5)
        }
        XCTAssertTrue(store.review(key: card.id, remembered: true))
        XCTAssertNil(favorite.nextReviewDate)
        for other in store.records.values where other.key != card.id {
            XCTAssertTrue(store.review(key: other.key, remembered: true))
        }
        XCTAssertTrue(try service.reviewCards(includeRepeated: false).isEmpty)
    }

    func testQuickReviewFindsEligibleHistoryBeyondFirstPage() throws {
        let context = try makeModelContext()
        let service = LearningService(modelContext: context)
        for index in 0..<100 {
            let record = WordRecord(word: "reviewed-\(index)", definitionText: "reviewed")
            record.lookupCount = 3
            record.advanceReviewStage()
            context.insert(record)
        }
        let repeated = WordRecord(word: "repeated", definitionText: "meaning")
        repeated.lookupCount = 2
        context.insert(repeated)
        try context.save()
        XCTAssertEqual(try service.reviewCards(includeRepeated: true).map(\.word), ["repeated"])
    }

    func testAnsweringStaleCardsDoesNotRestoreDeletedHistoryOrFavorites() async throws {
        let context = try makeModelContext()
        let service = LearningService(modelContext: context)
        XCTAssertTrue(service.favorites.save(word: "saved", language: "en", definition: "meaning"))
        let repeated = WordRecord(word: "repeated", definitionText: "meaning")
        repeated.lookupCount = 2
        context.insert(repeated)
        try context.save()

        let cards = try service.reviewCards(includeRepeated: true)
        XCTAssertEqual(cards.count, 2)
        XCTAssertTrue(service.favorites.clear())
        let cleared = await service.clearAllData()
        XCTAssertTrue(cleared)
        for card in cards {
            let answered = await service.answer(card, remembered: true)
            XCTAssertTrue(answered)
        }
        XCTAssertTrue(service.favorites.records.isEmpty)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 0)
    }
}
