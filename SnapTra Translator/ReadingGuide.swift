import SwiftUI
import Translation

extension SingleKey {
    var keycapSymbol: String {
        switch self {
        case .leftShift, .rightShift: return "⇧"
        case .leftControl, .rightControl: return "⌃"
        case .leftOption, .rightOption: return "⌥"
        case .leftCommand, .rightCommand: return "⌘"
        case .fn: return "Fn"
        }
    }

    var shortcutLabel: String {
        self == .fn ? title : "\(title) \(keycapSymbol)"
    }
}

/// The menu and the practice card describe the same gestures the app handles.
struct ReadingGuide {
    let key: SingleKey
    let keepsBubble: Bool
    let continuous: Bool
    let doubleTap: DoubleTapSentenceTranslationAction

    var summary: String {
        var hints: [String] = []
        if keepsBubble { hints.append(L("Tap to keep")) }
        if continuous {
            hints.append(L("Hold to scan"))
        } else if !keepsBubble {
            hints.append(L("Hold to look up"))
        }
        switch doubleTap {
        case .disabled: break
        case .manualRegionSelection: hints.append(L("Double-tap to select"))
        case .automaticOCR: hints.append(L("Double-tap for paragraph"))
        }
        return hints.joined(separator: " · ")
    }

    var practiceHint: String {
        keepsBubble
            ? L("Point to charge and tap %@.", key.title)
            : L("Point to charge and hold %@.", key.title)
    }

    var nextStep: String? {
        switch doubleTap {
        case .disabled: return nil
        case .manualRegionSelection: return L("Next, double-tap %@ and select a line to translate.", key.title)
        case .automaticOCR: return L("Next, point to a paragraph and double-tap %@.", key.title)
        }
    }

    static func hasUsableResult(_ state: OverlayState) -> Bool {
        switch state {
        case .result(let content):
            if content.dictionaryEntries.contains(where: \.hasDefinitions) { return true }
            guard case .ready(let translation, _) = content.primaryTranslationState else { return false }
            // With identical languages the first state simply echoes the input.
            return isTranslated(translation, original: content.word)
        case .paragraphResult(let content):
            guard !content.isManualInputFallback, !content.isManualTextEntry else { return false }
            if content.showsNativeTranslation, case .ready(let text) = content.translationState,
               isTranslated(text, original: content.originalText) { return true }
            return content.serviceResults.contains { result in
                guard result.isComplete, case .ready(let text) = result.state else { return false }
                return isTranslated(text, original: content.originalText)
            }
        default:
            return false
        }
    }

    private static func isTranslated(_ text: String, original: String?) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != original?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension ReadingGuide {
    init(settings: SettingsStore) {
        self.init(
            key: settings.singleKey,
            keepsBubble: settings.keepWordOverlayAfterTap,
            continuous: settings.continuousTranslation,
            doubleTap: DoubleTapSentenceTranslationPolicy.resolve(
                isEnabled: settings.ocrSentenceTranslationEnabled,
                mode: settings.doubleTapSentenceTranslationMode
            )
        )
    }
}

struct ReadingGuideView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(AppSettingKey.hasCompletedInitialSetup) private var completed = false
    @State private var selectedText = false
    @State private var repeatExample = false
    @State private var prefersDefinitions = false
    @State private var hoveringExample = false
    @State private var showNextStep = false
    #if DIRECT_DISTRIBUTION
    @State private var requestedPermissions: Set<PermissionGuideTarget> = []
    #endif

    private var guide: ReadingGuide { ReadingGuide(settings: model.settings) }
    // Avoid moving the OCR target from under the pointer mid-gesture.
    private var showExample: Bool { !completed || repeatExample || hoveringExample }
    private var pair: LookupLanguagePair {
        .fixed(sourceIdentifier: model.settings.sourceLanguage, targetIdentifier: model.settings.targetLanguage)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if DistributionChannel.supportsSelectedTextTranslation {
                Picker(L("Permissions"), selection: $selectedText) {
                    Text(L("Screen Lookup")).tag(false)
                    Text(L("Translate Selected Text")).tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            if selectedText {
                selectionControls
            } else {
                screenControls
            }

            if #available(macOS 15.0, *), needsLanguageCheck {
                languageNotice
            }

            if !completed || (!selectedText && !model.permissions.status.screenRecording) {
                HStack {
                    Button(L("Type to Translate…")) { model.openManualTranslation() }
                    Spacer()
                    if !completed {
                        Button(L("Skip Guide")) { completed = true }
                    }
                }
                .buttonStyle(.link)
                .font(.callout)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: pair) { _, _ in prefersDefinitions = false }
        #if DIRECT_DISTRIBUTION
        .onChange(of: selectedText) { _, _ in model.permissions.dismissGuide() }
        .onChange(of: completed) { _, _ in model.permissions.dismissGuide() }
        .onDisappear { model.permissions.dismissGuide() }
        #endif
        .onChange(of: model.overlayState) { _, state in
            guard showExample || showNextStep, ReadingGuide.hasUsableResult(state) else { return }
            if case .result = state {
                showNextStep = !selectedText
            } else {
                showNextStep = false
            }
            repeatExample = false
        }
    }

    private var needsLanguageCheck: Bool {
        if selectedText {
            return model.settings.selectedTextTranslationEnabled
                && model.permissions.status.accessibility
                && model.settings.initialSentenceTranslationSources.contains(where: \.isNative)
        }
        return model.permissions.status.screenRecording
    }

    @ViewBuilder private var screenControls: some View {
        if model.permissions.status.screenRecording {
            HStack {
                readyLabel(L("Screen lookup is ready"))
                Spacer()
                if completed && !hoveringExample {
                    Button(repeatExample ? L("Hide Example") : L("Try a Word")) {
                        showNextStep = false
                        repeatExample.toggle()
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                }
            }
            if showExample {
                if pair.isSameLanguage && !prefersDefinitions {
                    sameLanguageChoice
                } else {
                    practice
                        .onHover { hoveringExample = $0 }
                        .onDisappear { hoveringExample = false }
                }
            }
            if showNextStep, let nextStep = guide.nextStep {
                Text(nextStep)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Label(L("Screen Recording"), systemImage: "rectangle.dashed.badge.record")
                .font(.headline)
            Text(L("SnapTra recognizes text near the pointer or in the area you select on this Mac."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if guide.doubleTap == .automaticOCR {
                Text(L("Automatic paragraph detection captures the display under the pointer on this Mac."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            #if DIRECT_DISTRIBUTION
            permissionAction(.screenRecording, title: L("Enable Screen Lookup"))
            #else
            Button(L("Enable Screen Lookup")) { model.permissions.requestAndOpenScreenRecording() }
                .buttonStyle(.borderedProminent)
            #endif
        }
    }

    #if DIRECT_DISTRIBUTION
    @ViewBuilder
    private func permissionAction(_ target: PermissionGuideTarget, title: String) -> some View {
        if requestedPermissions.contains(target) || target.destination() == .appSelection {
            Text(target.manualInstructions)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(L("Open System Settings")) { model.permissions.openGuide(target) }
                .buttonStyle(.borderedProminent)
        } else {
            Button(title) {
                requestedPermissions.insert(target)
                model.permissions.requestWithGuide(target)
            }
            .buttonStyle(.borderedProminent)
        }
    }
    #endif

    private var sameLanguageChoice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Both languages are the same. Look up definitions or choose a translation language."))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(L("Look Up Definitions")) { prefersDefinitions = true }
                Spacer()
                Menu(L("Translate to")) {
                    ForEach(TranslationLanguages.common, id: \.id) { language in
                        if language.id != model.settings.sourceLanguage {
                            Button(language.name) { model.settings.targetLanguage = language.id }
                        }
                    }
                }
                .fixedSize()
            }
        }
    }

    private var practice: some View {
        VStack(alignment: .leading, spacing: 8) {
            if pair.sourceLanguage.minimalIdentifier == "en" ||
                (model.settings.bidirectionalTranslationEnabled && pair.targetIsEnglish) {
                Text(guide.practiceHint)
                    .fixedSize(horizontal: false, vertical: true)
                Text(sampleSentence)
                    .font(.system(size: 20))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            } else {
                Text(guide.keepsBubble
                     ? L("Point to a word in your document and tap %@.", guide.key.title)
                     : L("Point to a word in your document and hold %@.", guide.key.title))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle(L("Read words aloud after lookup"), isOn: $model.settings.playWordPronunciation)
                .toggleStyle(.checkbox)
                .font(.callout)
            if !onlineRecipients.isEmpty {
                Text(L("Sends text to %@", onlineRecipients.joined(separator: " · ")))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle(L("On-device queries only"), isOn: $model.settings.localQueriesOnly)
                .toggleStyle(.checkbox)
                .font(.callout)
                .help(L("Pause online dictionaries, translation, custom models and image uploads. Use the system voice. Updates and downloads are unaffected."))
        }
    }

    private var sampleSentence: AttributedString {
        // Keep the OCR exercise in English regardless of the app language.
        var sentence = AttributedString("Please charge the battery.")
        if let range = sentence.range(of: "charge") {
            sentence[range].inlinePresentationIntent = .stronglyEmphasized
            sentence[range].foregroundColor = .accentColor
        }
        return sentence
    }

    private var onlineRecipients: [String] {
        let languagePair = model.settings.bidirectionalTranslationEnabled && pair.targetIsEnglish
            ? pair.reversed() : pair
        var recipients = model.settings.availableDictionarySources.filter { source in
            source.isEnabled && source.type.isOnline && source.type.supportsLookup(
                sourceIdentifier: languagePair.sourceIdentifier,
                targetIdentifier: languagePair.targetIdentifier
            )
        }.map(\.displayName)
        let voice = model.settings.speechProvider(for: .word)
        if model.settings.playWordPronunciation && voice.requiresNetwork {
            recipients.append(voice.displayName)
        }
        return recipients
    }

    @ViewBuilder private var selectionControls: some View {
        Toggle(L("Translate Selected Text"), isOn: $model.settings.selectedTextTranslationEnabled)
            .toggleStyle(.switch)
            .controlSize(.small)
        if model.settings.selectedTextTranslationEnabled {
            if model.permissions.status.accessibility {
                readyLabel(L("Selected text translation is ready"))
                Text(L("Select text in another app, point to the selection and press %@.", guide.key.title))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                #if DIRECT_DISTRIBUTION
                Label(PermissionGuideTarget.accessibility.destination().title, systemImage: "figure.wave")
                    .font(.headline)
                #else
                Label(L("Accessibility"), systemImage: "figure.wave")
                    .font(.headline)
                #endif
                Text(L("Allow SnapTra to read selected text in other apps. Screen Recording is optional for this task."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                #if DIRECT_DISTRIBUTION
                permissionAction(.accessibility, title: L("Enable"))
                #else
                Button(L("Enable Accessibility")) { model.permissions.requestAndOpenAccessibility() }
                    .buttonStyle(.borderedProminent)
                #endif
            }
            Divider()
            Toggle(L("Clipboard Fallback"), isOn: $model.settings.selectedTextClipboardFallback)
                .toggleStyle(.checkbox)
            Text(L("Use Cmd+C to get selected text when accessibility fails (for WeChat, Telegram, etc.)"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func readyLabel(_ text: String) -> some View {
        Label {
            Text(text).font(.headline)
        } icon: {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
    }

    @available(macOS 15.0, *)
    @ViewBuilder private var languageNotice: some View {
        if !pair.isSameLanguage,
           let status = model.languagePackManager?.getStatus(from: pair.sourceIdentifier, to: pair.targetIdentifier),
           status != .installed {
            if status == .supported {
                Button(L("Fast translation language pack required — click to download")) {
                    model.languagePackManager?.openTranslationSettings()
                }
                .buttonStyle(.link)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L("Fast translation is unavailable for this language pair."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
