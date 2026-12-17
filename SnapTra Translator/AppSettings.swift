import Foundation

enum SingleKey: String, CaseIterable, Identifiable {
    case leftShift
    case leftControl
    case leftOption
    case leftCommand
    case rightShift
    case rightControl
    case rightOption
    case rightCommand
    case fn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leftShift:
            return L("Left Shift")
        case .leftControl:
            return L("Left Control")
        case .leftOption:
            return L("Left Option")
        case .leftCommand:
            return L("Left Command")
        case .rightShift:
            return L("Right Shift")
        case .rightControl:
            return L("Right Control")
        case .rightOption:
            return L("Right Option")
        case .rightCommand:
            return L("Right Command")
        case .fn:
            return "Fn"
        }
    }
}

enum DoubleTapSentenceTranslationMode: String, CaseIterable, Identifiable {
    case cursorParagraph = "cursorParagraph"
    case manualRegion = "manualRegion"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cursorParagraph:
            return L("Under Cursor")
        case .manualRegion:
            return L("Manual Selection")
        }
    }
}

enum DoubleTapSentenceTranslationAction: Equatable {
    case disabled
    case automaticOCR
    case manualRegionSelection
}

enum DoubleTapSentenceTranslationPolicy {
    static func resolve(
        isEnabled: Bool,
        mode: DoubleTapSentenceTranslationMode
    ) -> DoubleTapSentenceTranslationAction {
        guard isEnabled else { return .disabled }

        switch mode {
        case .cursorParagraph:
            return .automaticOCR
        case .manualRegion:
            return .manualRegionSelection
        }
    }
}

enum TTSProvider: String, CaseIterable, Identifiable {
    case apple = "apple"
    case youdao = "youdao"
    case bing = "bing"
    case google = "google"
    case baidu = "baidu"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .apple:
            return L("Apple")
        case .youdao:
            return L("Youdao")
        case .bing:
            return L("Bing")
        case .google:
            return L("Google")
        case .baidu:
            return L("Baidu")
        }
    }

    var requiresNetwork: Bool {
        self != .apple
    }

    var description: String {
        switch self {
        case .apple:
            return L("System built-in, works offline")
        case .youdao:
            return L("Clear word pronunciation")
        case .bing:
            return L("High quality neural voice")
        case .google:
            return L("Google Translate voice")
        case .baidu:
            return L("Natural pronunciation")
        }
    }
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case english = "en"
    case chineseSimplified = "zh-Hans"
    case chineseTraditional = "zh-Hant"
    case japanese = "ja"
    case korean = "ko"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system:
            return L("Follow System")
        case .english:
            return "English"
        case .chineseSimplified:
            return "简体中文"
        case .chineseTraditional:
            return "繁體中文"
        case .japanese:
            return "日本語"
        case .korean:
            return "한국어"
        }
    }

    var localeIdentifier: String? {
        switch self {
        case .system:
            return nil
        default:
            return rawValue
        }
    }
}

enum MenuBarIconStyle: String, CaseIterable, Identifiable {
    case auto
    case black
    case white

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto:
            return L("Auto")
        case .black:
            return L("Black")
        case .white:
            return L("White")
        }
    }
}

enum SentenceTranslationPresentationMode: String, CaseIterable, Identifiable {
    case overlayPanel
    case inPlace
    case imageTranslation

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .overlayPanel:
            return L("Translation Panel")
        case .inPlace:
            return L("In-place (Beta)")
        case .imageTranslation:
            return L("Image Translation")
        }
    }
}

enum AppleTranslationStrategy: String {
    case fast
    case qualityPreferred
}

struct SentencePopupSize: Equatable {
    static let widthRange = 200.0...3840.0
    static let heightRange = 120.0...2160.0
    static let standard = SentencePopupSize(width: 420, maxHeight: 320)

    let width: Double
    let maxHeight: Double

    init(width: Double, maxHeight: Double) {
        self.width = min(max(width, Self.widthRange.lowerBound), Self.widthRange.upperBound)
        self.maxHeight = min(max(maxHeight, Self.heightRange.lowerBound), Self.heightRange.upperBound)
    }
}

enum ParagraphRegionLoadingOverlayPolicy {
    static func shouldShowLoadingOverlay(
        presentationMode: SentenceTranslationPresentationMode
    ) -> Bool {
        presentationMode == .overlayPanel
    }
}

enum AppSettingKey {
    static let playPronunciation = "playPronunciation"
    static let playWordPronunciation = "playWordPronunciation"
    static let playSentencePronunciation = "playSentencePronunciation"
    static let copyWord = "copyWord"
    static let copySentence = "copySentence"
    static let launchAtLogin = "launchAtLogin"
    static let singleKey = "singleKey"
    static let sourceLanguage = "sourceLanguage"
    static let targetLanguage = "targetLanguage"
    static let bidirectionalTranslationEnabled = "bidirectionalTranslationEnabled"
    static let debugShowOcrRegion = "debugShowOcrRegion"
    static let continuousTranslation = "continuousTranslation"
    static let keepWordOverlayAfterTap = "keepWordOverlayAfterTap"
    static let doubleTapSentenceTranslationMode = "doubleTapSentenceTranslationMode"
    static let lastScreenRecordingStatus = "lastScreenRecordingStatus"
    static let hasCompletedInitialSetup = "hasCompletedInitialSetup"
    static let ttsProvider = "ttsProvider"
    static let wordTTSProvider = "wordTTSProvider"
    static let localQueriesOnly = "localQueriesOnly"
    static let sentenceTTSProvider = "sentenceTTSProvider"
    static let appLanguage = "appLanguage"
    static let englishAccent = "englishAccent"
    static let legacySentenceTranslationEnabled = "sentenceTranslationEnabled"
    static let ocrSentenceTranslationEnabled = "ocrSentenceTranslationEnabled"
    static let selectedTextTranslationEnabled = "selectedTextTranslationEnabled"
    static let selectedTextClipboardFallback = "selectedTextClipboardFallback"
    static let hideOriginalTextInSentenceOverlay = "hideOriginalTextInSentenceOverlay"
    static let showsAllSentenceTranslations = "showsAllSentenceTranslations"
    static let requestsSentenceTranslationsInParallel = "requestsSentenceTranslationsInParallel"
    static let sentencePopupFontSize = "sentencePopupFontSize"
    static let sentencePopupSize = "sentencePopupSize"
    static let appleTranslationStrategy = "appleTranslationStrategy"
    static let sentenceTranslationPresentationMode = "sentenceTranslationPresentationMode"
    static let imageTranslationSource = "imageTranslationSource"
    static let imageTranslationSourceEnabled = "imageTranslationSourceEnabled"
    static let localImageTranslationEngine = "localImageTranslationEngine"
    static let autoCheckUpdates = "autoCheckUpdates"
    static let updateChannel = "updateChannel"
    static let debugShowChannelSelector = "debugShowChannelSelector"
    static let showMenuBarIcon = "showMenuBarIcon"
    static let menuBarIconStyle = "menuBarIconStyle"
    static let showDockIcon = "showDockIcon"
    static let learningEnabled = "learningEnabled"
    static let learningMaxRecords = "learningMaxRecords"
    static let learningCleanupDays = "learningCleanupDays"
    static let learningAutoCleanup = "learningAutoCleanup"
}

enum EnglishAccent: String, CaseIterable, Identifiable {
    case american = "en-US"
    case british = "en-GB"
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .american:
            return L("American (US)")
        case .british:
            return L("British (UK)")
        }
    }
    
    var isAmerican: Bool {
        self == .american
    }
}

enum UpdateChannel: String, CaseIterable, Identifiable {
    case stable
    case beta

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .stable:
            return L("Stable")
        case .beta:
            return L("Beta")
        }
    }

    var description: String {
        switch self {
        case .stable:
            return L("Receive stable releases only")
        case .beta:
            return L("Receive beta releases for early access to new features")
        }
    }
}
