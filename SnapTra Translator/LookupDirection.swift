import Foundation
import NaturalLanguage

nonisolated struct LookupLanguagePair: Equatable {
    let sourceIdentifier: String
    let targetIdentifier: String

    var key: String {
        "\(sourceIdentifier)->\(targetIdentifier)"
    }

    var sourceLanguage: Locale.Language {
        Locale.Language(identifier: sourceIdentifier)
    }

    var targetLanguage: Locale.Language {
        Locale.Language(identifier: targetIdentifier)
    }

    var targetIsEnglish: Bool {
        targetLanguage.minimalIdentifier == "en"
    }

    var targetIsChinese: Bool {
        targetLanguage.minimalIdentifier == "zh"
    }

    var isSameLanguage: Bool {
        sourceLanguage.minimalIdentifier == targetLanguage.minimalIdentifier
    }

    static func fixed(sourceIdentifier: String, targetIdentifier: String) -> LookupLanguagePair {
        LookupLanguagePair(
            sourceIdentifier: sourceIdentifier,
            targetIdentifier: targetIdentifier
        )
    }

    func reversed() -> LookupLanguagePair {
        LookupLanguagePair(
            sourceIdentifier: targetIdentifier,
            targetIdentifier: sourceIdentifier
        )
    }

    func directionalPair(targeting requestedTargetIdentifier: String) -> LookupLanguagePair {
        let requestedTargetLanguage = Locale.Language(identifier: requestedTargetIdentifier)

        if requestedTargetLanguage.minimalIdentifier == sourceLanguage.minimalIdentifier {
            return LookupLanguagePair(
                sourceIdentifier: targetIdentifier,
                targetIdentifier: requestedTargetIdentifier
            )
        }

        if requestedTargetLanguage.minimalIdentifier == targetLanguage.minimalIdentifier {
            return LookupLanguagePair(
                sourceIdentifier: sourceIdentifier,
                targetIdentifier: requestedTargetIdentifier
            )
        }

        return LookupLanguagePair(
            sourceIdentifier: sourceIdentifier,
            targetIdentifier: requestedTargetIdentifier
        )
    }
}

enum OCRTokenScript: Equatable {
    case chinese
    case english
    case mixed
    case unknown
}

enum OCRTokenClassifier {
    private static let englishLetterSet = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")

    static func classify(_ token: String) -> OCRTokenScript {
        var hanCount = 0
        var englishCount = 0

        for scalar in token.unicodeScalars {
            if scalar.properties.isIdeographic {
                hanCount += 1
            } else if englishLetterSet.contains(scalar) {
                englishCount += 1
            }
        }

        if hanCount > 0 && englishCount == 0 {
            return .chinese
        }

        if englishCount > 0 && hanCount == 0 {
            return .english
        }

        if hanCount > 0 && englishCount > 0 {
            return .mixed
        }

        return .unknown
    }
}

/// Unicode script families used for direction resolution.
enum LookupScript: String {
    case han = "Hans"
    case kana = "Jpan"
    case hangul = "Kore"
    case latin = "Latn"
    case cyrillic = "Cyrl"
    case arabic = "Arab"
    case devanagari = "Deva"
    case thai = "Thai"
}

/// Counts the script families present in a piece of text.
///
/// Latin letters are capped per consecutive run when Han characters are also
/// present, matching the mixed-script dominance behavior used by the resolver.
nonisolated struct TextScriptProfile {
    private let counts: [LookupScript: Int]

    init(text: String) {
        var scores: [LookupScript: Int] = [:]
        var latinRunWeight = 0
        var cappedLatinScore = 0

        for scalar in text.unicodeScalars {
            let script = LookupLanguagePairResolver.scalarScript(for: scalar)
            if let script {
                scores[script, default: 0] += 1
            }

            if script != .latin {
                latinRunWeight = 0
            } else if latinRunWeight < LookupLanguagePairResolver.maxLatinRunWeight {
                latinRunWeight += 1
                cappedLatinScore += 1
            }
        }

        if scores[.han] != nil, scores[.latin] != nil {
            scores[.latin] = cappedLatinScore
        }

        self.counts = scores
    }

    func count(_ script: LookupScript) -> Int {
        counts[script] ?? 0
    }

    var letterCount: Int {
        counts.values.reduce(0, +)
    }

    var dominantScript: LookupScript? {
        let sorted = counts.sorted { lhs, rhs in
            if lhs.value != rhs.value {
                return lhs.value > rhs.value
            }
            return lhs.key.rawValue < rhs.key.rawValue
        }

        guard let dominant = sorted.first else { return nil }

        let totalCount = sorted.reduce(0) { $0 + $1.value }
        guard totalCount > 0 else { return nil }

        let dominantShare = Double(dominant.value) / Double(totalCount)
        guard dominantShare >= LookupLanguagePairResolver.dominantScriptThreshold else {
            return nil
        }

        return dominant.key
    }
}

struct LanguageHypothesis: Equatable {
    let languageIdentifier: String
    let confidence: Double
}

/// Identifies the language of observed text with local, conservative evidence.
///
/// The detector never constrains candidates to the configured pair or to
/// languages that have a translation pack installed. It returns `nil` when the
/// text does not provide enough evidence to choose a language safely.
nonisolated enum LookupSourceLanguageDetector {
    typealias HypothesisProvider = (String) -> [LanguageHypothesis]

    private struct Thresholds {
        let confidence: Double
        let margin: Double
    }

    private struct RankedLanguage {
        let identifier: String
        let confidence: Double
    }

    private static let shortTextThresholds = Thresholds(confidence: 0.5, margin: 0.25)
    private static let longTextThresholds = Thresholds(confidence: 0.6, margin: 0.2)
    private static let contextThresholds = Thresholds(confidence: 0.6, margin: 0.2)
    private static let chineseVariantConfidence = 0.95
    private static let japaneseHanConfidence = 0.95
    private static let cyrillicOverrideConfidence = 0.95
    private static let latinWordOverrideConfidence = 0.8
    private static let latinTextOverrideConfidence = 0.95
    private static let minimumLatinTextLength = 8
    private static let confusableWordLength = 5
    private static let minimumContextLength = 12
    private static let minimumHanContextLength = 6
    private static let maximumSampleLength = 1_000

    static func identify(
        observedText: String,
        contextText: String? = nil,
        languageHint: String? = nil,
        configuredPair: LookupLanguagePair,
        hypotheses: HypothesisProvider? = nil
    ) -> String? {
        let observed = cleanedSample(observedText)
        guard !observed.isEmpty else { return nil }

        let profile = TextScriptProfile(text: observed)
        guard profile.letterCount > 0 else { return nil }

        if profile.count(.kana) > 0 { return "ja" }
        if profile.count(.hangul) > 0 { return "ko" }

        let context = contextText.flatMap { text -> String? in
            let cleaned = cleanedSample(text)
            return cleaned.isEmpty ? nil : cleaned
        }
        let contextProfile = context.map(TextScriptProfile.init)

        guard let dominantScript = profile.dominantScript else { return nil }
        let provider = hypotheses ?? systemHypotheses

        switch dominantScript {
        case .han:
            return identifyHan(
                observed: observed,
                context: context,
                contextProfile: contextProfile,
                languageHint: languageHint,
                configuredPair: configuredPair,
                hypotheses: provider
            )
        case .latin, .cyrillic, .arabic, .devanagari, .thai:
            return identifyScriptLanguage(
                script: dominantScript,
                observed: observed,
                context: context,
                contextProfile: contextProfile,
                languageHint: languageHint,
                configuredPair: configuredPair,
                hypotheses: provider
            )
        case .kana, .hangul:
            return nil
        }
    }

    static func systemHypotheses(for text: String) -> [LanguageHypothesis] {
        let sample = String(text.prefix(maximumSampleLength))
        guard !sample.isEmpty else { return [] }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        return recognizer.languageHypotheses(withMaximum: 4)
            .map { LanguageHypothesis(languageIdentifier: $0.key.rawValue, confidence: Double($0.value)) }
            .sorted { $0.confidence > $1.confidence }
    }

    // MARK: - Script Languages

    private static func identifyScriptLanguage(
        script: LookupScript,
        observed: String,
        context: String?,
        contextProfile: TextScriptProfile?,
        languageHint: String?,
        configuredPair: LookupLanguagePair,
        hypotheses: HypothesisProvider
    ) -> String? {
        if script == .latin, let configured = configuredSide(for: .latin, in: configuredPair) {
            if let languageHint, scriptCompatibility(of: languageHint, with: .latin) {
                return languageHint
            }

            if let context, context != observed, contextProfile?.dominantScript == .latin,
               let identifier = latinCandidate(
                   in: context, isContext: true, configuredPair: configuredPair, hypotheses: hypotheses
               ) {
                return identifier
            }

            return latinCandidate(
                in: observed, isContext: false, configuredPair: configuredPair, hypotheses: hypotheses
            ) ?? configured
        }

        let observedLength = letterCount(of: observed)
        let observedCandidate = decisiveCandidate(
            from: hypotheses(observed),
            compatibleWith: script,
            thresholds: observedLength < 8 ? shortTextThresholds : longTextThresholds
        )

        var observedIdentifier = observedCandidate?.identifier
        if script == .cyrillic,
           let observedCandidate,
           let configured = configuredSide(for: script, in: configuredPair),
           languageCode(of: observedCandidate.identifier) != languageCode(of: configured),
           observedCandidate.confidence < cyrillicOverrideConfidence {
            observedIdentifier = configured
        }

        let contextIdentifier: String? = {
            guard let context,
                  let contextProfile,
                  contextProfile.dominantScript == script,
                  letterCount(of: context) >= minimumContextLength else {
                return nil
            }
            return decisiveCandidate(
                from: hypotheses(context),
                compatibleWith: script,
                thresholds: contextThresholds
            )?.identifier
        }()

        let prefersContext = observedIdentifier == nil || observedLength <= confusableWordLength

        if prefersContext,
           let hint = languageHint.flatMap({
               normalizedIdentifier($0, for: script, configuredPair: configuredPair)
           }) {
            return hint
        }

        if prefersContext, let contextIdentifier {
            return contextIdentifier
        }

        return observedIdentifier ?? configuredSide(for: script, in: configuredPair)
    }

    /// Isolated ASCII words are shared across languages. Require stronger evidence
    /// to leave the configured pair, including when the OCR line is a short label.
    private static func latinCandidate(
        in text: String,
        isContext: Bool,
        configuredPair: LookupLanguagePair,
        hypotheses: HypothesisProvider
    ) -> String? {
        var wordCount = 0
        var letterCount = 0
        var hasDistinctiveLetter = false
        var inWord = false
        for character in text {
            if character.isWhitespace {
                inWord = false
                continue
            }
            guard let scalar = character.unicodeScalars.first,
                  LookupLanguagePairResolver.scalarScript(for: scalar) == .latin else { continue }
            if !inWord {
                wordCount += 1
                inWord = true
            }
            letterCount += 1
            hasDistinctiveLetter = hasDistinctiveLetter || !character.isASCII
            if wordCount >= 2 && letterCount >= minimumLatinTextLength { break }
        }

        let hasEnoughText = wordCount >= 2 && letterCount >= minimumLatinTextLength
        guard !isContext || hasEnoughText else { return nil }
        let hasDistinctiveWord = wordCount == 1 && hasDistinctiveLetter
        let source = configuredPair.sourceLanguage
        let target = configuredPair.targetLanguage
        let bothLatin = source.script == target.script && source.languageCode != target.languageCode
        guard bothLatin || hasEnoughText || hasDistinctiveWord else { return nil }

        guard let candidate = decisiveCandidate(
            from: hypotheses(text),
            compatibleWith: .latin,
            thresholds: letterCount < 8 ? shortTextThresholds : longTextThresholds
        ) else { return nil }
        let detected = Locale.Language(identifier: candidate.identifier)
        if [source, target].contains(where: {
            $0.script == detected.script && $0.languageCode == detected.languageCode
        }) {
            return candidate.identifier
        }
        if hasEnoughText && candidate.confidence >= latinTextOverrideConfidence {
            return candidate.identifier
        }
        if hasDistinctiveWord && candidate.confidence >= latinWordOverrideConfidence {
            return candidate.identifier
        }
        return nil
    }

    // MARK: - Han Languages

    private static func identifyHan(
        observed: String,
        context: String?,
        contextProfile: TextScriptProfile?,
        languageHint: String?,
        configuredPair: LookupLanguagePair,
        hypotheses: HypothesisProvider
    ) -> String? {
        let observedCount = TextScriptProfile(text: observed).count(.han)
        let observedChoice = hanLanguage(
            from: hypotheses(observed),
            configuredPair: configuredPair
        )
        let contextHasKana = (contextProfile?.count(.kana) ?? 0) > 0

        if contextHasKana, observedCount <= confusableWordLength {
            return "ja"
        }

        let contextChoice: String? = {
            guard let context,
                  let contextProfile,
                  contextProfile.dominantScript == .han,
                  contextProfile.count(.han) >= minimumHanContextLength else {
                return nil
            }
            return hanLanguage(
                from: hypotheses(context),
                configuredPair: configuredPair,
                requireChineseEvidence: true
            )
        }()

        let prefersContext = observedChoice == nil || observedCount <= confusableWordLength

        if prefersContext,
           let hint = languageHint.flatMap({
               normalizedIdentifier($0, for: .han, configuredPair: configuredPair)
           }) {
            return hint
        }

        if prefersContext, let contextChoice {
            return contextChoice
        }

        return observedChoice ?? configuredSide(for: .han, in: configuredPair)
    }

    private static func hanLanguage(
        from hypotheses: [LanguageHypothesis],
        configuredPair: LookupLanguagePair,
        requireChineseEvidence: Bool = false
    ) -> String? {
        let candidates = hypotheses.filter {
            scriptCompatibility(of: $0.languageIdentifier, with: .han)
        }

        func confidence(languageCode code: String, variant: String? = nil) -> Double {
            candidates
                .filter { candidate in
                    let language = Locale.Language(identifier: candidate.languageIdentifier)
                    guard language.languageCode?.identifier == code else { return false }
                    guard let variant else { return true }
                    return language.script?.identifier == variant
                }
                .map(\.confidence)
                .max() ?? 0
        }

        let hans = confidence(languageCode: "zh", variant: "Hans")
        let hant = confidence(languageCode: "zh", variant: "Hant")
        let chinese = confidence(languageCode: "zh")
        let japanese = confidence(languageCode: "ja")
        let maxChinese = max(hans, hant, chinese)

        if japanese >= japaneseHanConfidence,
           japanese - maxChinese >= 0.5 {
            return "ja"
        }

        if hans >= chineseVariantConfidence, hant < 0.05 {
            return "zh-Hans"
        }

        if hant >= chineseVariantConfidence, hans < 0.05 {
            return "zh-Hant"
        }

        if chinese >= chineseVariantConfidence, hans < 0.05, hant < 0.05 {
            return hanFallbackLanguage(configuredPair: configuredPair)
        }

        if requireChineseEvidence, maxChinese < 0.5 {
            return nil
        }

        return hanFallbackLanguage(configuredPair: configuredPair)
    }

    private static func hanFallbackLanguage(configuredPair: LookupLanguagePair) -> String {
        if let chinese = configuredChineseSide(configuredPair) {
            return chinese
        }

        if let configured = configuredSide(for: .han, in: configuredPair) {
            return configured
        }

        return "zh"
    }

    // MARK: - Evidence Helpers

    private static func decisiveCandidate(
        from hypotheses: [LanguageHypothesis],
        compatibleWith script: LookupScript,
        thresholds: Thresholds
    ) -> RankedLanguage? {
        let compatible = hypotheses
            .filter { scriptCompatibility(of: $0.languageIdentifier, with: script) }
            .sorted { $0.confidence > $1.confidence }

        guard let top = compatible.first else { return nil }

        let secondConfidence = compatible.dropFirst().first?.confidence ?? 0
        let margin = top.confidence - secondConfidence
        guard top.confidence >= thresholds.confidence,
              margin >= thresholds.margin else {
            return nil
        }

        return RankedLanguage(
            identifier: top.languageIdentifier,
            confidence: top.confidence
        )
    }

    private static func normalizedIdentifier(
        _ identifier: String,
        for script: LookupScript,
        configuredPair: LookupLanguagePair
    ) -> String? {
        guard scriptCompatibility(of: identifier, with: script) else { return nil }

        if script == .han, isChineseIdentifier(identifier) {
            return explicitChineseVariant(for: identifier)
                ?? configuredChineseSide(configuredPair)
                ?? identifier
        }

        return identifier
    }

    private static func scriptCompatibility(
        of identifier: String,
        with script: LookupScript
    ) -> Bool {
        let language = Locale.Language(identifier: identifier)

        switch script {
        case .han:
            let code = language.languageCode?.identifier
            return code == "zh" || code == "ja"
        case .kana:
            return language.languageCode?.identifier == "ja"
        case .hangul:
            return language.languageCode?.identifier == "ko"
        case .latin, .cyrillic, .arabic, .devanagari, .thai:
            return language.script?.identifier == script.rawValue
        }
    }

    private static func languageCode(of identifier: String) -> String? {
        Locale.Language(identifier: identifier).languageCode?.identifier
    }

    private static func isChineseIdentifier(_ identifier: String) -> Bool {
        languageCode(of: identifier) == "zh"
    }

    private static func configuredChineseSide(_ pair: LookupLanguagePair) -> String? {
        if isChineseIdentifier(pair.sourceIdentifier) {
            return pair.sourceIdentifier
        }

        if isChineseIdentifier(pair.targetIdentifier) {
            return pair.targetIdentifier
        }

        return nil
    }

    private static func configuredSide(
        for script: LookupScript,
        in pair: LookupLanguagePair
    ) -> String? {
        if scriptCompatibility(of: pair.sourceIdentifier, with: script) {
            return pair.sourceIdentifier
        }

        if scriptCompatibility(of: pair.targetIdentifier, with: script) {
            return pair.targetIdentifier
        }

        return nil
    }

    private static func explicitChineseVariant(for identifier: String) -> String? {
        if identifier.contains("Hant") { return "zh-Hant" }
        if identifier.contains("Hans") { return "zh-Hans" }

        let components = identifier.split(separator: "-").map(String.init)
        guard components.count > 1 else { return nil }

        switch components[1].uppercased() {
        case "TW", "HK", "MO":
            return "zh-Hant"
        case "CN", "SG", "MY":
            return "zh-Hans"
        default:
            return nil
        }
    }

    private static func letterCount(of text: String) -> Int {
        text.unicodeScalars.reduce(0) { count, scalar in
            let isLetter = scalar.properties.isAlphabetic || scalar.properties.isIdeographic
            return count + (isLetter ? 1 : 0)
        }
    }

    private static func cleanedSample(_ text: String) -> String {
        let filtered = LookupLanguagePairResolver.filteredObservedText(from: text)
        return String(filtered.prefix(maximumSampleLength))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated enum LookupLanguagePairResolver {
    static let dominantScriptThreshold = 0.55
    static let maxLatinRunWeight = 3
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static let ignoredObservedTextPatterns: [NSRegularExpression] = [
        unsafeRegex(#"https?://\S+|www\.\S+"#),
        unsafeRegex(#"@[A-Za-z0-9_]+"#),
        unsafeRegex(#"\b\d+(?:[._:/-]\d+)*\b"#),
    ]

    /// Resolves the effective translation direction for observed text.
    ///
    /// Rules for a configured `A -> B` pair:
    /// - text in `A` translates forward (`A -> B`);
    /// - text in `B` translates backward (`B -> A`);
    /// - text in a detected third language `C` translates to the configured
    ///   target (`C -> B`);
    /// - ambiguous text keeps the configured forward direction.
    static func resolve(
        configuredPair: LookupLanguagePair,
        observedText: String,
        contextText: String? = nil,
        languageHint: String? = nil,
        bidirectionalEnabled: Bool,
        hypotheses: LookupSourceLanguageDetector.HypothesisProvider? = nil
    ) -> LookupLanguagePair {
        guard bidirectionalEnabled else {
            return configuredPair
        }

        let identifiedSource = LookupSourceLanguageDetector.identify(
            observedText: observedText,
            contextText: contextText,
            languageHint: languageHint,
            configuredPair: configuredPair,
            hypotheses: hypotheses
        )
        return route(configured: configuredPair, identifiedSource: identifiedSource)
    }

    /// Applies the configured pair's direction rule to an identified source language.
    static func route(
        configured pair: LookupLanguagePair,
        identifiedSource identifier: String?
    ) -> LookupLanguagePair {
        guard let identifier,
              !identifier.isEmpty,
              identifier != "und" else {
            return pair
        }

        let detected = Locale.Language(identifier: identifier)
        guard let detectedCode = detected.languageCode?.identifier else {
            return pair
        }

        func matches(_ configuredIdentifier: String) -> Bool {
            let configured = Locale.Language(identifier: configuredIdentifier)
            guard configured.languageCode?.identifier == detectedCode else {
                return false
            }

            if detectedCode == "zh" {
                let configuredIsGenericChinese = !configuredIdentifier.contains("Hans")
                    && !configuredIdentifier.contains("Hant")
                    && !configuredIdentifier.hasPrefix("zh-CN")
                    && !configuredIdentifier.hasPrefix("zh-SG")
                    && !configuredIdentifier.hasPrefix("zh-MY")
                    && !configuredIdentifier.hasPrefix("zh-TW")
                    && !configuredIdentifier.hasPrefix("zh-HK")
                    && !configuredIdentifier.hasPrefix("zh-MO")
                if configuredIsGenericChinese {
                    return true
                }
            }

            return configured.script == detected.script
        }

        if matches(pair.sourceIdentifier) {
            return pair
        }

        if matches(pair.targetIdentifier) {
            return pair.reversed()
        }

        return LookupLanguagePair.fixed(
            sourceIdentifier: identifier,
            targetIdentifier: pair.targetIdentifier
        )
    }

    static func shouldLookup(
        configuredPair: LookupLanguagePair,
        observedText: String,
        bidirectionalEnabled: Bool
    ) -> Bool {
        guard !bidirectionalEnabled else { return true }

        let sourceScript = scriptFamily(for: configuredPair.sourceIdentifier)
        let targetScript = scriptFamily(for: configuredPair.targetIdentifier)
        guard let sourceScript,
              let targetScript,
              sourceScript != targetScript,
              let observedScript = observedScriptFamily(for: observedText)
        else {
            return true
        }

        return observedScript == sourceScript
    }

    // MARK: - Script Family Detection

    /// Returns the dominant Unicode script family for a language identifier.
    ///
    /// Uses `Locale.Language.script.identifier` when available, with manual
    /// fallbacks for common CJK and multi-script languages.
    static func scriptFamily(for languageIdentifier: String) -> String? {
        // Manual overrides for well-known multi-script or ambiguous languages
        if languageIdentifier.hasPrefix("zh") {
            return languageIdentifier.contains("Hant") ? "Hant" : "Hans"
        }
        if languageIdentifier.hasPrefix("ja") { return "Jpan" }
        if languageIdentifier.hasPrefix("ko") { return "Kore" }

        let language = Locale.Language(identifier: languageIdentifier)
        if let scriptId = language.script?.identifier, !scriptId.isEmpty {
            return scriptId
        }

        // Fallback: extract 4-letter script subtag from identifier
        // e.g. "sr-Cyrl" → "Cyrl", "uz-Latn" → "Latn"
        let parts = languageIdentifier.split(separator: "-")
        for part in parts where part.count == 4 && part.first?.isUppercase == true {
            return String(part)
        }

        return nil
    }

    /// Returns the dominant Unicode script family for a piece of observed text.
    ///
    /// Caps each consecutive run of Latin letters when Han is also present,
    /// then applies a dominance threshold to the resulting script scores.
    static func observedScriptFamily(for text: String) -> String? {
        TextScriptProfile(text: filteredObservedText(from: text))
            .dominantScript?
            .rawValue
    }

    /// Maps a Unicode scalar to its script family.
    ///
    /// - CJK Unified Ideographs → `Hans` (covers both simplified and traditional)
    /// - Hiragana / Katakana → `Jpan`
    /// - Hangul → `Kore`
    /// - Latin / Cyrillic / Arabic / Devanagari / Thai by code point range
    static func scalarScript(for scalar: Unicode.Scalar) -> LookupScript? {
        if scalar.properties.isIdeographic {
            return .han
        }

        guard scalar.properties.isAlphabetic else { return nil }

        let cp = scalar.value

        // Hiragana (3040–309F) and Katakana (30A0–30FF, 31F0–31FF, FF65–FF9F)
        if (0x3040...0x309F).contains(cp) || (0x30A0...0x30FF).contains(cp)
            || (0x31F0...0x31FF).contains(cp) || (0xFF65...0xFF9F).contains(cp) {
            return .kana
        }

        // Hangul Syllables (AC00–D7AF), Jamo (1100–11FF), Compatibility Jamo (3130–318F)
        if (0xAC00...0xD7AF).contains(cp) || (0x1100...0x11FF).contains(cp)
            || (0x3130...0x318F).contains(cp) {
            return .hangul
        }

        // Basic Latin + Latin Extended-A/B + Latin Extended Additional
        if (0x0041...0x024F).contains(cp) || (0x1E00...0x1EFF).contains(cp) {
            return .latin
        }

        // Cyrillic + Cyrillic Supplement + Extended-A/B
        if (0x0400...0x052F).contains(cp) || (0x2DE0...0x2DFF).contains(cp)
            || (0xA640...0xA69F).contains(cp) {
            return .cyrillic
        }

        // Arabic + Arabic Supplement
        if (0x0600...0x06FF).contains(cp) || (0x0750...0x077F).contains(cp) {
            return .arabic
        }

        // Devanagari
        if (0x0900...0x097F).contains(cp) {
            return .devanagari
        }

        // Thai
        if (0x0E00...0x0E7F).contains(cp) {
            return .thai
        }

        return nil
    }

    // MARK: - Mixed Text Helpers

    static func filteredObservedText(from observedText: String) -> String {
        let textWithoutLinks: String
        if observedText.contains("."), let linkDetector {
            let range = NSRange(observedText.startIndex..<observedText.endIndex, in: observedText)
            textWithoutLinks = linkDetector.stringByReplacingMatches(in: observedText, range: range, withTemplate: " ")
        } else {
            textWithoutLinks = observedText
        }

        return ignoredObservedTextPatterns.reduce(textWithoutLinks) { partialResult, regex in
            let range = NSRange(partialResult.startIndex..<partialResult.endIndex, in: partialResult)
            return regex.stringByReplacingMatches(
                in: partialResult,
                options: [],
                range: range,
                withTemplate: " "
            )
        }
    }

    private static func unsafeRegex(_ pattern: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern)
        } catch {
            preconditionFailure(error.localizedDescription)
        }
    }
}

nonisolated enum ImageSentenceTranslationLanguagePairResolver {
    static func resolveManualRegionPair(
        recognizedText: String,
        configuredPair: LookupLanguagePair,
        bidirectionalEnabled: Bool
    ) -> LookupLanguagePair {
        let trimmedText = recognizedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            return configuredPair
        }

        return LookupLanguagePairResolver.resolve(
            configuredPair: configuredPair,
            observedText: trimmedText,
            bidirectionalEnabled: bidirectionalEnabled
        )
    }
}
