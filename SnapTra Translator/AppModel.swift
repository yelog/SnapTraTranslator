import AppKit
import Combine
import Foundation
import OSLog
import SwiftUI
import SwiftData
import Translation
import UserNotifications

struct OverlayContent: Equatable {
    var word: String
    var phonetic: String?
    var primaryTranslationState: OverlayPrimaryTranslationState
    var usesCompactPrimaryTranslationStyle: Bool
    var dictionarySections: [OverlayDictionarySection]
    var sourceLanguageIdentifier: String?
    var targetLanguageIdentifier: String?
    var readingContext: WordReadingContext?
    // A correction starts a new request but belongs to the original history entry.
    var lookupID: UUID?
    var historyLookup: LearningLookup?

    init(
        word: String,
        phonetic: String?,
        primaryTranslationState: OverlayPrimaryTranslationState,
        usesCompactPrimaryTranslationStyle: Bool,
        dictionarySections: [OverlayDictionarySection] = [],
        sourceLanguageIdentifier: String? = nil,
        targetLanguageIdentifier: String? = nil
    ) {
        self.word = word
        self.phonetic = phonetic
        self.primaryTranslationState = primaryTranslationState
        self.usesCompactPrimaryTranslationStyle = usesCompactPrimaryTranslationStyle
        self.dictionarySections = dictionarySections
        self.sourceLanguageIdentifier = sourceLanguageIdentifier
        self.targetLanguageIdentifier = targetLanguageIdentifier
    }

    nonisolated var translation: String {
        if case .ready(let text, _) = primaryTranslationState {
            return text
        }
        return word
    }

    var readingSnapshot: OverlayContent {
        var snapshot = self
        snapshot.dictionarySections.removeAll { $0.state == .loading }
        if snapshot.primaryTranslationState == .loading { snapshot.primaryTranslationState = .empty }
        return snapshot
    }

    nonisolated var dictionaryEntries: [DictionaryEntry] {
        dictionarySections.compactMap(\.entry)
    }

    nonisolated var visibleDictionarySections: [OverlayDictionarySection] {
        dictionarySections.filter { section in
            guard sourceLanguageIdentifier.map(Self.isChineseLanguageIdentifier) == true,
                  section.sourceType == .system,
                  case .empty = section.state else {
                return true
            }

            return false
        }
    }

    var canViewContext: Bool {
        if hasReadyDictionaryEntries { return true }
        if case .ready(let text, _) = primaryTranslationState, text != word { return true }
        return !hasPendingResults
    }

    var hasPendingResults: Bool {
        primaryTranslationState == .loading || dictionarySections.contains { $0.state == .loading }
    }

    nonisolated var hasReadyDictionaryEntries: Bool {
        !dictionaryEntries.isEmpty
    }

    /// Backward compatibility: returns definitions from first dictionary entry
    nonisolated var definitions: [DictionaryEntry.Definition] {
        dictionaryEntries.first?.definitions ?? []
    }

    /// Backward compatibility: returns source from first dictionary entry
    nonisolated var dictionarySource: DictionaryEntry.Source? {
        dictionaryEntries.first?.source
    }

    nonisolated private static func isChineseLanguageIdentifier(_ identifier: String) -> Bool {
        Locale.Language(identifier: identifier).minimalIdentifier == "zh"
    }
}

enum OverlayPronunciationKind: Equatable {
    case word
    case sentence
}

struct OverlayPronunciationRequest: Equatable {
    let id: UUID
    let kind: OverlayPronunciationKind
    let text: String
    let languageIdentifier: String?
}

nonisolated struct LearningDefinitionCommit: Equatable, Sendable {
    let word: String
    let definitionText: String
}

nonisolated struct OverlayStatePublicationDecision: Equatable, Sendable {
    let shouldUpdateState: Bool
    let shouldEndFirstPresentation: Bool

    static func make(isStateChanged: Bool, wasWindowVisible: Bool) -> Self {
        Self(
            shouldUpdateState: isStateChanged,
            shouldEndFirstPresentation: wasWindowVisible
        )
    }
}

@MainActor
enum LearningLookupPersistenceCoordinator {
    static func run(
        recordLookup: @escaping @MainActor @Sendable () async -> Void,
        awaitResults: @escaping @MainActor () async -> Void,
        isCurrent: @escaping @MainActor () -> Bool,
        makeFinalCommit: @escaping @MainActor () -> LearningDefinitionCommit?,
        updateDefinition: @escaping @MainActor (LearningDefinitionCommit) async -> Void
    ) async {
        let recordTask = Task {
            await recordLookup()
        }

        await awaitResults()

        guard !Task.isCancelled, isCurrent() else { return }

        await recordTask.value

        guard !Task.isCancelled,
              isCurrent(),
              let commit = makeFinalCommit() else {
            return
        }

        await updateDefinition(commit)
    }
}

enum OverlayPrimaryTranslationState: Equatable {
    case loading
    case ready(String, isFallback: Bool)
    case empty
    case failed(String, needsLanguagePack: Bool = false)
}

struct OverlayDictionarySection: Equatable, Identifiable {
    let sourceType: DictionarySource.SourceType
    var state: OverlayDictionarySectionState

    var id: String {
        sourceType.rawValue
    }

    var entry: DictionaryEntry? {
        guard case .ready(let entry) = state else { return nil }
        return entry
    }
}

enum OverlayDictionarySectionState: Equatable {
    case loading
    case ready(DictionaryEntry)
    case empty
    case failed(String)
}

struct ParagraphTranslationLanguageOption: Equatable, Identifiable {
    let identifier: String
    let displayName: String

    var id: String { identifier }
}

enum ParagraphWordOrigin {
    case original
    case translation
}

struct ParagraphOverlayContent: Equatable {
    var originalText: String? {
        didSet {
            if oldValue != originalText {
                ocrStructure = nil
                readingContext = nil
                manualWord = nil
            }
        }
    }
    var ocrStructure: ParagraphTextStructure?
    var translationState: ParagraphOverlayTranslationState
    var showsNativeTranslation: Bool
    var serviceResults: [ServiceTranslationResult]
    var primarySourceType: SentenceTranslationSource.SourceType?
    var languageOptions: [ParagraphTranslationLanguageOption]
    var sourceLanguageIdentifier: String?
    var selectedTargetLanguageIdentifier: String?
    var isRetranslating: Bool
    var isManualInputFallback: Bool
    var isManualTextEntry: Bool
    var pendingImage: PendingImageTranslation?
    // Keep the manual origin even after a sentence has replaced the initial input form.
    var entryReason: ManualEntryReason?
    var manualWord: OverlayContent?
    var contextWord: OverlayContent?
    var readingContext: WordReadingContext?
    var isExpandingContext = false
    var showsOriginalForReview = false

    var isEditingContext: Bool { contextWord != nil && isManualInputFallback }
    var isContextFragment: Bool {
        guard let readingContext else { return false }
        // A list item whose continuation could not be checked is still uncertain.
        return readingContext.isFragment || readingContext.needsExpansion
    }

    var isEditingUntranslatedText: Bool {
        isManualInputFallback && manualWord == nil && sourceLanguageIdentifier == nil && requestedResults.isEmpty
    }

    var hasMultipleTranslationSources: Bool {
        serviceResults.count + (showsNativeTranslation ? 1 : 0) > 1
    }

    func wordLanguagePair(
        for word: String,
        from origin: ParagraphWordOrigin,
        configuredPair: LookupLanguagePair,
        bidirectional: Bool
    ) -> LookupLanguagePair? {
        guard let sourceLanguageIdentifier, let selectedTargetLanguageIdentifier else { return nil }

        if bidirectional {
            let clickedLanguageIdentifier = origin == .translation
                ? selectedTargetLanguageIdentifier
                : sourceLanguageIdentifier
            return LookupLanguagePairResolver.resolve(
                configuredPair: configuredPair,
                observedText: word,
                languageHint: clickedLanguageIdentifier,
                bidirectionalEnabled: true
            )
        }

        let pair = LookupLanguagePair(
            sourceIdentifier: sourceLanguageIdentifier,
            targetIdentifier: selectedTargetLanguageIdentifier
        )
        return origin == .translation ? pair.reversed() : pair
    }

    init(
        originalText: String? = nil,
        ocrStructure: ParagraphTextStructure? = nil,
        translationState: ParagraphOverlayTranslationState,
        showsNativeTranslation: Bool = true,
        serviceResults: [ServiceTranslationResult] = [],
        languageOptions: [ParagraphTranslationLanguageOption] = [],
        sourceLanguageIdentifier: String? = nil,
        selectedTargetLanguageIdentifier: String? = nil,
        isRetranslating: Bool = false,
        isManualInputFallback: Bool = false,
        isManualTextEntry: Bool = false
    ) {
        self.originalText = originalText
        self.ocrStructure = ocrStructure
        self.translationState = translationState
        self.showsNativeTranslation = showsNativeTranslation
        self.serviceResults = serviceResults
        self.languageOptions = languageOptions
        self.sourceLanguageIdentifier = sourceLanguageIdentifier
        self.selectedTargetLanguageIdentifier = selectedTargetLanguageIdentifier
        self.isRetranslating = isRetranslating
        self.isManualInputFallback = isManualInputFallback
        self.isManualTextEntry = isManualTextEntry
        self.entryReason = isManualTextEntry ? .noText : nil
    }
}

typealias ParagraphOverlayTranslationState = TranslationResultState

struct ServiceTranslationResult: Equatable, Identifiable {
    let sourceType: SentenceTranslationSource.SourceType
    let modelName: String?
    var state: TranslationResultState
    var duration: TimeInterval?
    var isComplete: Bool

    init(
        sourceType: SentenceTranslationSource.SourceType,
        modelName: String?,
        state: TranslationResultState,
        duration: TimeInterval? = nil,
        isComplete: Bool = false
    ) {
        self.sourceType = sourceType
        self.modelName = modelName
        self.state = state
        self.duration = duration
        self.isComplete = isComplete
    }

    var id: String { sourceType.rawValue }

    static func == (lhs: ServiceTranslationResult, rhs: ServiceTranslationResult) -> Bool {
        lhs.sourceType == rhs.sourceType
            && lhs.modelName == rhs.modelName
            && lhs.state == rhs.state
            && lhs.duration == rhs.duration
            && lhs.isComplete == rhs.isComplete
    }
}

enum TranslationResultState: Equatable {
    case loading
    case ready(String)
    case failed(String)

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

enum OverlayState: Equatable {
    case idle
    case loading(String?)
    case result(OverlayContent)
    case paragraphLoading
    case paragraphResult(ParagraphOverlayContent)
    case error(String)
    case noWord

    var wordResult: OverlayContent? {
        switch self {
        case .result(let word): return word
        case .paragraphResult(let paragraph): return paragraph.manualWord
        default: return nil
        }
    }

    var wordForRegionReselection: OverlayContent? {
        switch self {
        case .result(let word): return word.readingSnapshot
        case .paragraphResult(let paragraph): return paragraph.contextWord
        default: return nil
        }
    }

    func waitsForFirstParagraphOutput(hidesOriginalText: Bool) -> Bool {
        switch self {
        case .paragraphLoading:
            return true
        case .paragraphResult(let content):
            return hidesOriginalText && !content.showsOriginalForReview && !content.isManualInputFallback
                && (content.showsNativeTranslation || !content.serviceResults.isEmpty)
                && (!content.showsNativeTranslation || content.translationState == .loading)
                && content.serviceResults.allSatisfy { $0.state.isLoading }
        default:
            return false
        }
    }
}

private enum CachedLanguageAvailabilityStatus: String {
    case installed
    case supported
    case unsupported

    @available(macOS 15.0, *)
    init(_ status: LanguageAvailability.Status) {
        switch status {
        case .installed:
            self = .installed
        case .supported:
            self = .supported
        case .unsupported:
            self = .unsupported
        @unknown default:
            self = .unsupported
        }
    }

    @available(macOS 15.0, *)
    var translationStatus: LanguageAvailability.Status {
        switch self {
        case .installed:
            return .installed
        case .supported:
            return .supported
        case .unsupported:
            return .unsupported
        }
    }
}

private struct DictionarySectionResult {
    let sourceType: DictionarySource.SourceType
    let state: OverlayDictionarySectionState
    let phonetic: String?
    let fallbackTranslation: String?
}

private enum ActiveLookupMode {
    case word
    case ocrSentence
    case selectedTextSentence
}

enum TapKeptOverlayLookupKind {
    case word
    case selectedTextSentence
    case ocrSentence
}

private extension ActiveLookupMode {
    var tapKeptOverlayLookupKind: TapKeptOverlayLookupKind {
        switch self {
        case .word:
            return .word
        case .selectedTextSentence:
            return .selectedTextSentence
        case .ocrSentence:
            return .ocrSentence
        }
    }
}

enum ParagraphOutsideClickDismissalPolicy {
    private static let protectedInset: CGFloat = 8

    static func shouldDismiss(
        mouseLocation: CGPoint,
        isSentenceTranslationPresented: Bool,
        isParagraphOverlayPinned: Bool,
        isRegionInteractionActive: Bool,
        protectedFrames: [CGRect?]
    ) -> Bool {
        guard isSentenceTranslationPresented,
              isParagraphOverlayPinned,
              !isRegionInteractionActive else {
            return false
        }

        return !protectedFrames.contains { frame in
            guard let frame, !frame.isNull, !frame.isEmpty else { return false }
            return frame.insetBy(dx: -protectedInset, dy: -protectedInset).contains(mouseLocation)
        }
    }
}

enum ContinuousLookupPolicy {
    static func shouldLeaveSelection(
        sourceWindowNumber: Int?,
        currentWindowNumber: @autoclosure () -> Int?,
        isPinned: Bool,
        isTrackingMenu: Bool,
        isReplacing: Bool
    ) -> Bool {
        guard !isPinned, !isTrackingMenu, !isReplacing,
              let sourceWindowNumber, let currentWindowNumber = currentWindowNumber() else {
            return false
        }
        return currentWindowNumber != sourceWindowNumber
    }
}

enum TapKeptOverlayPersistencePolicy {
    private static let protectedInset: CGFloat = 16

    static func shouldKeepAfterTap(
        isEnabled: Bool,
        lookupKind: TapKeptOverlayLookupKind
    ) -> Bool {
        guard isEnabled else { return false }
        switch lookupKind {
        case .word, .selectedTextSentence:
            return true
        case .ocrSentence:
            return false
        }
    }

    static func shouldDismissOnMouseMove(
        startLocation: CGPoint?,
        currentLocation: CGPoint,
        overlayFrame: CGRect?,
        wordPanelFrame: CGRect? = nil,
        movementThreshold: CGFloat
    ) -> Bool {
        if [overlayFrame, wordPanelFrame].contains(where: { frame in
            guard let frame, !frame.isNull, !frame.isEmpty else { return false }
            return frame.insetBy(dx: -protectedInset, dy: -protectedInset).contains(currentLocation)
        }) {
            return false
        }

        guard let startLocation else {
            return false
        }

        let dx = currentLocation.x - startLocation.x
        let dy = currentLocation.y - startLocation.y
        return hypot(dx, dy) >= movementThreshold
    }
}

enum OverlayEscapeDismissalPolicy {
    private static let escapeKeyCode: UInt16 = 53

    static func isEscapeKey(_ keyCode: UInt16) -> Bool {
        keyCode == escapeKeyCode
    }

    static func shouldMonitor(
        isParagraphOverlayPresented: Bool,
        isTapKeptOverlayPresented: Bool
    ) -> Bool {
        isParagraphOverlayPresented || isTapKeptOverlayPresented
    }

    static func shouldDismiss(
        keyCode: UInt16,
        isParagraphOverlayPresented: Bool,
        isTapKeptOverlayPresented: Bool
    ) -> Bool {
        isEscapeKey(keyCode)
            && shouldMonitor(
                isParagraphOverlayPresented: isParagraphOverlayPresented,
                isTapKeptOverlayPresented: isTapKeptOverlayPresented
            )
    }
}

enum ParagraphOverlayControlPolicy {
    static func showsPinButton(
        isParagraphOverlayMode: Bool,
        isParagraphOverlayPinned: Bool,
        isTapKeptOverlay: Bool
    ) -> Bool {
        isParagraphOverlayMode && !isParagraphOverlayPinned && !isTapKeptOverlay
    }
}

enum PersistentSentencePresentationAction: Equatable {
    case presentNow
    case deferUntilRegionCompletes
    case discard
}

enum PersistentSentencePresentationPolicy {
    static func resolve(
        isSentenceTranslationPresented: Bool,
        isRegionInteractionActive: Bool
    ) -> PersistentSentencePresentationAction {
        if isSentenceTranslationPresented {
            return .presentNow
        }
        if isRegionInteractionActive {
            return .deferUntilRegionCompletes
        }
        return .discard
    }
}

enum PersistentOverlayApplicationActivationPolicy {
    static func shouldDismiss(
        isPersistentOverlayPresented: Bool,
        sourceApplicationProcessIdentifier: pid_t?,
        activatedApplicationProcessIdentifier: pid_t,
        ownApplicationProcessIdentifier: pid_t
    ) -> Bool {
        guard isPersistentOverlayPresented else { return false }
        guard activatedApplicationProcessIdentifier != ownApplicationProcessIdentifier else { return false }
        guard activatedApplicationProcessIdentifier != sourceApplicationProcessIdentifier else { return false }
        return true
    }
}

private struct OcrWordCandidate: Sendable {
    let text: String
    let contextText: String?
    let readingContext: WordReadingContext?
    let captureRect: CGRect
    let wordBoxes: [CGRect]
}

private enum OcrWordCandidateLoadResult: Sendable {
    case missingScreenRecordingPermission
    case captureFailed
    case noWord(captureRect: CGRect, wordBoxes: [CGRect])
    case word(OcrWordCandidate)
    case failed(reason: ManualEntryReason, captureRect: CGRect)
    case cancelled
}

@MainActor
final class AppModel: ObservableObject {
    @Published var overlayState: OverlayState = .idle
    @Published private(set) var paragraphWordContent: OverlayContent?
    var overlayAnchor: CGPoint = .zero
    @Published private var paragraphSourceRegion: (rect: CGRect, selectionMode: DoubleTapSentenceTranslationMode)?
    var activeParagraphRect: CGRect? { paragraphSourceRegion?.rect }
    var overlayPreferredWidth: CGFloat? { activeParagraphRect.map { max(320, $0.width) } }
    @Published var isParagraphOverlayPinned: Bool = false
    @Published var isTapKeptOverlayPresented: Bool = false
    @Published private(set) var speechPlaybackState: SpeechPlaybackState = .idle
    @Published private(set) var activePronunciationRequest: OverlayPronunciationRequest?

    @Published var settings: SettingsStore
    let permissions: PermissionManager
    let translationBridge: TranslationBridge
    var modelContext: ModelContext
    private let favoritesInMemory: Bool
    lazy var learningService = LearningService(
        modelContext: modelContext,
        favoritesInMemory: favoritesInMemory,
        isRecordingEnabled: { [weak self] in self?.settings.learningEnabled ?? false }
    )
    private var _languagePackManager: Any?

    @available(macOS 15.0, *)
    var languagePackManager: LanguagePackManager? {
        get { _languagePackManager as? LanguagePackManager }
        set { _languagePackManager = newValue }
    }

    private let hotkeyManager = HotkeyManager()
    private let captureService = ScreenCaptureService()
    private let ocrService = OCRService()
    private let selectedTextService: SelectedTextService
    private let selectedTextReplacementService: SelectedTextReplacementService
    private let dictionaryService = DictionaryService()
    private let speechService = SpeechService()
    private let sentenceTranslationService: SentenceTranslationService
    private let imageTranslationService = ImageTranslationService()
    private let lookupPerformanceReporter: any LookupPerformanceReporting = LookupPerformanceReporter()
    let dictionaryDownload: DictionaryDownloadManager
    private var cancellables = Set<AnyCancellable>()
    private var lookupTask: Task<Void, Never>?
    private(set) var activeLookupID: UUID?
    private var paragraphWordLookupTask: Task<Void, Never>?
    private var paragraphWordLookupID: UUID?
    private var activeSelectedTextProbeRequest: SelectedTextProbeRequest?
    private var activeLookupTrace: LookupPerformanceTrace?
    private var pendingWordFailure: (id: UUID, anchor: CGPoint, reason: ManualEntryReason)?
    private var isHotkeyActive = false
    private var activeLookupMode: ActiveLookupMode = .word
    private var lastAvailabilityKey: String?
    private var paragraphTranslationTask: Task<Void, Never>?
    private var comparisonTasks: [SentenceTranslationSource.SourceType: Task<Void, Never>] = [:]
    private var paragraphPresentationTask: Task<Void, Never>?
    @Published private(set) var selectedTextReplacementSession: SelectedTextReplacementSession?
    @Published private(set) var selectedTextReplacementFeedback: String?
    private lazy var selectedTextReplacementCoordinator = SelectedTextReplacementCoordinator(
        currentModifiers: {
            NSEvent.modifierFlags
        },
        consumeCurrentGesture: { [weak self] in
            self?.hotkeyManager.consumeCurrentGesture()
        },
        consumeCurrentRelease: { [weak self] in
            self?.hotkeyManager.consumeCurrentRelease()
        },
        isRequestCurrent: { [weak self] request in
            self?.isReplacementRequestCurrent(request) == true
        },
        performReplacement: { [weak self] request, didDispatch in
            guard let self else { throw CancellationError() }
            return try await selectedTextReplacementService.replace(
                session: request.session,
                translatedText: request.translatedText,
                allowsHeldModifiers: true,
                hideOverlay: { [weak self] in
                    self?.overlayWindowController.hideWindowOnly()
                },
                onPasteDispatched: didDispatch
            )
        },
        onPasteDispatched: { [weak self] request in
            self?.consumedReplacementSessionIDs.insert(request.session.id)
        },
        onCompletion: { [weak self] request, result in
            self?.finishSelectedTextReplacement(request, result: result)
        },
        onDiscardedCompletion: { [weak self] request in
            guard let self,
                  self.selectedTextReplacementSession?.contextID != request.session.contextID else { return }
            Task {
                await self.selectedTextService.releaseReplacementContext(request.session.contextID)
            }
        }
    )
    private var selectedTextReplacementOperationCancellable: AnyCancellable?
    private var consumedReplacementSessionIDs = Set<UUID>()
    private(set) var activeInPlaceImageTranslationContent: InPlaceImageTranslationContent?

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalOverlayKeyMonitor: Any?
    private var localOverlayKeyMonitor: Any?
    private var globalParagraphMouseMonitor: Any?
    private var localParagraphMouseMonitor: Any?
    private var debounceWorkItem: DispatchWorkItem?
    private var overlayLayoutRefreshWorkItem: DispatchWorkItem?
    private var systemWakeRecoveryTask: Task<Void, Never>?
    private var lastOcrPosition: CGPoint?
    private var tapKeptOverlayMovementOrigin: CGPoint?
    private var translationServiceInitialized = false
    private var isParagraphRegionInteractionActive = false
    private var shouldRestoreParagraphOverlayAfterManualRegionCancel = true
    private var isPersistentSentencePresentationPending = false
    private var persistentOverlaySourceApplicationProcessIdentifier: pid_t?
    private let debounceInterval: TimeInterval = 0.1
    private let overlayLayoutRefreshInterval: TimeInterval = 0.04
    private let positionThreshold: CGFloat = 10.0
    private let tapKeptOverlayMovementThreshold: CGFloat = 16.0
    private nonisolated static let ocrLogger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "SnapTraTranslator",
        category: "OCR"
    )

    private let debugOverlayWindowController = DebugOverlayWindowController()
    private let paragraphHighlightWindowController = ParagraphHighlightWindowController()
    var visibleSourceHighlightFrame: CGRect? { paragraphHighlightWindowController.visibleFrame }
    private let manualRegionSelectionWindowController = ManualRegionSelectionWindowController()
    let inPlaceImageTranslationWindowController = InPlaceImageTranslationWindowController()
    lazy var overlayWindowController = OverlayWindowController(model: self)
    lazy var paragraphWordWindowController = OverlayWindowController(model: self, isParagraphWordPanel: true)
    private let startupLanguageAvailabilityRetryDelays: [UInt64] = [
        1_000_000_000,
        2_000_000_000,
        3_000_000_000,
    ]

    private var supportsSelectedTextTranslation: Bool {
        DistributionChannel.supportsSelectedTextTranslation
    }

    var selectedTextReplacementOperationID: UUID? {
        selectedTextReplacementCoordinator.activeOperationID
    }

    var isWaitingForSelectedTextReplacementModifiers: Bool {
        selectedTextReplacementCoordinator.operation?.phase == .waitingForModifiers
    }

    @MainActor
    init(
        settings: SettingsStore,
        permissions: PermissionManager? = nil,
        modelContext: ModelContext,
        favoritesInMemory: Bool = true,
        sentenceTranslationService: SentenceTranslationService? = nil
    ) {
        self.favoritesInMemory = favoritesInMemory
        self.sentenceTranslationService = sentenceTranslationService ?? SentenceTranslationService()
        let resolvedPermissions = permissions ?? PermissionManager()
        self.settings = settings
        self.permissions = resolvedPermissions
        self.translationBridge = TranslationBridge()
        self.modelContext = modelContext
        self.dictionaryDownload = DictionaryDownloadManager(offlineService: dictionaryService.offlineService)
        let selectedTextService = SelectedTextService(
            replacementEnabled: DistributionChannel.supportsSelectedTextTranslation
        )
        self.selectedTextService = selectedTextService
        self.selectedTextReplacementService = SelectedTextReplacementService(
            selectedTextService: selectedTextService,
            pasteboardCoordinator: .shared
        )

        // Forward SettingsStore changes to AppModel so SwiftUI redraws
        settings.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        speechService.$playbackState
            .sink { [weak self] state in
                self?.speechPlaybackState = state
                if case .idle = state {
                    self?.activePronunciationRequest = nil
                }
            }
            .store(in: &cancellables)

        // Forward DictionaryDownloadManager changes to AppModel so SwiftUI redraws
        self.dictionaryDownload.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        if #available(macOS 15.0, *) {
            let manager = LanguagePackManager()
            self.languagePackManager = manager
            // Forward LanguagePackManager changes to AppModel so SwiftUI redraws
            manager.objectWillChange
                .sink { [weak self] _ in
                    self?.objectWillChange.send()
                }
                .store(in: &cancellables)
        }
        bindSettings()
        resolvedPermissions.$status
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
        hotkeyManager.onTrigger = { [weak self] in
            self?.handleHotkeyTrigger()
        }
        hotkeyManager.onRelease = { [weak self] in
            self?.handleHotkeyRelease()
        }
        hotkeyManager.onTapRelease = { [weak self] in
            self?.handleHotkeyTapRelease()
        }
        hotkeyManager.onDoubleTap = { [weak self] in
            self?.handleHotkeyDoubleTap()
        }
        hotkeyManager.onPersistentRelease = { [weak self] in
            self?.handlePersistentSentenceOverlayRelease()
        }
        bindHotkeyModifierObservation()
        selectedTextReplacementOperationCancellable = selectedTextReplacementCoordinator.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
        hotkeyManager.start(singleKey: settings.singleKey)
        paragraphHighlightWindowController.onResizeBegan = { [weak self] in
            Task { @MainActor in
                self?.handleParagraphRegionResizeBegan()
            }
        }
        paragraphHighlightWindowController.onResizeCompleted = { [weak self] rect in
            Task { @MainActor in
                guard let self, self.paragraphSourceRegion?.selectionMode == .cursorParagraph else { return }
                self.startParagraphRegionLookup(rect, selectionMode: .cursorParagraph)
            }
        }
        inPlaceImageTranslationWindowController.onRegionInteractionBegan = { [weak self] in
            self?.handleInPlaceImageRegionInteractionBegan()
        }
        inPlaceImageTranslationWindowController.onRegionInteractionEnded = { [weak self] rect in
            self?.handleInPlaceImageRegionInteractionEnded(rect)
        }
        resolvedPermissions.refreshStatus()
        Task {
            await checkLanguageAvailability(notifyUser: false)
        }
    }

    private func bindHotkeyModifierObservation() {
        hotkeyManager.onModifierFlagsChanged = { [weak self] _ in
            guard let self else { return }
            if self.isWaitingForSelectedTextReplacementModifiers,
               self.activeLookupMode == .selectedTextSentence {
                self.isHotkeyActive = false
                self.stopMouseTracking()
            }
            self.selectedTextReplacementCoordinator.modifiersDidChange()
            if self.selectedTextReplacementCoordinator.isBusy {
                self.syncOverlayDismissalMonitoring()
            }
        }
    }

    func handleHotkeyTrigger() {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        if SingleKeyMapping.modifierFlag(for: settings.singleKey) == .command,
           inPlaceImageTranslationWindowController.hasFocusedSelection {
            hotkeyManager.consumeCurrentGesture()
            return
        }
        if #available(macOS 15.0, *) {
            ensureTranslationService()
        }
        isHotkeyActive = true
        activeLookupMode = .word
        isParagraphOverlayPinned = false
        isPersistentSentencePresentationPending = false
        persistentOverlaySourceApplicationProcessIdentifier = nil
        isTapKeptOverlayPresented = false
        hideInPlaceImageTranslation()
        tapKeptOverlayMovementOrigin = nil
        stopOverlayEscapeMonitoring()
        let mouseLocation = NSEvent.mouseLocation
        lastOcrPosition = mouseLocation
        setOverlayAnchor(mouseLocation)
        overlayWindowController.setInteractive(false)
        startMouseTracking()
        startLookup(at: mouseLocation)
    }

    func handleHotkeyRelease() {
        finishHotkeyRelease(allowWordOverlayPersistence: false)
    }

    func handleHotkeyTapRelease() {
        finishHotkeyRelease(allowWordOverlayPersistence: true)
    }

    private func finishHotkeyRelease(allowWordOverlayPersistence: Bool) {
        if selectedTextReplacementCoordinator.isBusy {
            debugOverlayWindowController.hide()
            paragraphHighlightWindowController.hide()
            return
        }

        let shouldKeepSentenceOverlayVisible = isParagraphOverlayPinned && isSentenceTranslationPresented
        let shouldKeepTapOverlayVisible = allowWordOverlayPersistence
            && TapKeptOverlayPersistencePolicy.shouldKeepAfterTap(
                isEnabled: settings.keepWordOverlayAfterTap,
                lookupKind: activeLookupMode.tapKeptOverlayLookupKind
            )

        isHotkeyActive = false
        if !settings.debugShowOcrRegion {
            debugOverlayWindowController.hide()
        }
        paragraphHighlightWindowController.finishGesture(keepingOverlay: shouldKeepSentenceOverlayVisible)

        if shouldKeepSentenceOverlayVisible {
            stopMouseTracking()
            overlayWindowController.setInteractive(
                true,
                requestsKeyboardFocus: activeLookupMode != .selectedTextSentence
            )
            syncOverlayDismissalMonitoring()
            return
        }

        if shouldKeepTapOverlayVisible {
            if let failure = pendingWordFailure, failure.id == activeLookupID {
                openTextEntry(at: failure.anchor, reason: failure.reason)
                return
            }
            keepOverlayAfterTap()
            return
        }

        if let failure = pendingWordFailure, failure.id == activeLookupID,
           failure.reason != .noWord, let message = failure.reason.message {
            sendNotification(title: "SnapTra Translator", body: message)
        }
        stopMouseTracking()
        activeLookupMode = .word
        cancelActiveLookupWork()
        hideOverlay()
    }

    func handlePersistentSentenceOverlayRelease() {
        if selectedTextReplacementCoordinator.isBusy {
            return
        }

        isHotkeyActive = false
        isTapKeptOverlayPresented = false
        tapKeptOverlayMovementOrigin = nil
        stopMouseTracking()
        debugOverlayWindowController.hide()
        paragraphHighlightWindowController.finishGesture(keepingOverlay: isSentenceTranslationPresented)

        switch PersistentSentencePresentationPolicy.resolve(
            isSentenceTranslationPresented: isSentenceTranslationPresented,
            isRegionInteractionActive: isParagraphRegionInteractionActive
        ) {
        case .presentNow:
            presentPersistentSentenceTranslation()
        case .deferUntilRegionCompletes:
            isPersistentSentencePresentationPending = true
        case .discard:
            activeLookupMode = .word
            stopOverlayEscapeMonitoring()
        }
    }

    private func presentPersistentSentenceTranslation() {
        isPersistentSentencePresentationPending = false
        isHotkeyActive = false
        isParagraphOverlayPinned = true
        armPersistentOverlayApplicationMonitoring()
        overlayWindowController.setInteractive(true)
        syncOverlayDismissalMonitoring()
    }

    func handleHotkeyDoubleTap() {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        guard isHotkeyActive else { return }
        pendingWordFailure = nil

        let action = DoubleTapSentenceTranslationPolicy.resolve(
            isEnabled: settings.ocrSentenceTranslationEnabled,
            mode: settings.doubleTapSentenceTranslationMode
        )

        if action != .disabled, usesImageSentenceTranslation, !permissions.status.screenRecording {
            activeLookupMode = .ocrSentence
            stopMouseTracking()
            cancelActiveLookupWork()
            setOverlayAnchor(NSEvent.mouseLocation)
            showImageTranslationError(L("Enable Screen Recording"))
            return
        }

        switch action {
        case .disabled:
            isHotkeyActive = false
            stopMouseTracking()
            cancelActiveLookupWork()
            hideOverlay()
            return
        case .automaticOCR:
            beginDoubleTapAutomaticParagraphLookup()
        case .manualRegionSelection:
            beginDoubleTapManualParagraphRegionSelection()
        }
    }

    func playOverlayPronunciation(kind: OverlayPronunciationKind) {
        switch kind {
        case .word:
            guard let content = overlayState.wordResult ?? paragraphWordContent else { return }
            speakOverlayText(content.word, kind: kind, languageIdentifier: content.sourceLanguageIdentifier)
        case .sentence:
            guard case .paragraphResult(let content) = overlayState, !content.isExpandingContext, !content.isEditingContext,
                  let originalText = content.originalText else { return }
            speakOverlayText(
                originalText, kind: kind, languageIdentifier: content.sourceLanguageIdentifier,
                useSystemVoice: content.contextWord != nil
            )
        }
    }

    private func speakOverlayText(
        _ text: String,
        kind: OverlayPronunciationKind,
        languageIdentifier: String?,
        useSystemVoice: Bool = false,
        performance: LookupPerformanceContext? = nil
    ) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let request = OverlayPronunciationRequest(
            id: UUID(),
            kind: kind,
            text: text,
            languageIdentifier: languageIdentifier
        )
        speechService.speak(
            request.text,
            language: languageIdentifier.flatMap { Locale.Language(identifier: $0).languageCode?.identifier },
            provider: useSystemVoice ? .apple : settings.speechProvider(for: kind),
            useAmericanAccent: settings.englishAccent.isAmerican,
            performance: performance,
            requestID: request.id
        )
        // Starting Apple speech publishes an interim idle state synchronously.
        activePronunciationRequest = request
    }

    func isPronunciationPlaying(kind: OverlayPronunciationKind) -> Bool {
        guard let request = activePronunciationRequest,
              request.kind == kind, request.id == speechPlaybackState.requestID else { return false }
        switch speechPlaybackState {
        case .loading, .playing:
            return true
        case .idle, .failed:
            return false
        }
    }

    /// 手动关闭气泡（用于非持续翻译模式）
    func dismissOverlay() {
        activeLookupMode = .word
        isHotkeyActive = false
        isTapKeptOverlayPresented = false
        tapKeptOverlayMovementOrigin = nil
        stopMouseTracking()
        stopOverlayEscapeMonitoring()
        cancelActiveLookupWork()
        clearSelectedTextReplacementSession()
        hideOverlay()
    }

    private func keepOverlayAfterTap() {
        isTapKeptOverlayPresented = true
        armPersistentOverlayApplicationMonitoring()
        tapKeptOverlayMovementOrigin = NSEvent.mouseLocation
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        lastOcrPosition = nil
        overlayWindowController.setInteractive(true)
        syncOverlayDismissalMonitoring()
    }

    func toggleParagraphOverlayPin() {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        isParagraphOverlayPinned.toggle()
        if isParagraphOverlayPinned {
            armPersistentOverlayApplicationMonitoring()
            overlayWindowController.setInteractive(true)
        } else {
            persistentOverlaySourceApplicationProcessIdentifier = nil
        }
        syncOverlayDismissalMonitoring()
    }

    func beginParagraphOverlayDrag() {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        guard isParagraphOverlayPresented, isParagraphOverlayPinned else { return }
        overlayWindowController.beginManualPositioning()
    }

    func updateParagraphOverlayDrag(translation: CGSize) {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        guard isParagraphOverlayPresented, isParagraphOverlayPinned else { return }
        overlayWindowController.moveBy(translation: translation)
    }

    func endParagraphOverlayDrag() {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        guard isParagraphOverlayPresented, isParagraphOverlayPinned else { return }
        overlayWindowController.endManualPositioning()
        refreshParagraphOverlayLayoutImmediately()
    }

    func beginManualParagraphRegionSelection() {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        guard isParagraphOverlayPresented else { return }
        if case .paragraphResult(let content) = overlayState, content.isExpandingContext { return }
        beginManualParagraphRegionSelection(restoresOverlayOnCancel: true)
    }

    private func beginDoubleTapAutomaticParagraphLookup() {
        guard permissions.status.screenRecording else {
            openTextEntry(at: overlayAnchor, reason: .permission)
            return
        }
        activeLookupMode = .ocrSentence
        stopMouseTracking()
        startParagraphLookup(at: NSEvent.mouseLocation)
    }

    private func beginDoubleTapManualParagraphRegionSelection() {
        isPersistentSentencePresentationPending = false
        activeLookupMode = .ocrSentence
        stopMouseTracking()
        cancelActiveLookupWork()
        setOverlayAnchor(NSEvent.mouseLocation)
        beginManualParagraphRegionSelection(restoresOverlayOnCancel: false)
    }

    private func beginManualParagraphRegionSelection(restoresOverlayOnCancel: Bool) {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        guard permissions.status.screenRecording else {
            if restoresOverlayOnCancel {
                permissions.requestAndOpenScreenRecording()
            } else {
                openTextEntry(at: overlayAnchor, reason: .permission)
            }
            return
        }

        isParagraphRegionInteractionActive = true
        if isTapKeptOverlayPresented { stopMouseTracking() }
        shouldRestoreParagraphOverlayAfterManualRegionCancel = restoresOverlayOnCancel
        overlayWindowController.hideWindowOnly()
        hideInPlaceImageTranslation()
        paragraphHighlightWindowController.hide()
        debugOverlayWindowController.hide()

        manualRegionSelectionWindowController.begin(
            onComplete: { [weak self] rect in
                Task { @MainActor in
                    self?.handleManualParagraphRegionSelectionCompleted(rect)
                }
            },
            onCancel: { [weak self] in
                Task { @MainActor in
                    self?.handleManualParagraphRegionSelectionCancelled()
                }
            }
        )
    }

    private func handleManualParagraphRegionSelectionCompleted(_ rect: CGRect) {
        isParagraphRegionInteractionActive = false
        let word = shouldRestoreParagraphOverlayAfterManualRegionCancel ? overlayState.wordForRegionReselection : nil
        shouldRestoreParagraphOverlayAfterManualRegionCancel = true
        if isTapKeptOverlayPresented {
            isTapKeptOverlayPresented = false
            isPersistentSentencePresentationPending = true
        }
        clearSelectedTextReplacementSession()
        let didStartLookup = startParagraphRegionLookup(rect, selectionMode: .manualRegion, contextWord: word)

        guard isPersistentSentencePresentationPending else { return }
        if didStartLookup {
            presentPersistentSentenceTranslation()
        } else {
            isPersistentSentencePresentationPending = false
        }
    }

    private func handleManualParagraphRegionSelectionCancelled() {
        isParagraphRegionInteractionActive = false
        isPersistentSentencePresentationPending = false
        if shouldRestoreParagraphOverlayAfterManualRegionCancel, isParagraphOverlayPresented || isTapKeptOverlayPresented {
            if isTapKeptOverlayPresented {
                startMouseTracking()
                tapKeptOverlayMovementOrigin = NSEvent.mouseLocation
            }
            if case .paragraphResult(let content) = overlayState, let pending = content.pendingImage {
                showInPlaceImageTranslation(state: .awaitingConfirmation, rect: pending.rect)
            }
            refreshParagraphSourceHighlight()
            overlayWindowController.show(at: overlayAnchor, makeKey: true)
            overlayWindowController.setInteractive(true)
        } else {
            activeLookupMode = .word
            isHotkeyActive = false
            cancelActiveLookupWork()
            hideOverlay()
        }
        shouldRestoreParagraphOverlayAfterManualRegionCancel = true
        syncOverlayDismissalMonitoring()
    }
    
    private func startMouseTracking() {
        guard !ProcessInfo.isRunningTests, globalMouseMonitor == nil else { return }

        // AppKit delivers monitor callbacks on the main thread. Handle the
        // event before the menu's tracking loop can end and restore dismissal.
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleMouseMoved()
            }
        }
        
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleMouseMoved()
            }
            return event
        }
    }
    
    private func stopMouseTracking() {
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMonitor = nil
        }
        if let monitor = localMouseMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseMonitor = nil
        }
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        lastOcrPosition = nil
    }
    
    private var isTrackingOverlayMenu: Bool {
        overlayWindowController.isTrackingMenu
            || inPlaceImageTranslationWindowController.isTrackingMenu
            || (paragraphWordContent != nil && paragraphWordWindowController.isTrackingMenu)
    }

    private func handleMouseMoved() {
        if isTapKeptOverlayPresented {
            handleTapKeptOverlayMouseMoved(to: NSEvent.mouseLocation)
            return
        }

        debounceWorkItem?.cancel()
        guard canFollowMouse, !isTrackingOverlayMenu else { return }

        let lookupID = activeLookupID
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.activeLookupID == lookupID, self.canFollowMouse, !self.isTrackingOverlayMenu else { return }
                self.continueLookup(at: NSEvent.mouseLocation)
            }
        }
        debounceWorkItem = workItem

        DispatchQueue.main.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }

    private var canFollowMouse: Bool {
        isHotkeyActive && hotkeyManager.isHotkeyHeld && settings.continuousTranslation
            && activeLookupMode != .ocrSentence
    }

    private func continueLookup(at location: CGPoint) {
        if activeLookupMode == .selectedTextSentence {
            guard ContinuousLookupPolicy.shouldLeaveSelection(
                sourceWindowNumber: activeSelectedTextProbeRequest?.windowNumber,
                currentWindowNumber: SelectedTextProbeRequest.externalWindowNumber(at: location),
                isPinned: isParagraphOverlayPinned,
                isTrackingMenu: isTrackingOverlayMenu,
                isReplacing: selectedTextReplacementCoordinator.isBusy
            ) else { return }
            // Never move the old interactive sentence panel over the new word.
            hideOverlay()
        } else if let lastOcrPosition,
                  abs(location.x - lastOcrPosition.x) < positionThreshold,
                  abs(location.y - lastOcrPosition.y) < positionThreshold {
            return
        }

        lastOcrPosition = location
        setOverlayAnchor(location)
        if overlayState != .idle {
            overlayWindowController.move(to: location)
        }
        startLookup(at: location)
    }

    func overlayMenuDidClose(at location: CGPoint) {
        debounceWorkItem?.cancel()
        if isTapKeptOverlayPresented {
            // The chosen item may be outside the panel when tracking ends.
            tapKeptOverlayMovementOrigin = location
        }
    }

    func handleTapKeptOverlayMouseMoved(to location: CGPoint) {
        guard isTapKeptOverlayPresented, !isTrackingOverlayMenu else { return }
        let shouldDismiss = TapKeptOverlayPersistencePolicy.shouldDismissOnMouseMove(
            startLocation: tapKeptOverlayMovementOrigin,
            currentLocation: location,
            overlayFrame: overlayWindowController.visibleFrame,
            wordPanelFrame: visibleParagraphWordFrame,
            movementThreshold: tapKeptOverlayMovementThreshold
        )

        guard shouldDismiss else { return }
        dismissOverlay()
    }

    private func startLookup(at mouseLocation: CGPoint, ocrOnly: Bool = false) {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        clearSelectedTextReplacementSession()
        activeLookupMode = .word
        hideInPlaceImageTranslation()
        cancelActiveLookupWork(outcome: .superseded)
        clearParagraphSourceRegion()
        let lookupID = UUID()
        let trace = LookupPerformanceTrace(lookupID: lookupID)
        activeLookupID = lookupID
        activeLookupTrace = trace
        lookupPerformanceReporter.beginLookup(trace)

        let selectedTextEnabled = !ocrOnly && settings.selectedTextTranslationEnabled
        let hasAccessibilityPermission = permissions.status.accessibility
        let selectedTextProbeRequest = supportsSelectedTextTranslation
            && selectedTextEnabled
            && hasAccessibilityPermission
            ? SelectedTextProbeRequest.capture(mouseLocation: mouseLocation)
            : nil
        activeSelectedTextProbeRequest = selectedTextProbeRequest
        let request = SinglePressLookupRequest(
            lookupID: lookupID,
            mouseLocation: mouseLocation,
            supportsSelectedText: supportsSelectedTextTranslation,
            selectedTextEnabled: selectedTextEnabled,
            clipboardFallbackEnabled: settings.selectedTextClipboardFallback,
            hasAccessibilityPermission: hasAccessibilityPermission,
            selectedTextProbeRequest: selectedTextProbeRequest
        )
        lookupTask = Task { [weak self] in
            await self?.performLookup(request: request)
        }
    }

    private func startParagraphLookup(at mouseLocation: CGPoint) {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        hideInPlaceImageTranslation()
        cancelActiveLookupWork()
        clearParagraphSourceRegion()
        let hoveredTextRequest = ParagraphAccessibilityTextPolicy.shouldRequest(
            supportsSelectedText: supportsSelectedTextTranslation,
            selectedTextEnabled: settings.selectedTextTranslationEnabled,
            hasAccessibilityPermission: permissions.status.accessibility,
            presentationMode: settings.sentenceTranslationPresentationMode
        )
            ? SelectedTextProbeRequest.capture(mouseLocation: mouseLocation)
            : nil
        let lookupID = UUID()
        activeLookupID = lookupID
        let imageLookup = usesImageSentenceTranslation
        if imageLookup {
            // OCR has not found the source rectangle yet. Keep Escape and hotkey
            // release active without opening the sentence panel over the capture.
            setOverlayAnchor(mouseLocation)
            overlayWindowController.hideWindowOnly()
            overlayState = .paragraphLoading
            syncOverlayDismissalMonitoring()
        } else {
            updateOverlay(state: .paragraphLoading, anchor: mouseLocation)
        }
        lookupTask = Task { [weak self] in
            await self?.performParagraphLookup(
                lookupID: lookupID,
                mouseLocation: mouseLocation,
                imageLookup: imageLookup,
                hoveredTextRequest: hoveredTextRequest
            )
        }
    }

    func setParagraphSourceRegion(_ rect: CGRect, selectionMode: DoubleTapSentenceTranslationMode) {
        paragraphSourceRegion = (rect, selectionMode)
        refreshParagraphSourceHighlight()
    }

    private func refreshParagraphSourceHighlight() {
        if let region = paragraphSourceRegion, region.selectionMode == .cursorParagraph,
           !usesImageSentenceTranslation, !isParagraphRegionInteractionActive {
            paragraphHighlightWindowController.show(at: region.rect)
        } else {
            paragraphHighlightWindowController.hide()
        }
    }

    private func clearParagraphSourceRegion() {
        guard paragraphSourceRegion != nil else { return }
        paragraphSourceRegion = nil
        paragraphHighlightWindowController.hide()
    }

    private func handleParagraphRegionResizeBegan() {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        isParagraphRegionInteractionActive = true
        cancelPendingParagraphPresentation()
        overlayWindowController.hideWindowOnly()
        hideInPlaceImageTranslation()
    }

    @discardableResult
    private func startParagraphRegionLookup(
        _ rect: CGRect,
        selectionMode: DoubleTapSentenceTranslationMode,
        contextWord: OverlayContent? = nil
    ) -> Bool {
        guard !selectedTextReplacementCoordinator.isBusy else { return false }
        isParagraphRegionInteractionActive = false
        guard rect.width > 0, rect.height > 0 else { return false }
        let imageLookup = usesImageSentenceTranslation && contextWord == nil
        guard permissions.status.screenRecording else {
            if imageLookup {
                cancelActiveLookupWork()
                showInPlaceImageTranslation(state: .failed(L("Enable Screen Recording")), rect: rect)
                return true
            }
            updateOverlay(state: .error(L("Enable Screen Recording")), anchor: overlayAnchor)
            return false
        }

        activeLookupMode = .ocrSentence
        isHotkeyActive = true
        cancelActiveLookupWork()

        let lookupID = UUID()
        activeLookupID = lookupID
        setParagraphSourceRegion(rect, selectionMode: selectionMode)
        if settings.debugShowOcrRegion {
            debugOverlayWindowController.show(at: rect)
        }
        setOverlayAnchor(CGPoint(x: rect.midX, y: rect.minY))
        if ParagraphRegionLoadingOverlayPolicy.shouldShowLoadingOverlay(
            presentationMode: settings.sentenceTranslationPresentationMode
        ) {
            updateOverlay(state: .paragraphLoading, anchor: overlayAnchor)
        } else {
            overlayWindowController.hideWindowOnly()
            // Keep the lookup dismissible if the hotkey is released during capture,
            // even though the sentence popup stays hidden.
            overlayState = .paragraphLoading
            if imageLookup {
                // This panel is excluded from screen capture. Keep the selected
                // area visible from mouse-up, including while capture is pending.
                showInPlaceImageTranslation(state: .loading, rect: rect)
            } else {
                syncOverlayDismissalMonitoring()
            }
        }

        lookupTask = Task { [weak self] in
            await self?.performManualParagraphRegionLookup(
                rect: rect, lookupID: lookupID, imageLookup: imageLookup, contextWord: contextWord
            )
        }
        return true
    }

    func performLookup(request: SinglePressLookupRequest) async {
        let lookupID = request.lookupID
        guard !Task.isCancelled, activeLookupID == lookupID else { return }
        let performance = lookupPerformanceContext(for: lookupID)
        performance?.begin(.routeResolution)
        let selectedTextProbeRequest = request.selectedTextProbeRequest
        var capturedReplacementContextID: UUID?
        var didAdoptReplacementContext = false
        defer {
            if !didAdoptReplacementContext, let contextID = capturedReplacementContextID {
                Task { await selectedTextService.releaseReplacementContext(contextID) }
            }
        }

        let decision = await SinglePressLookupCoordinator.resolve(
            request: request,
            accessibilityProbe: { [weak self] probeRequest in
                guard let self else {
                    return SinglePressLookupResolution(
                        intent: .ocrWord,
                        shouldTryClipboardFallback: false
                    )
                }
                guard let selectedTextProbeRequest else {
                    return SinglePressLookupResolution(
                        intent: .ocrWord,
                        shouldTryClipboardFallback: false
                    )
                }
                performance?.begin(.accessibilityProbe)
                let resolution = await self.resolveSinglePressLookupIntent(
                    request: probeRequest,
                    selectedTextProbeRequest: selectedTextProbeRequest
                )
                if case .selectedTextSentence(let snapshot) = resolution.intent {
                    capturedReplacementContextID = snapshot.replacementContextID
                }
                let remainsActive = !Task.isCancelled
                    && self.activeLookupID == probeRequest.lookupID
                performance?.end(
                    .accessibilityProbe,
                    outcome: remainsActive ? .succeeded : .cancelled
                )
                return resolution
            },
            clipboardProbe: { [weak self] probeRequest in
                guard let self, self.activeLookupID == lookupID,
                      let selectedTextProbeRequest else { return nil }
                performance?.begin(.clipboardFallback)
                let snapshot = await self.selectedTextService.clipboardFallbackSnapshot(
                    request: selectedTextProbeRequest
                )
                let remainsActive = !Task.isCancelled
                    && self.activeLookupID == probeRequest.lookupID
                performance?.end(
                    .clipboardFallback,
                    outcome: remainsActive
                        ? (snapshot == nil ? .failed : .succeeded)
                        : .cancelled
                )
                if let snapshot {
                    self.debugSelectedTextRoute(
                        "clipboard fallback succeeded text=\"\(self.truncate(snapshot.text))\""
                    )
                }
                return snapshot
            },
            loadOCRCandidate: { [weak self] candidateRequest in
                guard let self, self.activeLookupID == lookupID,
                      selectedTextProbeRequest?.hasCurrentScreenConfiguration != false else {
                    return OcrWordCandidateLoadResult.cancelled
                }
                return await self.loadOcrWordCandidate(request: candidateRequest)
            },
            routeResolved: { [weak self] route in
                guard let self else { return }
                performance?.end(.routeResolution, outcome: .succeeded)
                guard let trace = performance?.trace else { return }
                switch route {
                case .selectedText(let source):
                    self.lookupPerformanceReporter.recordRoute(
                        source == .clipboard
                            ? .clipboardSelection
                            : .accessibilitySelection,
                        trace: trace
                    )
                case .ocr:
                    self.lookupPerformanceReporter.recordRoute(
                        request.supportsSelectedText ? .directOCR : .appStoreOCR,
                        trace: trace
                    )
                }
            },
            isRequestCurrent: { [weak self] in
                self?.activeLookupID == lookupID
                    && selectedTextProbeRequest?.hasCurrentScreenConfiguration != false
            }
        )

        guard !Task.isCancelled, activeLookupID == lookupID else {
            performance?.end(.routeResolution, outcome: .cancelled)
            return
        }

        switch decision {
        case .selectedText(let snapshot):
            // Keep the source window captured before the sentence panel appeared.
            activeLookupMode = .selectedTextSentence
            replaceSelectedTextReplacementSession(for: snapshot)
            didAdoptReplacementContext = selectedTextReplacementSession?.contextID == snapshot.replacementContextID
            await performSelectedTextSentenceLookup(
                snapshot: snapshot,
                lookupID: lookupID,
                mouseLocation: request.mouseLocation
            )

        case .ocr(let candidate):
            activeLookupMode = .word
            clearSelectedTextReplacementSession()
            await presentOcrWordCandidate(candidate, request: request)

        case .cancelled:
            performance?.end(.routeResolution, outcome: .cancelled)
        }
    }

    private func loadOcrWordCandidate(
        request: SinglePressLookupRequest
    ) async -> OcrWordCandidateLoadResult {
        let lookupID = request.lookupID
        let mouseLocation = request.mouseLocation
        let performance = lookupPerformanceContext(for: lookupID)
        guard permissions.status.screenRecording else {
            return .missingScreenRecordingPermission
        }

        guard let capture = await captureService.captureAroundCursor(
            at: mouseLocation,
            performance: performance
        ) else {
            return Task.isCancelled || activeLookupID != lookupID
                ? .cancelled
                : .captureFailed
        }
        guard !Task.isCancelled, activeLookupID == lookupID else { return .cancelled }

        if settings.debugShowOcrRegion {
            debugOverlayWindowController.show(at: capture.region.rect)
        }

        let normalizedPoint = normalizedCursorPoint(mouseLocation, in: capture.region.rect)
        do {
            performance?.begin(.ocr)
            let words = try await ocrService.recognizeWords(
                in: capture.image,
                language: settings.sourceLanguage
            )
            guard !Task.isCancelled, activeLookupID == lookupID else {
                performance?.end(.ocr, outcome: .cancelled)
                return .cancelled
            }
            performance?.end(.ocr, outcome: .succeeded)

            let wordBoxes = words.map(\.boundingBox)
            guard let selected = selectWord(from: words, normalizedPoint: normalizedPoint) else {
                return .noWord(
                    captureRect: capture.region.rect,
                    wordBoxes: wordBoxes
                )
            }
            return .word(
                OcrWordCandidate(
                    text: selected.text,
                    contextText: selected.contextText,
                    readingContext: WordReadingContext(
                        word: selected.text,
                        line: selected.contextText,
                        token: selected.contextRange,
                        sourceRect: selected.contextBounds.map { screenRect(for: $0, in: capture.region.rect) },
                        wordRect: screenRect(for: selected.boundingBox, in: capture.region.rect),
                        leadingClipped: selected.contextBounds.map { $0.minX < 0.01 } ?? false,
                        trailingClipped: selected.contextBounds.map { $0.maxX > 0.99 } ?? false
                    ),
                    captureRect: capture.region.rect,
                    wordBoxes: wordBoxes
                )
            )
        } catch is CancellationError {
            performance?.end(.ocr, outcome: .cancelled)
            return .cancelled
        } catch {
            guard !Task.isCancelled, activeLookupID == lookupID else {
                performance?.end(.ocr, outcome: .cancelled)
                return .cancelled
            }
            performance?.end(.ocr, outcome: .failed)
            let failure = OCRRecognitionFailure(error)
            let nsError = error as NSError
            Self.ocrLogger.error(
                "Word OCR failed reason=\(failure.diagnosticReason, privacy: .public) domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public)"
            )
            return .failed(
                reason: ManualEntryReason(recognition: failure),
                captureRect: capture.region.rect
            )
        }
    }

    private func presentOcrWordCandidate(
        _ result: OcrWordCandidateLoadResult,
        request: SinglePressLookupRequest
    ) async {
        guard !Task.isCancelled, activeLookupID == request.lookupID else { return }

        switch result {
        case .missingScreenRecordingPermission:
            recordWordFailure(.permission, lookupID: request.lookupID, anchor: request.mouseLocation)

        case .captureFailed:
            debugOverlayWindowController.hide()
            recordWordFailure(.captureFailed, lookupID: request.lookupID, anchor: request.mouseLocation)

        case .noWord(let captureRect, let wordBoxes):
            if settings.debugShowOcrRegion {
                debugOverlayWindowController.show(at: captureRect, wordBoxes: wordBoxes)
                updateOverlay(state: .noWord, anchor: request.mouseLocation)
            } else {
                debugOverlayWindowController.hide()
                recordWordFailure(.noWord, lookupID: request.lookupID, anchor: request.mouseLocation)
            }

        case .word(let candidate):
            if settings.debugShowOcrRegion {
                debugOverlayWindowController.show(
                    at: candidate.captureRect,
                    wordBoxes: candidate.wordBoxes
                )
            } else {
                debugOverlayWindowController.hide()
            }
            guard shouldPerformLookup(for: candidate.text) else {
                hideOverlay()
                return
            }
            await performWordLookup(
                word: candidate.text,
                languagePair: resolveLookupLanguagePair(
                    for: candidate.text,
                    contextText: candidate.readingContext?.text ?? candidate.contextText
                ),
                lookupID: request.lookupID,
                anchor: request.mouseLocation,
                readingContext: candidate.readingContext
            )

        case .failed(let reason, let captureRect):
            if settings.debugShowOcrRegion {
                debugOverlayWindowController.show(at: captureRect)
            }
            recordWordFailure(reason, lookupID: request.lookupID, anchor: request.mouseLocation)

        case .cancelled:
            return
        }
    }

    func lookupParagraphWord(_ word: String, from origin: ParagraphWordOrigin, at anchor: CGPoint) {
        let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty,
              !selectedTextReplacementCoordinator.isBusy,
              case .paragraphResult(let paragraph) = overlayState,
              let languagePair = paragraph.wordLanguagePair(
                  for: word,
                  from: origin,
                  configuredPair: configuredLanguagePair(),
                  bidirectional: settings.bidirectionalTranslationEnabled
              ) else { return }

        cancelParagraphWordLookup()
        let lookupID = UUID()
        paragraphWordLookupID = lookupID
        paragraphWordLookupTask = Task { [weak self] in
            await self?.performWordLookup(
                word: word,
                languagePair: languagePair,
                lookupID: lookupID,
                anchor: anchor
            )
        }
    }

    func dismissParagraphWord() {
        guard paragraphWordLookupID != nil else { return }
        cancelParagraphWordLookup()
        paragraphWordContent = nil
        paragraphWordWindowController.hide()
    }

    private func cancelParagraphWordLookup() {
        guard paragraphWordLookupID != nil else { return }
        paragraphWordLookupID = nil
        paragraphWordLookupTask?.cancel()
        paragraphWordLookupTask = nil
        if activePronunciationRequest?.kind == .word {
            speechService.stopSpeaking()
        }
    }

    func changeWordSource(to identifier: String, lookupID: UUID) {
        guard !selectedTextReplacementCoordinator.isBusy,
              let content = wordContent(for: lookupID), content.lookupID == lookupID,
              let history = content.historyLookup else { return }
        let pair = LookupLanguagePairResolver.route(configured: configuredLanguagePair(), identifiedSource: identifier)
        guard pair.sourceIdentifier != content.sourceLanguageIdentifier else { return }

        let isParagraphWord = paragraphWordLookupID == lookupID
        let newID = UUID()
        let anchor = overlayAnchor
        if isParagraphWord {
            cancelParagraphWordLookup()
            paragraphWordLookupID = newID
        } else {
            cancelActiveLookupWork(outcome: .superseded)
            activeLookupID = newID
        }

        let task = Task { [weak self] in
            guard let self else { return }
            await self.performWordLookup(
                word: content.word,
                languagePair: pair,
                lookupID: newID,
                anchor: anchor,
                readingContext: content.readingContext,
                correctingLookup: history
            )
        }
        if isParagraphWord {
            paragraphWordLookupTask = task
        } else {
            lookupTask = task
        }
    }

    private func performWordLookup(
        word: String,
        languagePair: LookupLanguagePair,
        lookupID: UUID,
        anchor: CGPoint,
        readingContext: WordReadingContext? = nil,
        correctingLookup: LearningLookup? = nil
    ) async {
        guard !Task.isCancelled, activeLookupID == lookupID || paragraphWordLookupID == lookupID else { return }
        let performance = lookupPerformanceContext(for: lookupID)
        let sourceLanguage = languagePair.sourceLanguage
        let targetLanguage = languagePair.targetLanguage
        let supportedDictionarySources = dictionarySources(for: languagePair)

        if settings.playWordPronunciation {
            speakOverlayText(
                word,
                kind: .word,
                languageIdentifier: languagePair.sourceIdentifier,
                performance: performance
            )
        }

        if settings.copyWord, correctingLookup == nil {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(word, forType: .string)
        }
        var initialContent = makeInitialOverlayContent(
            word: word,
            sources: supportedDictionarySources,
            primaryTranslationState: languagePair.isSameLanguage
                ? .ready(word, isFallback: false)
                : .loading,
            languagePair: languagePair
        )
        initialContent.readingContext = readingContext
        initialContent.lookupID = lookupID
        let history = correctingLookup ?? LearningLookup()
        initialContent.historyLookup = history
        if paragraphWordLookupID == lookupID {
            paragraphWordContent = initialContent
            if correctingLookup != nil {
                paragraphWordWindowController.refreshLayoutIfNeeded()
            } else {
                paragraphWordWindowController.show(at: anchor)
                paragraphWordWindowController.setInteractive(true, requestsKeyboardFocus: false)
            }
        } else {
            presentWordResult(initialContent, anchor: anchor)
        }

        await LearningLookupPersistenceCoordinator.run(
            recordLookup: { [learningService] in
                guard correctingLookup == nil else { return }
                performance?.begin(.learningRecord)
                await learningService.recordLookup(
                    word: word,
                    sourceLanguageIdentifier: languagePair.sourceIdentifier,
                    lookup: history
                )
                performance?.end(.learningRecord, outcome: .succeeded)
            },
            awaitResults: { [weak self, dictionaryService, translationBridge] in
                guard let self else { return }
                await withTaskGroup(of: Void.self) { group in
                    if !languagePair.isSameLanguage {
                        group.addTask { [weak self, translationBridge] in
                            guard let self else { return }
                            let translationState = await self.loadPrimaryTranslationState(
                                word: word,
                                languagePair: languagePair,
                                sourceLanguage: sourceLanguage,
                                targetLanguage: targetLanguage,
                                translationBridge: translationBridge
                            )
                            await self.applyPrimaryTranslationState(
                                translationState,
                                lookupID: lookupID,
                                anchor: anchor
                            )
                        }
                        await Task.yield()
                    }

                    for source in supportedDictionarySources {
                        group.addTask { [weak self, dictionaryService, translationBridge] in
                            guard let self, !Task.isCancelled else { return }
                            let result = await Self.lookupDictionarySection(
                                word: word,
                                source: source,
                                dictionaryService: dictionaryService,
                                sourceIdentifier: languagePair.sourceIdentifier,
                                targetIdentifier: languagePair.targetIdentifier,
                                preferEnglish: languagePair.targetIsEnglish,
                                sourceLanguage: sourceLanguage,
                                targetLanguage: targetLanguage,
                                translationBridge: translationBridge
                            )
                            await self.applyDictionarySectionResult(
                                result,
                                lookupID: lookupID,
                                anchor: anchor
                            )
                        }
                    }

                    // A reader can leave as soon as one source shows the corrected meaning.
                    // Save it while other sources load. The normal final commit fills in the rest.
                    if let correctingLookup {
                        for await _ in group {
                            guard !Task.isCancelled, let content = self.wordContent(for: lookupID),
                                  content.hasPendingResults else { break }
                            guard let definition = Self.learningDefinitionText(from: content) else { continue }
                            await self.learningService.updateDefinition(
                                word: word,
                                definitionText: definition,
                                lookup: correctingLookup,
                                correctedSourceLanguageIdentifier: languagePair.sourceIdentifier
                            )
                            break
                        }
                    }
                }
            },
            isCurrent: { [weak self] in
                guard let self else { return false }
                return self.wordContent(for: lookupID) != nil
            },
            makeFinalCommit: { [weak self] in
                guard let self,
                      let finalContent = self.wordContent(for: lookupID),
                      let definitionText = Self.learningDefinitionText(from: finalContent) else {
                    return nil
                }
                return LearningDefinitionCommit(
                    word: finalContent.word,
                    definitionText: definitionText
                )
            },
            updateDefinition: { [learningService] commit in
                performance?.begin(.learningDefinition)
                _ = await learningService.updateDefinition(
                    word: commit.word,
                    definitionText: commit.definitionText,
                    lookup: history,
                    correctedSourceLanguageIdentifier: correctingLookup == nil ? nil : languagePair.sourceIdentifier
                )
                performance?.end(.learningDefinition, outcome: .succeeded)
            }
        )
    }

    private func resolveSinglePressLookupIntent(
        request: SinglePressLookupRequest,
        selectedTextProbeRequest: SelectedTextProbeRequest
    ) async -> SinglePressLookupResolution {
        let mouseLocation = request.mouseLocation
        debugSelectedTextRoute(
            """
            start mouse=\(describe(point: mouseLocation)) \
            selectedTextSupported=\(request.supportsSelectedText) \
            selectedTextEnabled=\(request.selectedTextEnabled) \
            accessibility=\(request.hasAccessibilityPermission) \
            likelySandboxed=\(isLikelySandboxedRuntime()) \
            bundlePath=\(Bundle.main.bundlePath) \
            home=\(NSHomeDirectory()) \
            tmp=\(FileManager.default.temporaryDirectory.path)
            """
        )

        guard request.supportsSelectedText else {
            debugSelectedTextRoute("decision=ocrWord reason=unsupportedChannel")
            return SinglePressLookupResolution(intent: .ocrWord, shouldTryClipboardFallback: false)
        }

        guard request.selectedTextEnabled else {
            debugSelectedTextRoute("decision=ocrWord reason=featureDisabled")
            return SinglePressLookupResolution(intent: .ocrWord, shouldTryClipboardFallback: false)
        }

        guard request.hasAccessibilityPermission else {
            debugSelectedTextRoute("decision=ocrWord reason=missingAccessibility")
            return SinglePressLookupResolution(intent: .ocrWord, shouldTryClipboardFallback: false)
        }

        let result = await selectedTextService.probeSelection(request: selectedTextProbeRequest)
        let resolution = SinglePressLookupRouter.resolveAccessibility(
            mouseLocation: mouseLocation,
            probeResult: result
        )
        switch resolution.intent {
        case .selectedTextSentence:
            debugSelectedTextRoute("decision=selectedTextSentence")
        case .ocrWord:
            debugSelectedTextRoute("decision=ocrWord clipboardFallback=\(resolution.shouldTryClipboardFallback)")
            if let contextID = result.snapshot?.replacementContextID {
                await selectedTextService.releaseReplacementContext(contextID)
            }
        }
        return resolution
    }

    private func handleRecognizedSentence(_ text: String, sourceLanguage: Locale.Language) {
        if settings.playSentencePronunciation {
            speakOverlayText(text, kind: .sentence, languageIdentifier: sourceLanguage.minimalIdentifier)
        }
        if settings.copySentence {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
    }

    private func performSelectedTextSentenceLookup(
        snapshot: SelectedTextSnapshot,
        lookupID: UUID,
        mouseLocation: CGPoint
    ) async {
        clearParagraphSourceRegion()

        let languagePair = resolveParagraphLanguagePair(for: snapshot.text)
        let sourceLanguage = languagePair.sourceLanguage
        handleRecognizedSentence(snapshot.text, sourceLanguage: sourceLanguage)

        let sources = settings.initialSentenceTranslationSources
        let initialContent = makeSentenceContent(
            originalText: snapshot.text,
            languagePair: languagePair,
            sources: sources
        )
        updateOverlay(state: .paragraphResult(initialContent), anchor: mouseLocation)
        await performSentenceTranslations(
            originalText: snapshot.text,
            languagePair: languagePair,
            sources: sources,
            lookupID: lookupID,
            anchor: mouseLocation
        )
    }

    private func performParagraphLookup(
        lookupID: UUID,
        mouseLocation: CGPoint,
        imageLookup: Bool,
        hoveredTextRequest: SelectedTextProbeRequest?
    ) async {
        guard !Task.isCancelled, activeLookupID == lookupID else { return }
        guard permissions.status.screenRecording else {
            if imageLookup {
                showImageTranslationError(L("Enable Screen Recording"))
                return
            }
            updateOverlay(state: .error(L("Enable Screen Recording")), anchor: mouseLocation)
            return
        }

        guard let capture = await captureService.captureCurrentDisplay(at: mouseLocation) else {
            guard !Task.isCancelled, activeLookupID == lookupID else { return }
            paragraphHighlightWindowController.hide()
            if imageLookup {
                showImageTranslationError(L("Capture failed"))
                return
            }
            updateOverlay(state: .error(L("Capture failed")), anchor: mouseLocation)
            return
        }

        guard !Task.isCancelled, activeLookupID == lookupID else { return }
        if settings.debugShowOcrRegion {
            debugOverlayWindowController.show(at: capture.region.rect)
        }

        let normalizedPoint = normalizedCursorPoint(mouseLocation, in: capture.region.rect)

        func noTextUnderCursor() {
            paragraphHighlightWindowController.hide()
            if imageLookup {
                showImageTranslationError(L("No text detected"))
            } else {
                presentManualTextEntryFallback(anchor: mouseLocation)
            }
        }

        do {
            let selectionResult = try await ocrService.recognizeCursorParagraph(
                in: capture.image,
                language: settings.sourceLanguage,
                normalizedPoint: normalizedPoint
            ) {
                guard let hoveredTextRequest,
                      let hoveredText = await selectedTextService.hoveredTextSelection(
                          request: hoveredTextRequest
                      ) else { return nil }
                return OCRService.makeHoveredTextFallback(
                    from: hoveredText,
                    in: capture.region.rect
                )
            }
            guard !Task.isCancelled, activeLookupID == lookupID else { return }

            guard imageLookup == usesImageSentenceTranslation else {
                showImageTranslationError(L("Settings changed. Select the area again."))
                return
            }
            switch selectionResult {
            case .noText:
                noTextUnderCursor()
                return
            case .textLine(let line):
                let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else {
                    noTextUnderCursor()
                    return
                }

                let lineRect = screenRect(for: line.boundingBox, in: capture.region.rect)
                setParagraphSourceRegion(lineRect, selectionMode: .cursorParagraph)

                if usesImageSentenceTranslation {
                    await performImageSentenceTranslation(
                        image: capture.image, captureRect: capture.region.rect,
                        selection: RecognizedParagraph(text: text, lines: [line], boundingBox: line.boundingBox),
                        lookupID: lookupID
                    )
                    return
                }

                let languagePair = resolveParagraphLanguagePair(for: text)
                handleRecognizedSentence(text, sourceLanguage: languagePair.sourceLanguage)

                let sources = settings.initialSentenceTranslationSources
                let initialContent = makeSentenceContent(
                    originalText: text,
                    languagePair: languagePair,
                    sources: sources
                )
                updateOverlay(state: .paragraphResult(initialContent), anchor: mouseLocation)

                await performSentenceTranslations(
                    originalText: text,
                    languagePair: languagePair,
                    sources: sources,
                    lookupID: lookupID,
                    anchor: mouseLocation
                )
                return
            case .hoveredText(let fallback):
                let text = fallback.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else {
                    noTextUnderCursor()
                    return
                }

                if usesImageSentenceTranslation, let paragraph = fallback.imageParagraph {
                    let paragraphRect = screenRect(for: paragraph.boundingBox, in: capture.region.rect)
                    setParagraphSourceRegion(paragraphRect, selectionMode: .cursorParagraph)
                    await performImageSentenceTranslation(
                        image: capture.image,
                        captureRect: capture.region.rect,
                        selection: paragraph,
                        lookupID: lookupID
                    )
                    return
                }

                if !fallback.boundingBox.isEmpty {
                    let fallbackRect = screenRect(for: fallback.boundingBox, in: capture.region.rect)
                    setParagraphSourceRegion(fallbackRect, selectionMode: .cursorParagraph)
                } else {
                    clearParagraphSourceRegion()
                }

                let languagePair = resolveParagraphLanguagePair(for: text)
                handleRecognizedSentence(text, sourceLanguage: languagePair.sourceLanguage)

                let sources = settings.initialSentenceTranslationSources
                let initialContent = makeSentenceContent(
                    originalText: text,
                    languagePair: languagePair,
                    sources: sources
                )
                updateOverlay(state: .paragraphResult(initialContent), anchor: mouseLocation)

                await performSentenceTranslations(
                    originalText: text,
                    languagePair: languagePair,
                    sources: sources,
                    lookupID: lookupID,
                    anchor: mouseLocation
                )
                return
            case .english(let paragraph):
                let paragraphRect = screenRect(for: paragraph.boundingBox, in: capture.region.rect)
                setParagraphSourceRegion(paragraphRect, selectionMode: .cursorParagraph)

                if usesImageSentenceTranslation {
                    await performImageSentenceTranslation(
                        image: capture.image, captureRect: capture.region.rect,
                        selection: paragraph,
                        lookupID: lookupID
                    )
                    return
                }

                let languagePair = resolveParagraphLanguagePair(for: paragraph.text)
                handleRecognizedSentence(paragraph.text, sourceLanguage: languagePair.sourceLanguage)

                let sources = settings.initialSentenceTranslationSources
                let structure = ParagraphTextStructure.fromRecognizedLines(paragraph.lines)
                let initialContent = makeSentenceContent(
                    originalText: paragraph.text,
                    ocrStructure: structure,
                    languagePair: languagePair,
                    sources: sources
                )
                updateOverlay(state: .paragraphResult(initialContent), anchor: mouseLocation)

                await performSentenceTranslations(
                    originalText: paragraph.text,
                    ocrStructure: structure,
                    languagePair: languagePair,
                    sources: sources,
                    lookupID: lookupID,
                    anchor: mouseLocation
                )
                return
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, activeLookupID == lookupID else { return }
            let failure = OCRRecognitionFailure(error)
            let nsError = error as NSError
            Self.ocrLogger.error(
                "Paragraph OCR failed reason=\(failure.diagnosticReason, privacy: .public) image=\(imageLookup, privacy: .public) domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public)"
            )
            paragraphHighlightWindowController.hide()
            if settings.debugShowOcrRegion {
                debugOverlayWindowController.show(at: capture.region.rect)
            }
            let message = failure.message
            if imageLookup {
                showImageTranslationError(message)
                return
            }
            let content = ParagraphOverlayContent(
                originalText: nil,
                translationState: .failed(message)
            )
            updateOverlay(state: .paragraphResult(content), anchor: mouseLocation)
        }
    }

    private func performManualParagraphRegionLookup(
        rect: CGRect, lookupID: UUID, imageLookup: Bool, contextWord: OverlayContent?
    ) async {
        guard !Task.isCancelled, activeLookupID == lookupID else { return }
        let anchor = overlayAnchor

        guard let capture = await captureService.capture(rect: rect) else {
            guard !Task.isCancelled, activeLookupID == lookupID else { return }
            if imageLookup {
                showImageTranslationError(L("Capture failed"))
                return
            }
            hideInPlaceImageTranslation()
            if let contextWord {
                presentManualTextEntryFallback(anchor: anchor, reason: .captureFailed, contextWord: contextWord)
                return
            }
            let content = ParagraphOverlayContent(
                originalText: nil,
                translationState: .failed(L("Capture failed"))
            )
            updateOverlay(state: .paragraphResult(content), anchor: anchor)
            return
        }
        guard !Task.isCancelled, activeLookupID == lookupID else { return }
        paragraphSourceRegion?.rect = capture.region.rect

        if settings.debugShowOcrRegion {
            debugOverlayWindowController.show(at: capture.region.rect)
        }

        if imageLookup {
            guard usesImageSentenceTranslation else {
                showImageTranslationError(L("Settings changed. Select the area again."))
                return
            }
            await performImageSentenceTranslation(
                image: capture.image, captureRect: capture.region.rect, lookupID: lookupID
            )
            return
        }

        do {
            let (_, lines) = try await ocrService.recognizeParagraphsWithRawLines(
                in: capture.image,
                language: settings.sourceLanguage
            )
            guard !Task.isCancelled, activeLookupID == lookupID else { return }

            let text = OCRService.recognizedText(from: lines)
            guard !text.isEmpty else {
                presentManualTextEntryFallback(anchor: anchor, contextWord: contextWord)
                return
            }
            if let contextWord {
                // Reselecting an excerpt is still part of the word lookup. Show
                // exactly what was captured before sending or reading any of it.
                presentWordContext(contextWord, text: text)
                return
            }

            let languagePair = resolveParagraphLanguagePair(for: text)
            let sourceLanguage = languagePair.sourceLanguage

            handleRecognizedSentence(text, sourceLanguage: sourceLanguage)

            let sources = settings.initialSentenceTranslationSources
            let readingLines = OCRService.mergeHorizontallyAdjacentLineFragments(in: lines)
            let structure = ParagraphTextStructure.fromRecognizedLines(readingLines)
            let initialContent = makeSentenceContent(
                originalText: text,
                ocrStructure: structure,
                languagePair: languagePair,
                sources: sources
            )
            updateOverlay(state: .paragraphResult(initialContent), anchor: anchor)

            await performSentenceTranslations(
                originalText: text,
                ocrStructure: structure,
                languagePair: languagePair,
                sources: sources,
                lookupID: lookupID,
                anchor: anchor
            )
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, activeLookupID == lookupID else { return }
            let failure = OCRRecognitionFailure(error)
            let nsError = error as NSError
            Self.ocrLogger.error(
                "Region OCR failed reason=\(failure.diagnosticReason, privacy: .public) domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public)"
            )
            if let contextWord {
                presentManualTextEntryFallback(
                    anchor: anchor,
                    reason: ManualEntryReason(recognition: failure),
                    contextWord: contextWord
                )
                return
            }
            let message = failure.message
            let content = ParagraphOverlayContent(
                originalText: nil,
                translationState: .failed(message)
            )
            updateOverlay(state: .paragraphResult(content), anchor: anchor)
        }
    }

    private func makeInitialOverlayContent(
        word: String,
        sources: [DictionarySource],
        primaryTranslationState: OverlayPrimaryTranslationState,
        languagePair: LookupLanguagePair
    ) -> OverlayContent {
        let enabledSources = sources.filter(\.isEnabled)

        return OverlayContent(
            word: word,
            phonetic: nil,
            primaryTranslationState: primaryTranslationState,
            usesCompactPrimaryTranslationStyle: !enabledSources.isEmpty,
            dictionarySections: enabledSources.map {
                OverlayDictionarySection(sourceType: $0.type, state: .loading)
            },
            sourceLanguageIdentifier: languagePair.sourceIdentifier,
            targetLanguageIdentifier: languagePair.targetIdentifier
        )
    }

    // A failed OCR attempt may finish on either side of the double-tap window.
    // Only a confirmed single tap may open the recovery panel.
    func recordWordFailure(_ reason: ManualEntryReason, lookupID: UUID, anchor: CGPoint) {
        guard activeLookupID == lookupID, activeLookupMode == .word else { return }
        if isTapKeptOverlayPresented {
            openTextEntry(at: anchor, reason: reason)
        } else if isHotkeyActive {
            hideOverlay()
            pendingWordFailure = (lookupID, anchor, reason)
        }
    }

    func openManualTranslation() {
        openTextEntry(at: NSEvent.mouseLocation, reason: .menu)
    }

    private func openTextEntry(at anchor: CGPoint, reason: ManualEntryReason) {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        dismissOverlay()
        if #available(macOS 15.0, *) { ensureTranslationService() }
        activeLookupID = UUID()
        activeLookupMode = .ocrSentence
        isParagraphOverlayPinned = true
        armPersistentOverlayApplicationMonitoring()
        presentManualTextEntryFallback(anchor: anchor, reason: reason)
    }

    func retryWordLookup() {
        guard case .paragraphResult(let content) = overlayState, content.isManualTextEntry,
              !selectedTextReplacementCoordinator.isBusy else { return }
        let anchor = overlayAnchor
        dismissOverlay()
        startMouseTracking()
        startLookup(at: anchor, ocrOnly: true)
        keepOverlayAfterTap()
    }

    private func presentManualTextEntryFallback(
        anchor: CGPoint, reason: ManualEntryReason = .noText, contextWord: OverlayContent? = nil
    ) {
        clearParagraphSourceRegion()
        var content = ParagraphOverlayContent(
            originalText: nil,
            translationState: .failed(""),
            showsNativeTranslation: false,
            isManualInputFallback: true,
            isManualTextEntry: true
        )
        content.entryReason = reason
        content.contextWord = contextWord
        updateOverlay(state: .paragraphResult(content), anchor: anchor)
    }

    private func loadPrimaryTranslationState(
        word: String,
        languagePair: LookupLanguagePair,
        sourceLanguage: Locale.Language,
        targetLanguage: Locale.Language,
        translationBridge: TranslationBridge
    ) async -> OverlayPrimaryTranslationState {
        if #available(macOS 15.0, *) {
            let status = await refreshLanguageAvailabilityStatus(for: languagePair)
            guard status == .installed else {
                return .failed(message(for: status, pair: languagePair), needsLanguagePack: status == .supported)
            }

            do {
                let translated = try await translationBridge.translate(
                    text: word,
                    source: sourceLanguage,
                    target: targetLanguage
                ).trimmingCharacters(in: .whitespacesAndNewlines)

                return translated.isEmpty ? .empty : .ready(translated, isFallback: false)
            } catch TranslationError.timeout {
                return .failed("Translation timeout. Please try again.")
            } catch {
                return .failed("Translation failed: \(error.localizedDescription)")
            }
        } else {
            return .failed("Translation requires macOS 15")
        }
    }

    private func applyPrimaryTranslationState(
        _ state: OverlayPrimaryTranslationState,
        lookupID: UUID,
        anchor: CGPoint
    ) {
        var updatedContent: OverlayContent?
        updateOverlayContent(for: lookupID, anchor: anchor) { content in
            switch state {
            case .ready:
                content.primaryTranslationState = state
            case .loading:
                content.primaryTranslationState = .loading
            case .empty, .failed:
                content.primaryTranslationState = Self.primaryTranslationStateAfterPrimaryTranslationUpdate(
                    incomingState: state,
                    currentState: content.primaryTranslationState,
                    dictionarySections: content.dictionarySections
                )
            }
            updatedContent = content
        }

        if updatedContent != nil {
            if case .ready = state {
                lookupPerformanceContext(for: lookupID)?.mark(.translationFirstReady)
            }
        }
    }

    nonisolated static func primaryTranslationStateAfterPrimaryTranslationUpdate(
        incomingState: OverlayPrimaryTranslationState,
        currentState: OverlayPrimaryTranslationState,
        dictionarySections: [OverlayDictionarySection]
    ) -> OverlayPrimaryTranslationState {
        switch incomingState {
        case .ready, .loading:
            return incomingState
        case .empty, .failed:
            if case .ready(_, let isFallback) = currentState, isFallback {
                return currentState
            }
            return fallbackPrimaryTranslationState(from: dictionarySections) ?? incomingState
        }
    }

    func showWordContext() {
        guard !selectedTextReplacementCoordinator.isBusy, case .result(let word) = overlayState else { return }
        guard let context = word.readingContext else {
            beginManualParagraphRegionSelection(restoresOverlayOnCancel: true)
            return
        }
        guard word.canViewContext else { return }
        if let rect = context.sourceRect { setParagraphSourceRegion(rect, selectionMode: .manualRegion) }
        presentWordContext(word.readingSnapshot, text: context.text) { [weak self] previous in
            guard let self, self.permissions.status.screenRecording, let rect = previous.wordRect,
                  let capture = await self.captureService.captureContext(around: rect),
                  !Task.isCancelled else { return nil }
            do {
                return try await self.ocrService.recognizeWordContext(
                    in: capture.image,
                    captureRect: capture.region.rect,
                    language: word.sourceLanguageIdentifier ?? self.settings.sourceLanguage,
                    word: word.word,
                    previous: previous
                )
            } catch is CancellationError {
                return nil
            } catch {
                Logger(subsystem: Bundle.main.bundleIdentifier ?? "SnapTraTranslator", category: "OCR")
                    .error("Context recognition failed; keeping the original excerpt (code=\((error as NSError).code))")
                return nil
            }
        }
    }

    func presentWordContext(
        _ word: OverlayContent,
        text: String,
        expand: ((WordReadingContext) async -> WordReadingContext?)? = nil
    ) {
        stopMouseTracking()
        cancelActiveLookupWork()
        clearSelectedTextReplacementSession()
        isTapKeptOverlayPresented = false
        isHotkeyActive = false
        activeLookupMode = .ocrSentence
        isParagraphOverlayPinned = true
        armPersistentOverlayApplicationMonitoring()
        let pair = resolveParagraphLanguagePair(for: text)
        var content = ParagraphOverlayContent(
            originalText: text, translationState: .loading, showsNativeTranslation: false,
            sourceLanguageIdentifier: pair.sourceIdentifier, selectedTargetLanguageIdentifier: pair.targetIdentifier
        )
        content.contextWord = word
        if let context = word.readingContext, context.text == text {
            content.readingContext = context
        } else if let reviewed = WordReadingContext.reviewed(
            word: word.word, text: text, previous: word.readingContext, sourceRect: activeParagraphRect
        ) {
            content.readingContext = reviewed
            // Returning from a reselected region should retain the corrected excerpt on the word card.
            if activeParagraphRect != nil { content.contextWord?.readingContext = reviewed }
        }
        content.showsOriginalForReview = true
        overlayWindowController.hideWindowOnly()
        guard let expand, let context = content.readingContext, context.needsExpansion else {
            overlayState = .paragraphResult(content)
            submitParagraphOriginalText()
            return
        }

        // Only an explicit request from the word card can broaden the capture.
        // Manual selections and edits must remain exactly as the user reviewed them.
        let lookupID = UUID()
        activeLookupID = lookupID
        content.isExpandingContext = true
        updateOverlay(state: .paragraphResult(content), anchor: overlayAnchor)
        lookupTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let expanded = await expand(context)
            guard let self, !Task.isCancelled, self.activeLookupID == lookupID,
                  case .paragraphResult(var preview) = self.overlayState, preview.isExpandingContext else { return }
            if let expanded {
                preview.originalText = expanded.text
                preview.readingContext = expanded
                preview.contextWord?.readingContext = expanded
                let pair = self.resolveParagraphLanguagePair(for: expanded.text)
                preview.sourceLanguageIdentifier = pair.sourceIdentifier
                preview.selectedTargetLanguageIdentifier = pair.targetIdentifier
                if let rect = expanded.sourceRect {
                    self.setParagraphSourceRegion(rect, selectionMode: .manualRegion)
                }
            }
            preview.isExpandingContext = false
            self.overlayState = .paragraphResult(preview)
            self.submitParagraphOriginalText()
        }
    }

    func returnToWord() {
        guard case .paragraphResult(let content) = overlayState, var word = content.contextWord else { return }
        cancelActiveLookupWork()
        clearParagraphSourceRegion()
        isParagraphOverlayPinned = false
        activeLookupMode = .word
        activeLookupID = UUID()
        if word.lookupID != nil { word.lookupID = activeLookupID }
        overlayWindowController.hideWindowOnly()
        startMouseTracking()
        keepOverlayAfterTap()
        updateOverlay(state: .result(word), anchor: overlayAnchor)
    }

    func toggleOriginalReview() {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        updateParagraphOverlayContentIgnoringLookup(anchor: overlayAnchor) { content in
            content.showsOriginalForReview.toggle()
        }
    }

    func editReviewedOriginal() {
        guard !selectedTextReplacementCoordinator.isBusy, case .paragraphResult(let content) = overlayState,
              !content.isExpandingContext else { return }
        stopMouseTracking()
        isTapKeptOverlayPresented = false
        isParagraphOverlayPinned = true
        isHotkeyActive = false
        armPersistentOverlayApplicationMonitoring()
        invalidateSelectedTextReplacement()
        overlayWindowController.setInteractive(true)
        syncOverlayDismissalMonitoring()
        refreshParagraphOverlayLayoutImmediately()
    }

    func translateParagraphOriginal(to targetIdentifier: String) {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        guard case .paragraphResult(let content) = overlayState, !content.isExpandingContext,
              !content.isEditingContext,
              content.selectedTargetLanguageIdentifier != targetIdentifier,
              let sourceIdentifier = content.sourceLanguageIdentifier,
              let originalText = content.originalText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !originalText.isEmpty else {
            return
        }

        let languagePair = LookupLanguagePair.fixed(
            sourceIdentifier: sourceIdentifier,
            targetIdentifier: content.selectedTargetLanguageIdentifier ?? settings.targetLanguage
        ).directionalPair(targeting: targetIdentifier)

        translateCurrentParagraphOriginal(
            originalText: originalText,
            ocrStructure: content.ocrStructure,
            languagePair: languagePair,
            selectedTargetLanguageIdentifier: targetIdentifier
        )
    }

    func updateParagraphOriginalText(_ text: String) {
        guard !selectedTextReplacementCoordinator.isBusy, case .paragraphResult(let previous) = overlayState,
              !previous.isExpandingContext,
              previous.originalText != text else { return }
        // A submitted word may still be waiting for its task to publish the first result.
        if lookupTask != nil || !previous.isEditingUntranslatedText {
            cancelActiveLookupWork()
        }
        clearSelectedTextReplacementSession()
        updateParagraphOverlayContentIgnoringLookup(anchor: overlayAnchor) { content in
            content.originalText = text
            content.isManualInputFallback = true
            content.translationState = .failed("")
            content.showsNativeTranslation = false
            content.isRetranslating = false
            content.primarySourceType = nil
            content.serviceResults = []
            content.sourceLanguageIdentifier = nil
            content.selectedTargetLanguageIdentifier = nil
            content.languageOptions = []
        }
    }

    @discardableResult
    func pasteClipboardIntoParagraphTextEntry() -> Bool {
        guard !selectedTextReplacementCoordinator.isBusy,
              case .paragraphResult(let content) = overlayState,
              content.isManualTextEntry else {
            return false
        }
        guard let clipboardText = NSPasteboard.general.string(forType: .string) else {
            NSSound.beep()
            return false
        }

        let normalizedText = clipboardText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedText.isEmpty else {
            NSSound.beep()
            return false
        }

        updateParagraphOriginalText(normalizedText)
        return true
    }

    func invalidateSelectedTextReplacement() {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        if case .paragraphResult(var content) = overlayState {
            content.isManualInputFallback = true
            overlayState = .paragraphResult(content)
        }
        clearSelectedTextReplacementSession()
    }

    func showsSelectedTextReplacement(using sourceType: SentenceTranslationSource.SourceType) -> Bool {
        guard selectedTextReplacementSession != nil,
              SelectedTextReplacementPolicy.shouldShowButton(
                supportsChannel: supportsSelectedTextTranslation,
                isSelectedTextResult: activeLookupMode == .selectedTextSentence,
                isTranslationComplete: true
              ),
              case .paragraphResult(let content) = overlayState,
              !content.isManualInputFallback else {
            return false
        }

        return content.replacementText(for: sourceType) != nil
    }

    var isSelectedTextReplacementConsumed: Bool {
        guard let session = selectedTextReplacementSession else { return false }
        return consumedReplacementSessionIDs.contains(session.id)
    }

    private func isReplacementRequestCurrent(_ request: SelectedTextReplacementRequest) -> Bool {
        supportsSelectedTextTranslation
            && permissions.status.accessibility
            && activeLookupMode == .selectedTextSentence
            && selectedTextReplacementSession?.id == request.session.id
            && activeLookupID == request.lookupID
            && !consumedReplacementSessionIDs.contains(request.session.id)
            && {
                guard case .paragraphResult(let content) = overlayState else { return false }
                return content.replacementText(for: request.sourceType) == request.translatedText
            }()
    }

    func replaceSelectedText(using sourceType: SentenceTranslationSource.SourceType) {
        guard !selectedTextReplacementCoordinator.isBusy,
              !isSelectedTextReplacementConsumed,
              showsSelectedTextReplacement(using: sourceType),
              case .paragraphResult(let content) = overlayState else {
            return
        }

        guard permissions.status.accessibility else {
            selectedTextReplacementFeedback = L(SelectedTextReplacementFailure.accessibilityRequired.localizationKey)
            return
        }
        guard let session = selectedTextReplacementSession else {
            selectedTextReplacementFeedback = L(SelectedTextReplacementFailure.targetUnavailable.localizationKey)
            return
        }

        guard let translatedText = content.replacementText(for: sourceType),
              let lookupID = activeLookupID else { return }
        let request = SelectedTextReplacementRequest(
            operationID: UUID(),
            session: session,
            lookupID: lookupID,
            sourceType: sourceType,
            translatedText: translatedText
        )
        guard selectedTextReplacementCoordinator.submitImmediately(request) else { return }
        selectedTextReplacementFeedback = nil
        syncOverlayDismissalMonitoring()
        isHotkeyActive = false
        stopMouseTracking()
    }

    private func finishSelectedTextReplacement(
        _ request: SelectedTextReplacementRequest,
        result: Result<SelectedTextReplacementOutcome, Error>
    ) {
        guard selectedTextReplacementSession?.id == request.session.id,
              activeLookupID == request.lookupID else {
            Task {
                await selectedTextService.releaseReplacementContext(request.session.contextID)
            }
            return
        }

        switch result {
        case .success(.pasteDispatched):
            // The destination accepted the paste event, but we cannot verify its contents.
            // Retire the write capability and keep the text available for manual copying.
            isHotkeyActive = false
            stopMouseTracking()
            finishSelectedTextReplacementSession(request.session)
            Task { await selectedTextService.releaseReplacementContext(request.session.contextID) }
            selectedTextReplacementFeedback = L("Paste sent. Check the selection in the original app before copying again.")
            keepOverlayAfterTap()
            showSelectedTextReplacementFeedback(for: request)
        case .success(.verified):
            consumedReplacementSessionIDs.insert(request.session.id)
            cancelActiveLookupWork()
            finishSelectedTextReplacementSession(request.session)
            Task {
                await selectedTextService.releaseReplacementContext(request.session.contextID)
            }
            hideOverlay()
        case .failure(let failure as SelectedTextReplacementFailure):
            guard selectedTextReplacementSession?.id == request.session.id,
                  activeLookupID == request.lookupID else { return }
            let frontmostProcessIdentifier = NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard frontmostProcessIdentifier == request.session.sourceProcessIdentifier
                    || frontmostProcessIdentifier == ProcessInfo.processInfo.processIdentifier else {
                clearSelectedTextReplacementSession()
                hideOverlay()
                Task {
                    await selectedTextService.releaseReplacementContext(request.session.contextID)
                }
                return
            }
            isHotkeyActive = false
            stopMouseTracking()
            selectedTextReplacementFeedback = L(failure.localizationKey)
            if failure == .sourceChanged || failure == .selectionChanged || failure == .targetUnavailable {
                finishSelectedTextReplacementSession(request.session, clearFeedback: false)
                Task {
                    await selectedTextService.releaseReplacementContext(request.session.contextID)
                }
            }
            keepOverlayAfterTap()
            showSelectedTextReplacementFeedback(for: request)
        case .failure(is CancellationError):
            break
        case .failure:
            guard selectedTextReplacementSession?.id == request.session.id,
                  activeLookupID == request.lookupID else { return }
            isHotkeyActive = false
            stopMouseTracking()
            keepOverlayAfterTap()
            selectedTextReplacementFeedback = L("Unable to send the replacement.")
            showSelectedTextReplacementFeedback(for: request)
        }
    }

    private func replaceSelectedTextReplacementSession(for snapshot: SelectedTextSnapshot) {
        clearSelectedTextReplacementSession()
        guard supportsSelectedTextTranslation,
              let processIdentifier = snapshot.sourceProcessIdentifier,
              let application = NSRunningApplication(processIdentifier: processIdentifier) else {
            return
        }

        selectedTextReplacementSession = SelectedTextReplacementSession(
            id: UUID(),
            contextID: snapshot.replacementContextID,
            sourceProcessIdentifier: processIdentifier,
            sourceApplicationName: application.localizedName ?? snapshot.sourceAppIdentifier ?? "",
            rawText: snapshot.rawText
        )
    }

    private func finishSelectedTextReplacementSession(
        _ session: SelectedTextReplacementSession,
        clearFeedback: Bool = true
    ) {
        guard selectedTextReplacementSession?.id == session.id else { return }
        selectedTextReplacementSession = nil
        if clearFeedback {
            selectedTextReplacementFeedback = nil
        }
        consumedReplacementSessionIDs.remove(session.id)
    }

    private func clearSelectedTextReplacementSession(clearFeedback: Bool = true) {
        let previousSession = selectedTextReplacementSession
        let operationOwnsSession = previousSession.map {
            selectedTextReplacementCoordinator.ownsContext(for: $0.id)
        } ?? false
        if operationOwnsSession,
           selectedTextReplacementCoordinator.activeRequest?.lookupID == activeLookupID {
            cancelActiveLookupWork()
        }
        selectedTextReplacementSession = nil
        if clearFeedback {
            selectedTextReplacementFeedback = nil
        }
        selectedTextReplacementCoordinator.cancel()
        if let previousSession, !operationOwnsSession {
            consumedReplacementSessionIDs.remove(previousSession.id)
            Task {
                await selectedTextService.releaseReplacementContext(previousSession.contextID)
            }
        }
    }

    private func showSelectedTextReplacementFeedback(for request: SelectedTextReplacementRequest) {
        guard activeLookupID == request.lookupID,
              case .paragraphResult = overlayState else { return }
        cancelPendingOverlayLayoutRefresh()
        overlayWindowController.show(at: overlayAnchor, makeKey: false)
        overlayWindowController.setInteractive(true, requestsKeyboardFocus: false)
    }

    func submitParagraphOriginalText() {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        guard case .paragraphResult(let content) = overlayState, !content.isExpandingContext,
              let originalText = content.originalText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !originalText.isEmpty else {
            return
        }

        let languagePair: LookupLanguagePair
        if let sourceIdentifier = content.manualWord?.sourceLanguageIdentifier ?? content.sourceLanguageIdentifier,
           let targetIdentifier = content.manualWord?.targetLanguageIdentifier ?? content.selectedTargetLanguageIdentifier {
            languagePair = LookupLanguagePair.fixed(
                sourceIdentifier: sourceIdentifier,
                targetIdentifier: targetIdentifier
            )
        } else {
            languagePair = resolveParagraphLanguagePair(for: originalText)
        }

        if content.entryReason != nil, content.contextWord == nil,
           content.manualWord != nil || OCRService.isSingleWord(originalText, language: languagePair.sourceIdentifier) {
            cancelActiveLookupWork(outcome: .superseded)
            let lookupID = UUID()
            activeLookupID = lookupID
            activeLookupMode = .ocrSentence
            let anchor = overlayAnchor
            lookupTask = Task { [weak self] in
                await self?.performWordLookup(
                    word: originalText,
                    languagePair: languagePair,
                    lookupID: lookupID,
                    anchor: anchor
                )
            }
            return
        }

        translateCurrentParagraphOriginal(
            originalText: originalText,
            ocrStructure: content.ocrStructure,
            languagePair: languagePair,
            selectedTargetLanguageIdentifier: languagePair.targetIdentifier
        )
    }

    private func translateCurrentParagraphOriginal(
        originalText: String,
        ocrStructure: ParagraphTextStructure?,
        languagePair: LookupLanguagePair,
        selectedTargetLanguageIdentifier: String
    ) {
        guard !selectedTextReplacementCoordinator.isBusy, case .paragraphResult = overlayState else { return }
        let originalText = originalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !originalText.isEmpty else { return }

        dismissParagraphWord()
        lookupTask?.cancel()
        cancelSentenceTranslationTasks()
        selectedTextReplacementCoordinator.cancel()
        selectedTextReplacementFeedback = nil
        let lookupID = UUID()
        activeLookupID = lookupID
        let anchor = overlayAnchor
        let sources = settings.initialSentenceTranslationSources
        let destinations = sources.filter { !$0.isNative }.map { settings.sentenceDestination($0.type) }
        updateParagraphOverlayContentIgnoringLookup(anchor: anchor) { content in
            content.originalText = originalText
            if let word = content.contextWord {
                if content.isManualInputFallback && content.readingContext == nil {
                    content.readingContext = WordReadingContext.reviewed(
                        word: word.word, text: originalText, previous: word.readingContext, sourceRect: activeParagraphRect
                    )
                }
                content.isManualInputFallback = false
                content.showsOriginalForReview = true
            }
            content.primarySourceType = nil
            content.translationState = initialTranslationState(for: sources)
            content.showsNativeTranslation = sources.contains(where: \.isNative)
            content.isRetranslating = content.showsNativeTranslation
            content.serviceResults = sources.filter { !$0.isNative }.map { makeServiceTranslationResult(for: $0) }
            content.ocrStructure = ocrStructure
            content.isManualTextEntry = false
            content.manualWord = nil
            content.sourceLanguageIdentifier = languagePair.sourceIdentifier
            content.selectedTargetLanguageIdentifier = selectedTargetLanguageIdentifier
            content.languageOptions = paragraphLanguageOptions(for: languagePair)
        }

        paragraphTranslationTask = Task { [weak self] in
            await self?.performSentenceTranslations(
                originalText: originalText,
                ocrStructure: ocrStructure,
                languagePair: languagePair,
                sources: sources,
                lookupID: lookupID,
                anchor: anchor,
                expectedDestinations: destinations
            )
        }
    }

    private func initialTranslationState(for sources: [SentenceTranslationSource]) -> TranslationResultState {
        guard sources.isEmpty else { return .loading }
        if #unavailable(macOS 15.0), settings.localQueriesOnly {
            return .failed(L("Translation requires macOS 15"))
        }
        return .failed(settings.localQueriesOnly
            ? L("No on-device translation service is enabled. Check System Translation in Settings > Service > Sentence.")
            : L("Enable a translation service in Settings > Service > Sentence."))
    }

    func selectPrimarySentenceTranslation(_ type: SentenceTranslationSource.SourceType) {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        updateParagraphOverlayContentIgnoringLookup(anchor: overlayAnchor) { content in
            content.selectPrimaryTranslation(type)
        }
    }

    @discardableResult
    func requestSentenceComparison(
        _ source: SentenceTranslationSource,
        destination: String,
        lookupID: UUID
    ) -> Bool {
        guard activeLookupID == lookupID, !selectedTextReplacementCoordinator.isBusy,
              case .paragraphResult(let content) = overlayState, content.canRequestComparison,
              let originalText = content.originalText,
              let sourceLanguage = content.sourceLanguageIdentifier,
              let targetLanguage = content.selectedTargetLanguageIdentifier,
              source.isEnabled, settings.availableSentenceSources.contains(source),
              settings.sentenceDestination(source.type) == destination else { return false }

        // A retry only resends the failed service. Expanding, copying and switching never send text.
        if let existing = content.requestedResults.first(where: { $0.sourceType == source.type }),
           !existing.hasFailed { return false }
        let anchor = overlayAnchor
        updateParagraphOverlayContent(for: lookupID, anchor: anchor) { content in
            if source.isNative {
                content.showsNativeTranslation = true
                content.translationState = .loading
            } else {
                content.serviceResults.removeAll { $0.sourceType == source.type }
                content.serviceResults.append(makeServiceTranslationResult(for: source))
            }
        }
        let pair = LookupLanguagePair.fixed(sourceIdentifier: sourceLanguage, targetIdentifier: targetLanguage)
        comparisonTasks[source.type]?.cancel()
        comparisonTasks[source.type] = Task { [weak self] in
            await self?.performSentenceTranslations(
                originalText: originalText,
                ocrStructure: content.ocrStructure,
                languagePair: pair,
                sources: [source],
                lookupID: lookupID,
                anchor: anchor,
                expectedDestinations: [destination]
            )
        }
        return true
    }

    private func makeSentenceContent(
        originalText: String,
        ocrStructure: ParagraphTextStructure? = nil,
        languagePair: LookupLanguagePair,
        sources: [SentenceTranslationSource]
    ) -> ParagraphOverlayContent {
        ParagraphOverlayContent(
            originalText: originalText,
            ocrStructure: ocrStructure,
            translationState: initialTranslationState(for: sources),
            showsNativeTranslation: sources.contains(where: \.isNative),
            serviceResults: sources.filter { !$0.isNative }.map { makeServiceTranslationResult(for: $0) },
            languageOptions: paragraphLanguageOptions(for: languagePair),
            sourceLanguageIdentifier: languagePair.sourceIdentifier,
            selectedTargetLanguageIdentifier: languagePair.targetIdentifier
        )
    }

    private func performSentenceTranslations(
        originalText: String,
        ocrStructure: ParagraphTextStructure? = nil,
        languagePair: LookupLanguagePair,
        sources: [SentenceTranslationSource],
        lookupID: UUID,
        anchor: CGPoint,
        expectedDestinations: [String] = []
    ) async {
        guard !sources.isEmpty, !Task.isCancelled, activeLookupID == lookupID else { return }
        let text = ocrStructure?.renderedText ?? originalText
        async let thirdPartyTranslations: Void = performThirdPartySentenceTranslations(
            text: text,
            llmText: ocrStructure?.linePreservingText,
            sourceLanguage: languagePair.sourceIdentifier,
            targetLanguage: languagePair.targetIdentifier,
            enabledServices: SentenceTranslationServiceSelection.enabledThirdPartyServices(in: sources),
            lookupID: lookupID,
            anchor: anchor,
            expectedDestinations: expectedDestinations
        )
        if SentenceTranslationServiceSelection.isNativeTranslationEnabled(in: sources) {
            let state = await loadSentenceTranslationState(
                text: text,
                ocrStructure: ocrStructure,
                languagePair: languagePair,
                sourceLanguage: languagePair.sourceLanguage,
                targetLanguage: languagePair.targetLanguage,
                translationBridge: translationBridge
            )
            updateSentenceServiceTranslationResult(
                sourceType: .native,
                state: state,
                duration: nil,
                isComplete: true,
                lookupID: lookupID,
                anchor: anchor
            )
        }
        await thirdPartyTranslations
    }

    private func makeServiceTranslationResult(for source: SentenceTranslationSource) -> ServiceTranslationResult {
        let modelName = source.type.isLLMProvider
            ? settings.llmProviderConfiguration(for: source.type).model
            : nil
        return ServiceTranslationResult(
            sourceType: source.type,
            modelName: modelName,
            state: .loading
        )
    }

    private func performThirdPartySentenceTranslations(
        text: String,
        llmText: String? = nil,
        sourceLanguage: String,
        targetLanguage: String,
        enabledServices: [SentenceTranslationSource],
        lookupID: UUID,
        anchor: CGPoint,
        expectedDestinations: [String]
    ) async {
        guard !enabledServices.isEmpty, !Task.isCancelled, activeLookupID == lookupID else { return }

        await withTaskGroup(of: (SentenceTranslationSource.SourceType, TranslationResultState, TimeInterval).self) { group in
            for service in enabledServices {
                guard settings.availableSentenceSources.contains(service),
                      expectedDestinations.isEmpty || expectedDestinations.contains(settings.sentenceDestination(service.type)) else {
                    updateSentenceServiceTranslationResult(
                        sourceType: service.type,
                        state: .failed(L("Translation settings changed. Please try again.")),
                        duration: nil,
                        isComplete: true,
                        lookupID: lookupID,
                        anchor: anchor
                    )
                    continue
                }
                let isLLMProvider = service.type.isLLMProvider
                let llmConfiguration = isLLMProvider
                    ? settings.llmProviderConfiguration(for: service.type)
                    : nil
                let translationInput = service.type.translationInput(
                    structuredText: text,
                    linePreservingText: llmText ?? text
                )
                group.addTask {
                    let start = Date()
                    do {
                        try Task.checkCancellation()
                        let result: String?
                        if isLLMProvider {
                            result = try await self.sentenceTranslationService.translateStreaming(
                                text: translationInput,
                                provider: service.type,
                                sourceLanguage: sourceLanguage,
                                targetLanguage: targetLanguage,
                                llmConfiguration: llmConfiguration,
                                onPartialResult: { partialText in
                                    guard !partialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                                    await self.updateSentenceServiceTranslationResult(
                                        sourceType: service.type,
                                        state: .ready(partialText),
                                        duration: nil,
                                        isComplete: false,
                                        lookupID: lookupID,
                                        anchor: anchor
                                    )
                                }
                            )
                        } else {
                            result = try await self.sentenceTranslationService.translate(
                                text: translationInput,
                                provider: service.type,
                                sourceLanguage: sourceLanguage,
                                targetLanguage: targetLanguage,
                                llmConfiguration: llmConfiguration
                            )
                        }

                        if let translation = result, !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            return (service.type, .ready(translation), Date().timeIntervalSince(start))
                        } else {
                            return (
                                service.type,
                                .failed(String(localized: "No translation result")),
                                Date().timeIntervalSince(start)
                            )
                        }
                    } catch {
                        let message = "\(String(localized: "Translation failed")): \(error.localizedDescription)"
                        return (service.type, .failed(message), Date().timeIntervalSince(start))
                    }
                }
            }

            for await (sourceType, state, duration) in group {
                guard !Task.isCancelled, self.activeLookupID == lookupID else { return }

                self.updateSentenceServiceTranslationResult(
                    sourceType: sourceType,
                    state: state,
                    duration: duration,
                    isComplete: true,
                    lookupID: lookupID,
                    anchor: anchor
                )
            }
        }
    }

    private func updateSentenceServiceTranslationResult(
        sourceType: SentenceTranslationSource.SourceType,
        state: TranslationResultState,
        duration: TimeInterval?,
        isComplete: Bool,
        lookupID: UUID,
        anchor: CGPoint
    ) {
        guard !Task.isCancelled, activeLookupID == lookupID else { return }

        updateParagraphOverlayContent(for: lookupID, anchor: anchor) { content in
            content.applyTranslationResult(state, from: sourceType, isComplete: isComplete, duration: duration)
        }
    }

    private var usesImageSentenceTranslation: Bool {
        settings.sentenceTranslationPresentationMode == .imageTranslation
    }

    func performImageSentenceTranslation(
        image: CGImage,
        captureRect: CGRect,
        selection: RecognizedParagraph? = nil,
        lookupID: UUID
    ) async {
        guard !Task.isCancelled, activeLookupID == lookupID, usesImageSentenceTranslation else { return }
        let source = settings.imageTranslationSource
        guard let region = ImageTranslationRegion(
            image: image, captureRect: captureRect, selection: selection?.boundingBox,
            padding: source.provider == .local ? 4 : 0
        ) else {
            showImageTranslationError(L("Image translation failed"))
            return
        }
        showInPlaceImageTranslation(state: .loading, rect: region.screenRect)
        guard source.isEnabled else {
            showImageTranslationError(L("Enable an image translation service in Settings > Service > Sentence"))
            return
        }
        if settings.localQueriesOnly && (source.provider != .local || settings.localImageTranslationEngine != .native) {
            if #available(macOS 15, *) {
                showImageTranslationError(L("Choose Apple Translation for on-device image translation."))
            } else {
                showImageTranslationError(L("Translation requires macOS 15"))
            }
            return
        }
        let pair: LookupLanguagePair
        let payload: PendingImageTranslation.Payload
        switch source.provider {
        case .baidu:
            let representation = NSBitmapImageRep(cgImage: region.image)
            guard let data = representation.representation(using: .png, properties: [:]) else {
                showImageTranslationError(L("Image translation failed"))
                return
            }
            if let selection {
                pair = resolveParagraphLanguagePair(for: selection.text)
            } else {
                pair = await resolveManualImageTranslationLanguagePair(from: region.image)
            }
            payload = .image(data, settings.imageTranslationProviderConfiguration(for: .baidu))

        case .local:
            guard let service = settings.localImageTextService else {
                showImageTranslationError(L("Choose an enabled service for Local image rendering in Settings > Service > Sentence."))
                return
            }
            let lines: [RecognizedTextLine]
            if let selection {
                lines = selection.lines
            } else {
                do {
                    lines = try await ocrService.recognizeImageTranslationLines(
                        in: region.image, language: settings.sourceLanguage
                    )
                } catch {
                    guard !Task.isCancelled, activeLookupID == lookupID else { return }
                    let failure = OCRRecognitionFailure(error)
                    let nsError = error as NSError
                    Self.ocrLogger.error(
                        "Image region OCR failed reason=\(failure.diagnosticReason, privacy: .public) domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public)"
                    )
                    showImageTranslationError(failure.message)
                    return
                }
            }
            guard !Task.isCancelled, activeLookupID == lookupID else { return }
            guard source == settings.imageTranslationSource, service == settings.localImageTextService,
                  usesImageSentenceTranslation else {
                showImageTranslationError(L("Settings changed. Select the area again."))
                return
            }
            let plan = LocalImageTranslation(region: region, lines: lines)
            guard !plan.texts.isEmpty else {
                showImageTranslationError(lines.isEmpty ? L("No text detected") : L("No translatable text found."))
                return
            }
            pair = resolveParagraphLanguagePair(for: plan.originalText)
            guard !pair.isSameLanguage else {
                showImageTranslationError(L("Choose different source and target languages."))
                return
            }
            if !service.requiresTextConfirmation {
                await translateAndRender(plan, languages: pair, service: service, lookupID: lookupID)
                return
            }
            payload = .text(plan, service)
        }

        guard !Task.isCancelled, activeLookupID == lookupID else { return }
        let pending = PendingImageTranslation(id: lookupID, rect: region.screenRect, languages: pair, payload: payload)
        guard pending.canSend(using: settings, lookupID: activeLookupID) else {
            showImageTranslationError(L("Settings changed. Select the area again."))
            return
        }
        applyInPlaceImageTranslationState(.awaitingConfirmation, lookupID: lookupID)
        var preview = ParagraphOverlayContent(translationState: .failed(""), showsNativeTranslation: false)
        preview.pendingImage = pending
        updateOverlay(state: .paragraphResult(preview), anchor: overlayAnchor)
    }

    private func showImageTranslationError(_ message: String) {
        if let rect = activeInPlaceImageTranslationContent?.sourceRect ?? activeParagraphRect, !rect.isEmpty {
            showInPlaceImageTranslation(state: .failed(message), rect: rect)
            return
        }
        // Before a cursor lookup has a text box, keep the error near the cursor.
        var rect = CGRect(x: overlayAnchor.x - 120, y: overlayAnchor.y - 18, width: 240, height: 36)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(overlayAnchor) }) {
            let visible = screen.visibleFrame
            rect.origin.x = max(visible.minX, min(rect.minX, visible.maxX - rect.width))
            rect.origin.y = max(visible.minY, min(rect.minY, visible.maxY - rect.height))
        }
        showInPlaceImageTranslation(state: .failed(message), rect: rect)
    }

    private func translateAndRender(
        _ plan: LocalImageTranslation,
        languages: LookupLanguagePair,
        service: LocalImageTextService,
        lookupID: UUID
    ) async {
        func isCurrent() -> Bool {
            activeLookupID == lookupID && usesImageSentenceTranslation
                && settings.imageTranslationSource == .init(provider: .local, isEnabled: true)
                && settings.localImageTextService == service
        }
        do {
            let translations: [String]
            if service.provider != .native {
                translations = try await sentenceTranslationService.translateImageBlocks(
                    plan.texts, service: service,
                    sourceLanguage: languages.sourceIdentifier, targetLanguage: languages.targetIdentifier,
                    canSend: isCurrent
                )
            } else {
                guard #available(macOS 15.0, *) else {
                    showImageTranslationError(L("Translation requires macOS 15"))
                    return
                }
                let strategy = settings.appleTranslationStrategy
                let status = await refreshLanguageAvailabilityStatus(for: languages, strategy: strategy)
                guard !Task.isCancelled, activeLookupID == lookupID else { return }
                guard status == .installed else {
                    showImageTranslationError(message(for: status, pair: languages))
                    return
                }
                translations = try await translationBridge.translateBatch(
                    texts: plan.texts, source: languages.sourceLanguage, target: languages.targetLanguage,
                    strategy: strategy
                )
            }
            guard !Task.isCancelled, activeLookupID == lookupID else { return }
            let result = try await plan.applying(translations)
            guard !Task.isCancelled, activeLookupID == lookupID else { return }
            guard isCurrent() else {
                showImageTranslationError(L("Settings changed. Select the area again."))
                return
            }
            switch result {
            case .image(let image):
                applyInPlaceImageTranslationState(.rendered(image.data, text: image.text), lookupID: lookupID)
            case .unchanged:
                showImageTranslationError(L("No translatable text found."))
            case .changedValue:
                showImageTranslationError(L("The translation changed a number, link, username or shortcut. Check the original text."))
            case .text(let text):
                let colors = await plan.fallbackColors()
                guard !Task.isCancelled, isCurrent() else { return }
                applyInPlaceImageTranslationState(.text(text, colors: colors), lookupID: lookupID)
            }
        } catch {
            guard !Task.isCancelled, activeLookupID == lookupID else { return }
            if !isCurrent() {
                showImageTranslationError(L("Settings changed. Select the area again."))
            } else if case TranslationError.timeout = error {
                showImageTranslationError(L("Translation timeout. Please try again."))
            } else {
                showImageTranslationError(L("Image translation failed: %@", error.localizedDescription))
            }
        }
    }

    func confirmImageTranslation(id: UUID) {
        guard !isParagraphRegionInteractionActive, case .paragraphResult(let content) = overlayState,
              let pending = content.pendingImage, pending.id == id, activeLookupID == id else { return }
        overlayState = .idle
        guard pending.canSend(using: settings, lookupID: activeLookupID) else {
            showImageTranslationError(L("Settings changed. Select the area again."))
            return
        }
        showInPlaceImageTranslation(state: .loading, rect: pending.rect)
        lookupTask = Task { [weak self] in await self?.sendImageTranslation(pending) }
    }

    private func sendImageTranslation(_ pending: PendingImageTranslation) async {
        guard !Task.isCancelled, activeLookupID == pending.id else { return }
        guard pending.canSend(using: settings, lookupID: activeLookupID) else {
            showImageTranslationError(L("Settings changed. Select the area again."))
            return
        }
        let lookupID = pending.id
        let languagePair = pending.languages
        switch pending.payload {
        case .text(let plan, let service):
            await translateAndRender(plan, languages: languagePair, service: service, lookupID: lookupID)
        case .image(let data, let configuration):
            await translateBaiduImage(data, configuration: configuration, languages: languagePair, lookupID: lookupID)
        }
    }

    private func translateBaiduImage(
        _ data: Data,
        configuration: ImageTranslationProviderConfiguration,
        languages: LookupLanguagePair,
        lookupID: UUID
    ) async {
        do {
            let result = try await imageTranslationService.translate(
                imageData: data,
                provider: configuration.provider,
                sourceLanguage: languages.sourceIdentifier,
                targetLanguage: languages.targetIdentifier,
                configuration: configuration
            )
            guard !Task.isCancelled, activeLookupID == lookupID else { return }

            guard let pasteImageBase64 = result.pasteImageBase64,
                  let translatedImageData = Self.imageData(fromBase64: pasteImageBase64) else {
                throw SentenceTranslationError.invalidResponse
            }

            applyInPlaceImageTranslationState(
                .rendered(translatedImageData, text: ImageTranslationText(result.translatedText)),
                lookupID: lookupID
            )
        } catch {
            guard !Task.isCancelled, activeLookupID == lookupID else { return }

            let message = "\(String(localized: "Image translation failed")): \(error.localizedDescription)"
            applyInPlaceImageTranslationState(
                .failed(message),
                lookupID: lookupID
            )
        }
    }

    private static func imageData(fromBase64 value: String) -> Data? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let base64Payload: String
        if let commaIndex = trimmed.firstIndex(of: ",") {
            base64Payload = String(trimmed[trimmed.index(after: commaIndex)...])
        } else {
            base64Payload = trimmed
        }

        return Data(base64Encoded: base64Payload, options: .ignoreUnknownCharacters)
    }

    private func resolveManualImageTranslationLanguagePair(from image: CGImage) async -> LookupLanguagePair {
        let configuredPair = configuredLanguagePair()
        guard settings.bidirectionalTranslationEnabled else { return configuredPair }

        do {
            let (_, lines) = try await ocrService.recognizeParagraphsWithRawLines(
                in: image,
                language: settings.sourceLanguage
            )
            let recognizedText = OCRService.recognizedText(from: lines)
            return ImageSentenceTranslationLanguagePairResolver.resolveManualRegionPair(
                recognizedText: recognizedText,
                configuredPair: configuredPair,
                bidirectionalEnabled: settings.bidirectionalTranslationEnabled
            )
        } catch {
            return configuredPair
        }
    }

    private func loadSentenceTranslationState(
        text: String,
        ocrStructure: ParagraphTextStructure? = nil,
        languagePair: LookupLanguagePair,
        sourceLanguage: Locale.Language,
        targetLanguage: Locale.Language,
        translationBridge: TranslationBridge
    ) async -> ParagraphOverlayTranslationState {
        let sourceText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourceText.isEmpty else {
            return .failed("No text selected")
        }

        if languagePair.isSameLanguage {
            return .ready(sourceText)
        }

        if #available(macOS 15.0, *) {
            let strategy = settings.appleTranslationStrategy
            let status = await refreshLanguageAvailabilityStatus(for: languagePair, strategy: strategy)
            guard status == .installed else {
                return .failed(message(for: status, pair: languagePair))
            }

            do {
                // Keep real structural boundaries and restore list markers around translated bodies.
                if let structure = ocrStructure,
                   structure.blocks.count > 1 || structure.blocks.first?.marker != nil {
                    let translatedBlocks = try await translationBridge.translateBatch(
                        texts: structure.translatableTexts,
                        source: sourceLanguage,
                        target: targetLanguage,
                        strategy: strategy
                    )
                    if let rebuilt = structure.applyingTranslations(translatedBlocks),
                       !rebuilt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return .ready(rebuilt)
                    }
                }
                let translatedText = try await translationBridge.translate(
                    text: sourceText,
                    source: sourceLanguage,
                    target: targetLanguage,
                    strategy: strategy
                ).trimmingCharacters(in: .whitespacesAndNewlines)

                return translatedText.isEmpty ? .failed("No translation result") : .ready(translatedText)
            } catch TranslationError.timeout {
                return .failed("Translation timeout. Please try again.")
            } catch {
                return .failed("Translation failed: \(error.localizedDescription)")
            }
        } else {
            return .failed("Translation requires macOS 15")
        }
    }

    private func applyDictionarySectionResult(
        _ result: DictionarySectionResult,
        lookupID: UUID,
        anchor: CGPoint
    ) {
        var updatedContent: OverlayContent?
        updateOverlayContent(for: lookupID, anchor: anchor) { content in
            guard let index = content.dictionarySections.firstIndex(where: { $0.sourceType == result.sourceType }) else {
                return
            }

            content.dictionarySections[index].state = result.state

            if let phonetic = result.phonetic?.trimmingCharacters(in: .whitespacesAndNewlines),
               !phonetic.isEmpty,
               (content.phonetic?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                content.phonetic = phonetic
            }

            content.primaryTranslationState = Self.primaryTranslationStateAfterDictionaryUpdate(
                currentState: content.primaryTranslationState,
                dictionarySections: content.dictionarySections
            )
            updatedContent = content
        }

        if updatedContent != nil {
            if case .ready = result.state {
                lookupPerformanceContext(for: lookupID)?.mark(.dictionaryFirstReady)
            }
        }
    }

    nonisolated static func learningDefinitionText(from content: OverlayContent) -> String? {
        var lines: [String] = []

        if case .ready(let translation, _) = content.primaryTranslationState {
            appendUniqueLine(translation, to: &lines)
        }

        for entry in content.dictionaryEntries {
            for definition in entry.definitions.prefix(3) {
                let meaning = definition.translation ?? definition.meaning
                var line = meaning.trimmingCharacters(in: .whitespacesAndNewlines)
                let partOfSpeech = definition.partOfSpeech.trimmingCharacters(in: .whitespacesAndNewlines)
                if !partOfSpeech.isEmpty, !line.isEmpty {
                    line = "\(partOfSpeech). \(line)"
                }
                appendUniqueLine(line, to: &lines)
            }
        }

        let text = lines.joined(separator: "\n")
        return text.isEmpty ? nil : text
    }

    nonisolated private static func appendUniqueLine(_ line: String, to lines: inout [String]) {
        let normalized = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, !lines.contains(normalized) else { return }
        lines.append(normalized)
    }

    private func updateOverlayContent(
        for lookupID: UUID,
        anchor: CGPoint,
        mutate: (inout OverlayContent) -> Void
    ) {
        guard var content = wordContent(for: lookupID) else { return }
        let previousContent = content
        mutate(&content)
        guard content != previousContent else { return }
        if paragraphWordLookupID == lookupID {
            paragraphWordContent = content
            paragraphWordWindowController.refreshLayoutIfNeeded()
        } else {
            presentWordResult(content, anchor: anchor)
        }
    }

    private func presentWordResult(_ content: OverlayContent, anchor: CGPoint) {
        if activeLookupMode == .ocrSentence, case .paragraphResult(var paragraph) = overlayState,
           paragraph.entryReason != nil {
            paragraph.isManualTextEntry = true
            paragraph.manualWord = content
            updateOverlay(state: .paragraphResult(paragraph), anchor: anchor)
        } else {
            updateOverlay(state: .result(content), anchor: anchor)
        }
    }

    private func wordContent(for lookupID: UUID) -> OverlayContent? {
        if paragraphWordLookupID == lookupID {
            return paragraphWordContent
        }
        guard activeLookupID == lookupID else { return nil }
        return overlayState.wordResult
    }

    nonisolated static func primaryTranslationStateAfterDictionaryUpdate(
        currentState: OverlayPrimaryTranslationState,
        dictionarySections: [OverlayDictionarySection]
    ) -> OverlayPrimaryTranslationState {
        switch currentState {
        case .loading:
            return .loading
        case .ready(_, let isFallback):
            guard isFallback else { return currentState }
            return fallbackPrimaryTranslationState(from: dictionarySections) ?? currentState
        case .empty, .failed:
            return fallbackPrimaryTranslationState(from: dictionarySections) ?? currentState
        }
    }

    nonisolated private static func fallbackPrimaryTranslationState(
        from dictionarySections: [OverlayDictionarySection]
    ) -> OverlayPrimaryTranslationState? {
        for section in dictionarySections {
            guard case .ready(let entry) = section.state,
                  let primaryTranslation = entry.definitions.first?.translation else {
                continue
            }

            let fallback = primaryTranslation.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !fallback.isEmpty else { continue }
            return .ready(fallback, isFallback: true)
        }

        return nil
    }

    private func updateParagraphOverlayContent(
        for lookupID: UUID,
        anchor: CGPoint,
        mutate: (inout ParagraphOverlayContent) -> Void
    ) {
        guard activeLookupID == lookupID,
              case .paragraphResult(var content) = overlayState else {
            return
        }

        let previousContent = content
        mutate(&content)
        guard content != previousContent else { return }
        updateOverlay(state: .paragraphResult(content), anchor: anchor)
    }

    private func updateParagraphOverlayContentIgnoringLookup(
        anchor: CGPoint,
        mutate: (inout ParagraphOverlayContent) -> Void
    ) {
        guard case .paragraphResult(var content) = overlayState else {
            return
        }

        let previousContent = content
        mutate(&content)
        guard content != previousContent else { return }
        updateOverlay(state: .paragraphResult(content), anchor: anchor)
    }

    func updateOverlay(state: OverlayState, anchor: CGPoint? = nil) {
        guard isHotkeyActive
                || isParagraphOverlayPinned
                || isParagraphOverlayPresented
                || isTapKeptOverlayPresented
                || !settings.continuousTranslation else { return }

        // Selected-text results may finish after displays move. Keep the current panel anchor.
        if let anchor, activeLookupMode != .selectedTextSentence {
            setOverlayAnchor(anchor)
        }

        let wasWindowVisible = overlayWindowController.isVisible
        let pauseReplacementPresentation = isSelectedTextReplacementPresentationPaused

        switch state {
        case .error(let message):
            sendNotification(title: "SnapTra Translator", body: message)
        case .idle:
            break
        case .paragraphLoading, .paragraphResult:
            if wasWindowVisible, !isParagraphOverlayPresented {
                overlayWindowController.hideWindowOnly()
            }
            publishOverlayStateIfNeeded(state, wasWindowVisible: wasWindowVisible)
            if !pauseReplacementPresentation, !isParagraphRegionInteractionActive {
                if !overlayWindowController.isVisible,
                   settings.sentenceTranslationPresentationMode == .overlayPanel,
                   state.waitsForFirstParagraphOutput(hidesOriginalText: settings.hideOriginalTextInSentenceOverlay) {
                    scheduleParagraphPresentation()
                } else if overlayWindowController.isVisible,
                          case .paragraphResult(let content) = state,
                          content.serviceResults.contains(where: { !$0.isComplete && $0.state.isReady }) {
                    if overlayLayoutRefreshWorkItem == nil {
                        scheduleOverlayLayoutRefresh()
                    }
                } else if overlayWindowController.isVisible {
                    refreshParagraphOverlayLayoutImmediately()
                } else {
                    presentParagraphWindow()
                }
            }
        case .result:
            publishOverlayStateIfNeeded(state, wasWindowVisible: wasWindowVisible)
            guard !isParagraphRegionInteractionActive else { return }
            if overlayWindowController.isVisible {
                scheduleOverlayLayoutRefresh()
            } else {
                showOverlayWindowForActiveLookup(
                    makeKey: isParagraphOverlayPresented && activeLookupMode != .selectedTextSentence
                )
            }
            if activeLookupMode == .ocrSentence
                || isTapKeptOverlayPresented
                || !settings.continuousTranslation {
                overlayWindowController.setInteractive(true)
            }
        default:
            publishOverlayStateIfNeeded(state, wasWindowVisible: wasWindowVisible)
            if overlayWindowController.isVisible {
                scheduleOverlayLayoutRefresh()
            } else {
                showOverlayWindowForActiveLookup(
                    makeKey: isParagraphOverlayPresented && activeLookupMode != .selectedTextSentence
                )
            }
            if activeLookupMode == .ocrSentence {
                overlayWindowController.setInteractive(true)
            }
        }

        syncOverlayDismissalMonitoring()
    }

    private func scheduleParagraphPresentation() {
        guard paragraphPresentationTask == nil else { return }
        paragraphPresentationTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return
            }
            guard let self else { return }
            self.paragraphPresentationTask = nil
            guard self.isParagraphOverlayPresented, !self.isParagraphRegionInteractionActive,
                  !self.isSelectedTextReplacementPresentationPaused,
                  !self.overlayWindowController.isVisible else { return }
            self.presentParagraphWindow()
        }
    }

    private func presentParagraphWindow() {
        cancelPendingParagraphPresentation()
        let requestsFocus = activeLookupMode != .selectedTextSentence && isParagraphOverlayPinned
        showOverlayWindowForActiveLookup(makeKey: requestsFocus)
        overlayWindowController.setInteractive(true, requestsKeyboardFocus: false)
    }

    private func cancelPendingParagraphPresentation() {
        paragraphPresentationTask?.cancel()
        paragraphPresentationTask = nil
    }

    private func publishOverlayStateIfNeeded(
        _ state: OverlayState,
        wasWindowVisible: Bool
    ) {
        let decision = OverlayStatePublicationDecision.make(
            isStateChanged: overlayState != state,
            wasWindowVisible: wasWindowVisible
        )
        if decision.shouldUpdateState {
            overlayState = state
        }

        guard let trace = activeLookupTrace else { return }
        lookupPerformanceReporter.mark(.overlayStatePublished, trace: trace)
        if decision.shouldEndFirstPresentation {
            lookupPerformanceReporter.endFirstPresentation(
                .overlayStatePublished,
                trace: trace,
                outcome: .succeeded
            )
        }
    }

    private func showOverlayWindowForActiveLookup(makeKey: Bool) {
        guard !isSelectedTextReplacementPresentationPaused else { return }
        let trace = activeLookupTrace
        overlayWindowController.show(
            at: overlayAnchor,
            makeKey: makeKey,
            onOrderedFront: { [lookupPerformanceReporter] in
                guard let trace else { return }
                lookupPerformanceReporter.mark(.panelPresentation, trace: trace)
            }
        )
    }

    private var isSelectedTextReplacementPresentationPaused: Bool {
        guard let operation = selectedTextReplacementCoordinator.operation else { return false }
        return selectedTextReplacementSession?.id == operation.request.session.id
            && activeLookupID == operation.request.lookupID
    }

    private func sendNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func bindSettings() {
        settings.$localQueriesOnly
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                if self.selectedTextReplacementCoordinator.isBusy {
                    self.speechService.stopSpeaking()
                    self.cancelSentenceTranslationTasks()
                    self.lookupTask?.cancel()
                } else {
                    self.dismissOverlay()
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(settings.$sentencePopupFontSize, settings.$sentencePopupSize)
            .dropFirst()
            .sink { [weak self] _, _ in
                guard let self, self.isParagraphOverlayPresented else { return }
                self.refreshParagraphOverlayLayoutImmediately()
            }
            .store(in: &cancellables)

        settings.$singleKey
            .sink { [weak self] singleKey in
                guard let self else { return }
                if self.selectedTextReplacementCoordinator.isBusy {
                    self.clearSelectedTextReplacementSession()
                }
                self.hotkeyManager.start(singleKey: singleKey)
                self.hotkeyManager.onTrigger = { [weak self] in self?.handleHotkeyTrigger() }
                self.hotkeyManager.onRelease = { [weak self] in self?.handleHotkeyRelease() }
                self.hotkeyManager.onTapRelease = { [weak self] in self?.handleHotkeyTapRelease() }
                self.hotkeyManager.onDoubleTap = { [weak self] in self?.handleHotkeyDoubleTap() }
                self.hotkeyManager.onPersistentRelease = { [weak self] in self?.handlePersistentSentenceOverlayRelease() }
                self.bindHotkeyModifierObservation()
                self.hotkeyManager.consumeCurrentGesture()
            }
            .store(in: &cancellables)

        settings.$launchAtLogin
            .sink { value in
                LoginItemManager.setEnabled(value)
            }
            .store(in: &cancellables)

        settings.$debugShowOcrRegion
            .sink { [weak self] isEnabled in
                if !isEnabled {
                    self?.debugOverlayWindowController.hide()
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest3(
            settings.$sourceLanguage,
            settings.$targetLanguage,
            settings.$bidirectionalTranslationEnabled
        )
        .sink { [weak self] _, _, _ in
            self?.handleTranslationSettingsChanged()
        }
        .store(in: &cancellables)

        settings.$appleTranslationStrategy
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] strategy in
                guard #available(macOS 26.4, *) else { return }
                Task { @MainActor in
                    guard let self else { return }
                    for pair in self.requiredLanguagePairsForCurrentSettings() {
                        _ = await self.refreshLanguageAvailabilityStatus(for: pair, strategy: strategy)
                    }
                }
            }
            .store(in: &cancellables)

        permissions.$status
            .sink { [weak self] status in
                guard let self else { return }
                if !status.accessibility,
                   self.selectedTextReplacementCoordinator.isBusy {
                    self.clearSelectedTextReplacementSession()
                }
                if status.screenRecording {
                    self.restartHotkey()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.restartHotkey()
            }
            .store(in: &cancellables)

        let workspaceNotifications = NSWorkspace.shared.notificationCenter

        workspaceNotifications.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] notification in
                self?.handleApplicationActivation(notification)
            }
            .store(in: &cancellables)

        workspaceNotifications.publisher(for: NSWorkspace.didTerminateApplicationNotification)
            .sink { [weak self] notification in
                guard let self,
                      let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      self.selectedTextReplacementCoordinator.activeRequest?.session.sourceProcessIdentifier
                        == application.processIdentifier else {
                    return
                }
                self.clearSelectedTextReplacementSession()
                if self.selectedTextReplacementCoordinator.operation != nil {
                    self.overlayWindowController.hideWindowOnly()
                } else {
                    self.hideOverlay()
                }
            }
            .store(in: &cancellables)

        workspaceNotifications.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in
                self?.handleActiveSpaceChange()
            }
            .store(in: &cancellables)

        workspaceNotifications.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [weak self] _ in
                self?.prepareForSystemSleep()
            }
            .store(in: &cancellables)

        workspaceNotifications.publisher(for: NSWorkspace.screensDidSleepNotification)
            .sink { [weak self] _ in
                self?.prepareForSystemSleep()
            }
            .store(in: &cancellables)

        workspaceNotifications.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                self?.scheduleSystemWakeRecovery()
            }
            .store(in: &cancellables)

        workspaceNotifications.publisher(for: NSWorkspace.screensDidWakeNotification)
            .sink { [weak self] _ in
                self?.scheduleSystemWakeRecovery()
            }
            .store(in: &cancellables)

        workspaceNotifications.publisher(for: NSWorkspace.sessionDidResignActiveNotification)
            .sink { [weak self] _ in
                self?.prepareForSystemSleep()
            }
            .store(in: &cancellables)

        workspaceNotifications.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.scheduleSystemWakeRecovery()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                self?.handleScreenConfigurationChange()
            }
            .store(in: &cancellables)
    }

    private func handleActiveSpaceChange() {
        captureService.invalidateCache()

        if selectedTextReplacementCoordinator.isBusy {
            return
        }

        guard isHotkeyActive || isParagraphOverlayPresented || isTapKeptOverlayPresented else {
            return
        }

        // Reassert the all-Spaces panel after Mission Control changes the
        // active Space. The next OCR result will then be ordered in the new
        // Space instead of being treated as already visible elsewhere.
        overlayWindowController.reassertForActiveSpace()
    }

    private func handleApplicationActivation(_ notification: Notification) {
        guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication else {
            return
        }

        if let session = selectedTextReplacementSession,
           application.processIdentifier != ProcessInfo.processInfo.processIdentifier,
           application.processIdentifier != session.sourceProcessIdentifier {
            clearSelectedTextReplacementSession()
        }

        if let request = selectedTextReplacementCoordinator.activeRequest,
           application.processIdentifier != ProcessInfo.processInfo.processIdentifier,
           application.processIdentifier != request.session.sourceProcessIdentifier {
            clearSelectedTextReplacementSession()
        }

        let shouldDismiss = PersistentOverlayApplicationActivationPolicy.shouldDismiss(
            isPersistentOverlayPresented: isPersistentOverlayPresented,
            sourceApplicationProcessIdentifier: persistentOverlaySourceApplicationProcessIdentifier,
            activatedApplicationProcessIdentifier: application.processIdentifier,
            ownApplicationProcessIdentifier: ProcessInfo.processInfo.processIdentifier
        )
        guard shouldDismiss else { return }
        dismissOverlay()
    }

    private func prepareForSystemSleep() {
        cancelSystemWakeRecovery()
        captureService.invalidateCache()
        isHotkeyActive = false
        hotkeyManager.resetState()
        stopMouseTracking()
        cancelActiveLookupWork()
        clearSelectedTextReplacementSession()
        hideOverlay()
        debugOverlayWindowController.hide()
        paragraphHighlightWindowController.hide()
    }

    private func scheduleSystemWakeRecovery() {
        systemWakeRecoveryTask?.cancel()
        systemWakeRecoveryTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(800))
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.systemWakeRecoveryTask = nil
            self.recoverAfterSystemWake()
        }
    }

    private func recoverAfterSystemWake() {
        restartHotkey()
        permissions.refreshStatus()
    }

    private func cancelSystemWakeRecovery() {
        systemWakeRecoveryTask?.cancel()
        systemWakeRecoveryTask = nil
    }

    private func handleScreenConfigurationChange() {
        dismissParagraphWord()
        SelectedTextScreenConfiguration.invalidate()
        captureService.invalidateCache()
        cancelPendingOverlayLayoutRefresh()
        debugOverlayWindowController.hide()
        paragraphHighlightWindowController.hide()

        if activeLookupMode == .selectedTextSentence,
           case .paragraphResult = overlayState {
            debounceWorkItem?.cancel()
            debounceWorkItem = nil
            if selectedTextReplacementCoordinator.isBusy {
                clearSelectedTextReplacementSession()
                if selectedTextReplacementCoordinator.isBusy {
                    overlayWindowController.hideWindowOnly()
                } else if activeLookupMode == .selectedTextSentence {
                    isHotkeyActive = false
                    stopMouseTracking()
                    keepOverlayAfterTap()
                }
                return
            }
            let anchor = NSEvent.mouseLocation
            setOverlayAnchor(anchor)
            lastOcrPosition = anchor
            if isTapKeptOverlayPresented {
                tapKeptOverlayMovementOrigin = anchor
            }
            if overlayWindowController.isVisible {
                overlayWindowController.move(to: anchor)
            }
            return
        }

        let shouldRestartSelectionProbe = isHotkeyActive && activeLookupMode == .word
            && activeSelectedTextProbeRequest?.frontmostApplicationProcessIdentifier != nil
            && activeSelectedTextProbeRequest?.frontmostApplicationProcessIdentifier
                == NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard isHotkeyActive || isParagraphOverlayPresented || isTapKeptOverlayPresented
                || activeInPlaceImageTranslationContent != nil else { return }
        cancelActiveLookupWork()
        hideOverlay()
        if shouldRestartSelectionProbe {
            let mouseLocation = NSEvent.mouseLocation
            setOverlayAnchor(mouseLocation)
            lastOcrPosition = mouseLocation
            startLookup(at: mouseLocation)
        }
    }

    private func restartHotkey() {
        guard !selectedTextReplacementCoordinator.isBusy else { return }
        guard !isHotkeyActive else { return }
        hotkeyManager.start(singleKey: settings.singleKey)
    }

    private func handleTranslationSettingsChanged() {
        let hadImage = activeInPlaceImageTranslationContent != nil
        clearSelectedTextReplacementSession()
        cancelActiveLookupWork()
        lastAvailabilityKey = nil

        if hadImage || overlayState != .idle {
            hideOverlay()
        }

        Task {
            await checkLanguageAvailability()
        }
    }

    private func checkLanguageAvailability(notifyUser: Bool = true) async {
        guard #available(macOS 15.0, *) else { return }
        let pairs = requiredLanguagePairsForCurrentSettings()
        let statusesByKey = await refreshedLanguageAvailabilityStatuses(
            for: pairs,
            retrySupportedStatuses: true
        )

        let key = pairs
            .map { pair in
                let status = statusesByKey[pair.key] ?? .unsupported
                return "\(pair.key)=\(status.rawValue)"
            }
            .joined(separator: "|")

        guard key != lastAvailabilityKey else { return }
        lastAvailabilityKey = key

        guard notifyUser else { return }

        guard let firstUnavailable = pairs.lazy.compactMap({ pair in
            let status = statusesByKey[pair.key] ?? .unsupported
            return status == .installed ? nil : status
        }).first else {
            return
        }

        sendNotification(
            title: L("SnapTra Translator"),
            body: message(for: firstUnavailable)
        )
    }

    private func configuredLanguagePair() -> LookupLanguagePair {
        LookupLanguagePair.fixed(
            sourceIdentifier: settings.sourceLanguage,
            targetIdentifier: settings.targetLanguage
        )
    }

    private func resolveLookupLanguagePair(
        for observedText: String,
        contextText: String? = nil,
        languageHint: String? = nil
    ) -> LookupLanguagePair {
        LookupLanguagePairResolver.resolve(
            configuredPair: configuredLanguagePair(),
            observedText: observedText,
            contextText: contextText,
            languageHint: languageHint,
            bidirectionalEnabled: settings.bidirectionalTranslationEnabled
        )
    }

    private func shouldPerformLookup(for observedText: String) -> Bool {
        LookupLanguagePairResolver.shouldLookup(
            configuredPair: configuredLanguagePair(),
            observedText: observedText,
            bidirectionalEnabled: settings.bidirectionalTranslationEnabled
        )
    }

    private func resolveParagraphLanguagePair(for text: String) -> LookupLanguagePair {
        resolveLookupLanguagePair(for: text)
    }

    private func paragraphLanguageOptions(for pair: LookupLanguagePair) -> [ParagraphTranslationLanguageOption] {
        guard settings.bidirectionalTranslationEnabled, !pair.isSameLanguage else {
            return []
        }

        return [settings.sourceLanguage, settings.targetLanguage].map { identifier in
            ParagraphTranslationLanguageOption(
                identifier: identifier,
                displayName: displayName(forLanguageIdentifier: identifier)
            )
        }
    }

    private func displayName(forLanguageIdentifier identifier: String) -> String {
        AppLanguage(rawValue: identifier)?.displayName
            ?? Locale.current.localizedString(forIdentifier: identifier)
            ?? identifier
    }

    private func dictionarySources(for pair: LookupLanguagePair) -> [DictionarySource] {
        settings.availableDictionarySources.filter { source in
            source.isEnabled && source.type.supportsLookup(
                sourceIdentifier: pair.sourceIdentifier,
                targetIdentifier: pair.targetIdentifier
            )
        }
    }

    func requiredLanguagePairsForCurrentSettings() -> [LookupLanguagePair] {
        let pair = configuredLanguagePair()
        var pairs = [pair]

        if settings.bidirectionalTranslationEnabled, !pair.isSameLanguage {
            pairs.append(pair.reversed())
        }

        var seenKeys = Set<String>()
        return pairs.filter { pair in
            seenKeys.insert(pair.key).inserted
        }
    }

    @available(macOS 15.0, *)
    func refreshLanguageAvailabilityStatus(
        from sourceIdentifier: String,
        to targetIdentifier: String,
        showLoading: Bool = false
    ) async -> LanguageAvailability.Status {
        let pair = LookupLanguagePair.fixed(
            sourceIdentifier: sourceIdentifier,
            targetIdentifier: targetIdentifier
        )
        let status = await refreshLanguageAvailabilityStatus(
            for: pair,
            showLoading: showLoading
        )
        return status.translationStatus
    }

    @available(macOS 15.0, *)
    func refreshLanguageAvailabilityStatusForCurrentSettings(
        retryTransientStatus: Bool = false
    ) async -> LanguageAvailability.Status {
        let pairs = requiredLanguagePairsForCurrentSettings()
        var statusesByKey = await refreshedLanguageAvailabilityStatuses(
            for: pairs,
            retrySupportedStatuses: false
        )

        func firstUnavailableStatus() -> CachedLanguageAvailabilityStatus {
            pairs.lazy
                .map { statusesByKey[$0.key] ?? .unsupported }
                .first { $0 != .installed }
                ?? .installed
        }

        var status = firstUnavailableStatus()

        guard retryTransientStatus, status != .installed else {
            return status.translationStatus
        }

        for delay in startupLanguageAvailabilityRetryDelays {
            try? await Task.sleep(nanoseconds: delay)
            statusesByKey = await refreshedLanguageAvailabilityStatuses(
                for: pairs,
                retrySupportedStatuses: false
            )
            status = firstUnavailableStatus()
            if status == .installed {
                break
            }
        }

        return status.translationStatus
    }

    @available(macOS 15.0, *)
    private func refreshedLanguageAvailabilityStatuses(
        for pairs: [LookupLanguagePair],
        retrySupportedStatuses: Bool
    ) async -> [String: CachedLanguageAvailabilityStatus] {
        var statusesByKey: [String: CachedLanguageAvailabilityStatus] = [:]

        for pair in pairs {
            statusesByKey[pair.key] = await refreshLanguageAvailabilityStatus(for: pair)
        }

        guard retrySupportedStatuses else {
            return statusesByKey
        }

        let supportedPairs = pairs.filter { statusesByKey[$0.key] == .supported }
        guard !supportedPairs.isEmpty else {
            return statusesByKey
        }

        try? await Task.sleep(nanoseconds: 1_000_000_000)

        for pair in supportedPairs {
            statusesByKey[pair.key] = await refreshLanguageAvailabilityStatus(for: pair)
        }

        return statusesByKey
    }

    @available(macOS 15.0, *)
    private func refreshLanguageAvailabilityStatus(
        for pair: LookupLanguagePair,
        strategy: AppleTranslationStrategy = .fast,
        showLoading: Bool = false
    ) async -> CachedLanguageAvailabilityStatus {
        if pair.isSameLanguage { return .installed }

        let systemStatus: LanguageAvailability.Status
        if let manager = languagePackManager {
            if showLoading {
                systemStatus = await manager.checkLanguagePair(
                    from: pair.sourceIdentifier,
                    to: pair.targetIdentifier,
                    strategy: strategy
                )
            } else {
                systemStatus = await manager.checkLanguagePairQuiet(
                    from: pair.sourceIdentifier,
                    to: pair.targetIdentifier,
                    strategy: strategy
                )
            }
        } else {
            let availability = strategy.makeLanguageAvailability()
            systemStatus = await availability.status(from: pair.sourceLanguage, to: pair.targetLanguage)
        }
        return CachedLanguageAvailabilityStatus(systemStatus)
    }

    private func message(for status: CachedLanguageAvailabilityStatus, pair: LookupLanguagePair? = nil) -> String {
        if let pair, status != .installed {
            let source = TranslationLanguages.localizedName(for: pair.sourceIdentifier)
            let target = TranslationLanguages.localizedName(for: pair.targetIdentifier)
            return status == .supported
                ? L("Translation from %@ to %@ requires a language pack.", source, target)
                : L("Translation from %@ to %@ is not supported.", source, target)
        }
        switch status {
        case .installed:
            return ""
        case .supported:
            return L("Language pack required. Please download in System Settings > General > Language & Region > Translation.")
        case .unsupported:
            return L("Translation not supported for this language pair.")
        }
    }

    private func normalizedCursorPoint(_ mouseLocation: CGPoint, in rect: CGRect) -> CGPoint {
        let x = (mouseLocation.x - rect.minX) / rect.width
        let y = (mouseLocation.y - rect.minY) / rect.height
        return CGPoint(x: x, y: y)
    }

    private func screenRect(for normalizedRect: CGRect, in captureRect: CGRect) -> CGRect {
        CGRect(
            x: captureRect.minX + normalizedRect.minX * captureRect.width,
            y: captureRect.minY + normalizedRect.minY * captureRect.height,
            width: normalizedRect.width * captureRect.width,
            height: normalizedRect.height * captureRect.height
        )
    }

    private func showInPlaceImageTranslation(
        state: InPlaceImageTranslationState,
        rect: CGRect
    ) {
        let content = InPlaceImageTranslationContent(state: state, sourceRect: rect)
        guard activeInPlaceImageTranslationContent != content else { return }
        paragraphHighlightWindowController.hide()
        overlayWindowController.hideWindowOnly()
        activeInPlaceImageTranslationContent = content
        // A restored send preview still needs its pending request. All other
        // image states are presented entirely by the in-place window.
        if state != .awaitingConfirmation, overlayState != .idle {
            overlayState = .idle
        }
        inPlaceImageTranslationWindowController.show(content: content)
        syncOverlayDismissalMonitoring()
    }

    private func applyInPlaceImageTranslationState(
        _ state: InPlaceImageTranslationState,
        lookupID: UUID
    ) {
        guard activeLookupID == lookupID, let content = activeInPlaceImageTranslationContent else { return }
        showInPlaceImageTranslation(state: state, rect: content.sourceRect)
    }

    private func handleInPlaceImageRegionInteractionBegan() {
        isParagraphRegionInteractionActive = true
        cancelPendingParagraphPresentation()
        if case .paragraphResult(let content) = overlayState, content.pendingImage != nil {
            overlayWindowController.hideWindowOnly()
        }
        syncOverlayDismissalMonitoring()
    }

    private func handleInPlaceImageRegionInteractionEnded(_ committedRect: CGRect?) {
        isParagraphRegionInteractionActive = false
        if let committedRect, retranslateInPlaceImageRegion(committedRect) {
            return
        }
        if case .paragraphResult(let content) = overlayState, content.pendingImage != nil,
           !overlayWindowController.isVisible {
            presentParagraphWindow()
        }
        syncOverlayDismissalMonitoring()
    }

    @discardableResult
    func retranslateInPlaceImageRegion(_ rect: CGRect) -> Bool {
        guard rect.width > 0, rect.height > 0, !selectedTextReplacementCoordinator.isBusy else { return false }
        isParagraphRegionInteractionActive = false
        activeLookupMode = .ocrSentence
        cancelActiveLookupWork()
        overlayWindowController.hideWindowOnly()

        guard usesImageSentenceTranslation else {
            showInPlaceImageTranslation(state: .failed(L("Settings changed. Select the area again.")), rect: rect)
            return true
        }
        guard permissions.status.screenRecording else {
            showInPlaceImageTranslation(state: .failed(L("Enable Screen Recording")), rect: rect)
            return true
        }

        let lookupID = UUID()
        activeLookupID = lookupID
        setParagraphSourceRegion(rect, selectionMode: .manualRegion)
        if settings.debugShowOcrRegion {
            debugOverlayWindowController.show(at: rect)
        }
        setOverlayAnchor(CGPoint(x: rect.midX, y: rect.minY))
        if overlayState != .idle {
            overlayState = .idle
        }
        showInPlaceImageTranslation(state: .loading, rect: rect)
        lookupTask = Task { [weak self] in
            await self?.performManualParagraphRegionLookup(
                rect: rect,
                lookupID: lookupID,
                imageLookup: true,
                contextWord: nil
            )
        }
        return true
    }

    private func hideInPlaceImageTranslation() {
        if inPlaceImageTranslationWindowController.isDraggingRegion {
            isParagraphRegionInteractionActive = false
        }
        activeInPlaceImageTranslationContent = nil
        inPlaceImageTranslationWindowController.hide()
    }

    private static func lookupDictionarySection(
        word: String,
        source: DictionarySource,
        dictionaryService: DictionaryService,
        sourceIdentifier: String,
        targetIdentifier: String,
        preferEnglish: Bool,
        sourceLanguage: Locale.Language,
        targetLanguage: Locale.Language,
        translationBridge: TranslationBridge
    ) async -> DictionarySectionResult {
        let entry: DictionaryEntry
        do {
            guard let lookedUpEntry = try await dictionaryService.lookupSingle(
                word,
                source: source,
                sourceLanguage: sourceIdentifier,
                targetLanguage: targetIdentifier,
                preferEnglish: preferEnglish
            ) else {
                return DictionarySectionResult(
                    sourceType: source.type,
                    state: .empty,
                    phonetic: nil,
                    fallbackTranslation: nil
                )
            }
            entry = lookedUpEntry
        } catch {
            return DictionarySectionResult(
                sourceType: source.type,
                state: .failed(error.localizedDescription),
                phonetic: nil,
                fallbackTranslation: nil
            )
        }

        let processedEntry: DictionaryEntry?
        if sourceLanguage.minimalIdentifier == targetLanguage.minimalIdentifier {
            processedEntry = processSameLanguageEntry(entry, isEnglish: sourceLanguage.minimalIdentifier == "en")
        } else if entry.isPretranslated {
            processedEntry = entry
        } else if #available(macOS 15.0, *) {
            let translatedDefinitions = await translateDefinitionsInParallel(
                definitions: entry.definitions,
                sourceLanguage: sourceLanguage,
                targetLanguage: targetLanguage,
                translationBridge: translationBridge
            )

            if translatedDefinitions.isEmpty {
                processedEntry = nil
            } else {
                processedEntry = DictionaryEntry(
                    word: entry.word,
                    phonetic: entry.phonetic,
                    definitions: translatedDefinitions,
                    source: entry.source,
                    synonyms: entry.synonyms,
                    isPretranslated: entry.isPretranslated
                )
            }
        } else {
            processedEntry = entry.hasDefinitions ? entry : nil
        }

        guard let processedEntry else {
            return DictionarySectionResult(
                sourceType: source.type,
                state: .empty,
                phonetic: entry.phonetic,
                fallbackTranslation: nil
            )
        }

        return DictionarySectionResult(
            sourceType: source.type,
            state: .ready(processedEntry),
            phonetic: processedEntry.phonetic,
            fallbackTranslation: processedEntry.primaryTranslation
        )
    }

    private static func processSameLanguageEntry(
        _ entry: DictionaryEntry,
        isEnglish: Bool
    ) -> DictionaryEntry? {
        var processedDefinitions = entry.definitions

        if isEnglish && !entry.definitions.isEmpty {
            processedDefinitions = entry.definitions.compactMap { def in
                let trimmedMeaning = def.meaning.trimmingCharacters(in: .whitespacesAndNewlines)
                let hasEnglishContent = trimmedMeaning.range(of: "[a-zA-Z]{3,}", options: .regularExpression) != nil
                guard hasEnglishContent else { return nil }
                return DictionaryEntry.Definition(
                    partOfSpeech: def.partOfSpeech,
                    field: def.field,
                    meaning: def.meaning,
                    translation: trimmedMeaning,
                    examples: def.examples
                )
            }
        }

        guard !processedDefinitions.isEmpty else { return nil }
        return DictionaryEntry(
            word: entry.word,
            phonetic: entry.phonetic,
            definitions: processedDefinitions,
            source: entry.source,
            synonyms: entry.synonyms,
            isPretranslated: entry.isPretranslated
        )
    }

    private static func translateDefinitionsInParallel(
        definitions: [DictionaryEntry.Definition],
        sourceLanguage: Locale.Language,
        targetLanguage: Locale.Language,
        translationBridge: TranslationBridge
    ) async -> [DictionaryEntry.Definition] {
        let targetIsChinese = targetLanguage.minimalIdentifier == "zh"
        let targetIsEnglish = targetLanguage.minimalIdentifier == "en"
        let sourceIsEnglish = sourceLanguage.minimalIdentifier == "en"
        let isSameLanguage = sourceLanguage.minimalIdentifier == targetLanguage.minimalIdentifier

        return await withTaskGroup(of: (Int, DictionaryEntry.Definition?).self) { group in
            for (index, def) in definitions.enumerated() {
                group.addTask { [translationBridge] in
                    let trimmedTranslation = def.translation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let hasDictionaryTranslation = !trimmedTranslation.isEmpty
                    let shouldKeepDictionaryTranslation = targetIsChinese && hasDictionaryTranslation

                    if shouldKeepDictionaryTranslation {
                        return (index, def)
                    }

                    if let englishFastPathTranslation = englishFastPathTranslation(
                        for: def,
                        sourceLanguage: sourceLanguage,
                        targetLanguage: targetLanguage
                    ) {
                        return (index, DictionaryEntry.Definition(
                            partOfSpeech: def.partOfSpeech,
                            field: def.field,
                            meaning: def.meaning,
                            translation: englishFastPathTranslation,
                            examples: def.examples
                        ))
                    }

                    if targetIsEnglish && sourceIsEnglish {
                        return (index, nil)
                    }

                    let translatedText: String
                    if isSameLanguage {
                        translatedText = def.meaning
                    } else if let meaningTranslation = try? await translationBridge.translate(
                        text: def.meaning,
                        source: sourceLanguage,
                        target: targetLanguage
                    ) {
                        translatedText = meaningTranslation
                    } else if hasDictionaryTranslation {
                        translatedText = trimmedTranslation
                    } else if targetIsEnglish && sourceIsEnglish {
                        translatedText = def.meaning
                    } else {
                        return (index, nil)
                    }

                    return (index, DictionaryEntry.Definition(
                        partOfSpeech: def.partOfSpeech,
                        field: def.field,
                        meaning: def.meaning,
                        translation: translatedText,
                        examples: def.examples
                    ))
                }
            }

            var results: [(Int, DictionaryEntry.Definition)] = []
            for await (index, def) in group {
                if let def {
                    results.append((index, def))
                }
            }
            return results.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
    }

    nonisolated static func englishFastPathTranslation(
        for definition: DictionaryEntry.Definition,
        sourceLanguage: Locale.Language,
        targetLanguage: Locale.Language
    ) -> String? {
        guard sourceLanguage.minimalIdentifier == "en",
              targetLanguage.minimalIdentifier == "en" else {
            return nil
        }

        let trimmedMeaning = definition.meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasEnglishContent = trimmedMeaning.range(of: "[a-zA-Z]{3,}", options: .regularExpression) != nil
        return hasEnglishContent ? trimmedMeaning : nil
    }

    private func selectWord(from words: [RecognizedWord], normalizedPoint: CGPoint) -> RecognizedWord? {
        OCRService.selectWord(from: words, normalizedPoint: normalizedPoint)
    }

    private func lookupPerformanceContext(for lookupID: UUID) -> LookupPerformanceContext? {
        guard let trace = activeLookupTrace, trace.lookupID == lookupID else { return nil }
        return LookupPerformanceContext(reporter: lookupPerformanceReporter, trace: trace)
    }

    private func cancelSentenceTranslationTasks() {
        paragraphTranslationTask?.cancel()
        paragraphTranslationTask = nil
        for task in comparisonTasks.values { task.cancel() }
        comparisonTasks.removeAll()
    }

    private func cancelActiveLookupWork(
        outcome: LookupPerformanceOutcome = .cancelled
    ) {
        pendingWordFailure = nil
        if case .paragraphResult(let content) = overlayState, content.pendingImage != nil {
            hideInPlaceImageTranslation()
            overlayState = .idle
            overlayWindowController.hideWindowOnly()
        }
        dismissParagraphWord()
        cancelPendingParagraphPresentation()
        cancelSentenceTranslationTasks()
        if let trace = activeLookupTrace {
            lookupPerformanceReporter.finishLookup(trace, outcome: outcome)
            activeLookupTrace = nil
        }
        lookupTask?.cancel()
        lookupTask = nil
        activeLookupID = nil
        activeSelectedTextProbeRequest = nil
        speechService.stopSpeaking()
        translationBridge.cancelAllPendingRequests()
        cancelPendingOverlayLayoutRefresh()
    }

    private func hideOverlay() {
        pendingWordFailure = nil
        clearSelectedTextReplacementSession()
        activeLookupMode = .word
        isParagraphOverlayPinned = false
        isParagraphRegionInteractionActive = false
        isPersistentSentencePresentationPending = false
        persistentOverlaySourceApplicationProcessIdentifier = nil
        isTapKeptOverlayPresented = false
        tapKeptOverlayMovementOrigin = nil
        stopOverlayEscapeMonitoring()
        cancelPendingParagraphPresentation()
        cancelPendingOverlayLayoutRefresh()
        speechService.stopSpeaking()
        hideInPlaceImageTranslation()
        if overlayState != .idle {
            overlayState = .idle
        }
        clearParagraphSourceRegion()
        overlayWindowController.setInteractive(false)
        overlayWindowController.hide()
    }

    @available(macOS 15.0, *)
    private func ensureTranslationService() {
        guard !translationServiceInitialized else { return }
        translationServiceInitialized = true
        createTranslationServiceWindowIfNeeded()
        warmupTranslationService()
    }

    @available(macOS 15.0, *)
    private func createTranslationServiceWindowIfNeeded() {
        guard TranslationServiceWindowHolder.shared.window == nil else { return }

        let translationView = TranslationBridgeView(bridge: translationBridge)
        let hostingView = NSHostingView(rootView: translationView)
        hostingView.frame = NSRect(x: 0, y: 0, width: 1, height: 1)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.setIsVisible(false)
        CaptureExclusionRegistry.shared.register(window)

        TranslationServiceWindowHolder.shared.window = window
    }

    @available(macOS 15.0, *)
    private func warmupTranslationService() {
        Task { @MainActor in
            let pair = configuredLanguagePair()
            guard !pair.isSameLanguage, await refreshLanguageAvailabilityStatus(for: pair) == .installed else { return }

            _ = try? await translationBridge.translate(
                text: "hello",
                source: pair.sourceLanguage,
                target: pair.targetLanguage,
                timeout: 10.0
            )
        }
    }

    private func setOverlayAnchor(_ anchor: CGPoint) {
        guard overlayAnchor != anchor else { return }
        overlayAnchor = anchor
    }

    private func scheduleOverlayLayoutRefresh(immediately: Bool = false) {
        guard overlayWindowController.isVisible else { return }

        cancelPendingOverlayLayoutRefresh()

        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.overlayLayoutRefreshWorkItem = nil
                guard self.overlayWindowController.isVisible,
                      !self.overlayWindowController.isManualParagraphPositioningActive else { return }
                self.overlayWindowController.refreshLayoutIfNeeded(at: self.overlayAnchor)
            }
        }

        overlayLayoutRefreshWorkItem = workItem
        if immediately {
            DispatchQueue.main.async(execute: workItem)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + overlayLayoutRefreshInterval, execute: workItem)
        }
    }

    private func cancelPendingOverlayLayoutRefresh() {
        overlayLayoutRefreshWorkItem?.cancel()
        overlayLayoutRefreshWorkItem = nil
    }

    func refreshParagraphOverlayLayoutImmediately() {
        scheduleOverlayLayoutRefresh(immediately: true)
    }

    private var isParagraphOverlayPresented: Bool {
        switch overlayState {
        case .paragraphLoading, .paragraphResult:
            return true
        default:
            return false
        }
    }

    private var isSentenceTranslationPresented: Bool {
        isParagraphOverlayPresented || activeInPlaceImageTranslationContent != nil
    }

    private var isPersistentOverlayPresented: Bool {
        (isSentenceTranslationPresented && isParagraphOverlayPinned) || isTapKeptOverlayPresented
    }

    private func armPersistentOverlayApplicationMonitoring() {
        persistentOverlaySourceApplicationProcessIdentifier =
            NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    private func syncOverlayDismissalMonitoring() {
        guard !ProcessInfo.isRunningTests else { return }
        if OverlayEscapeDismissalPolicy.shouldMonitor(
            isParagraphOverlayPresented: isSentenceTranslationPresented,
            isTapKeptOverlayPresented: isTapKeptOverlayPresented
        ) {
            startOverlayEscapeMonitoringIfNeeded()
        } else {
            stopOverlayEscapeMonitoring()
        }

        if (isSentenceTranslationPresented && isParagraphOverlayPinned)
            || isWaitingForSelectedTextReplacementModifiers {
            startParagraphOutsideClickMonitoringIfNeeded()
        } else {
            stopParagraphOutsideClickMonitoring()
        }
    }

    private func startOverlayEscapeMonitoringIfNeeded() {
        guard globalOverlayKeyMonitor == nil, localOverlayKeyMonitor == nil else { return }

        globalOverlayKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                _ = self?.handleOverlayEscapeKey(event)
            }
        }

        localOverlayKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let handled = MainActor.assumeIsolated {
                self.handleOverlayEscapeKey(event)
            }
            return handled ? nil : event
        }
    }

    private func stopOverlayEscapeMonitoring() {
        if let monitor = globalOverlayKeyMonitor {
            NSEvent.removeMonitor(monitor)
            globalOverlayKeyMonitor = nil
        }

        if let monitor = localOverlayKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localOverlayKeyMonitor = nil
        }

        stopParagraphOutsideClickMonitoring()
    }

    @discardableResult
    func handleOverlayEscapeKey(_ event: NSEvent) -> Bool {
        guard !isTrackingOverlayMenu else { return false }
        if OverlayEscapeDismissalPolicy.isEscapeKey(event.keyCode),
           inPlaceImageTranslationWindowController.cancelActiveRegionInteraction() {
            return true
        }
        guard !isParagraphRegionInteractionActive else { return false }
        guard OverlayEscapeDismissalPolicy.shouldDismiss(
            keyCode: event.keyCode,
            isParagraphOverlayPresented: isSentenceTranslationPresented,
            isTapKeptOverlayPresented: isTapKeptOverlayPresented
        ) else { return false }

        if selectedTextReplacementCoordinator.operation?.phase == .pasteDispatched {
            return false
        }
        if paragraphWordContent != nil {
            dismissParagraphWord()
        } else {
            dismissOverlay()
        }
        return true
    }

    private func startParagraphOutsideClickMonitoringIfNeeded() {
        guard globalParagraphMouseMonitor == nil, localParagraphMouseMonitor == nil else { return }
        let eventMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]

        globalParagraphMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: eventMask) { [weak self] _ in
            MainActor.assumeIsolated {
                _ = self?.handleParagraphOutsideMouseDown(at: NSEvent.mouseLocation)
            }
        }

        localParagraphMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: eventMask) { [weak self] event in
            guard let self else { return event }
            let handled = MainActor.assumeIsolated {
                self.handleParagraphOutsideMouseDown(at: NSEvent.mouseLocation)
            }
            return handled ? nil : event
        }
    }

    private func stopParagraphOutsideClickMonitoring() {
        if let monitor = globalParagraphMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalParagraphMouseMonitor = nil
        }

        if let monitor = localParagraphMouseMonitor {
            NSEvent.removeMonitor(monitor)
            localParagraphMouseMonitor = nil
        }
    }

    @discardableResult
    func handleParagraphOutsideMouseDown(at location: CGPoint) -> Bool {
        guard !isTrackingOverlayMenu else { return false }
        if isWaitingForSelectedTextReplacementModifiers {
            let isInsideProtectedFrame: Bool = [
                overlayWindowController.visibleFrame,
                visibleParagraphWordFrame,
                visibleSourceHighlightFrame,
                activeParagraphRect,
            ].contains { frame in
                guard let frame, !frame.isNull, !frame.isEmpty else { return false }
                return frame.insetBy(dx: -8, dy: -8).contains(location)
            }
            guard !isInsideProtectedFrame else { return false }
            dismissOverlay()
            return true
        }

        let shouldDismiss = ParagraphOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: location,
            isSentenceTranslationPresented: isSentenceTranslationPresented,
            isParagraphOverlayPinned: isParagraphOverlayPinned,
            isRegionInteractionActive: isParagraphRegionInteractionActive,
            protectedFrames: [
                overlayWindowController.visibleFrame,
                visibleParagraphWordFrame,
                visibleSourceHighlightFrame,
                activeParagraphRect,
                inPlaceImageTranslationWindowController.visibleFrame,
                inPlaceImageTranslationWindowController.interactiveFrame,
            ]
        )

        guard shouldDismiss else { return false }
        dismissOverlay()
        return true
    }

    private var visibleParagraphWordFrame: CGRect? {
        paragraphWordContent == nil ? nil : paragraphWordWindowController.visibleFrame
    }

    private func debugSelectedTextRoute(_ message: @autoclosure () -> String) {
#if DEBUG
        print("[SelectedTextRoute] \(message())")
#endif
    }

    private func isLikelySandboxedRuntime() -> Bool {
        NSHomeDirectory().contains("/Library/Containers/")
    }

    private func describe(point: CGPoint) -> String {
        "(\(format(point.x)), \(format(point.y)))"
    }

    private func format(_ value: CGFloat) -> String {
        String(format: "%.1f", value)
    }

    private func truncate(_ text: String, limit: Int = 120) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "..."
    }
}
