//
//  SettingsWindowView.swift
//  SnapTra Translator
//
//  Settings window with tabbed interface (General, Dictionary, About).
//

import AppKit
import SwiftUI
import Translation

enum SettingsTab: String, CaseIterable {
    case general = "General"
    case service = "Service"
    case system = "System"
    case about = "About"
}

extension Notification.Name {
    static let switchSettingsTab = Notification.Name("switchSettingsTab")
}

enum SettingsWindowLayout {
    static let defaultContentWidth: CGFloat = 400
    static let aboutContentWidth: CGFloat = 370
    static let dictionaryContentWidth: CGFloat = 650
    static let generalContentHeight: CGFloat = 650
    static let dictionaryContentHeight: CGFloat = 550
    static let systemContentHeight: CGFloat = 360
    static let aboutContentHeight: CGFloat = 520
    static let aboutContentHeightWithChannelSelector: CGFloat = 650
    static let outerPadding: CGFloat = 16
    static let animationDuration: TimeInterval = 0.24

    static func contentWidth(for tab: SettingsTab) -> CGFloat {
        switch tab {
        case .service:
            return dictionaryContentWidth
        case .about:
            return aboutContentWidth
        default:
            return defaultContentWidth
        }
    }

    static func contentHeight(for tab: SettingsTab) -> CGFloat {
        switch tab {
        case .general:
            return generalContentHeight
        case .service:
            return dictionaryContentHeight
        case .system:
            return systemContentHeight
        case .about:
            if UpdateChecker.shared.isGitHubRelease {
                return aboutContentHeightWithChannelSelector
            }
            #if DEBUG
            if SettingsStore.shared.debugShowChannelSelector {
                return aboutContentHeightWithChannelSelector
            }
            #endif
            return aboutContentHeight
        }
    }

    static func windowContentSize(for tab: SettingsTab) -> CGSize {
        CGSize(
            width: contentWidth(for: tab) + (outerPadding * 2),
            height: contentHeight(for: tab) + (outerPadding * 2)
        )
    }
}

struct SettingsWindowView: View {
    @EnvironmentObject var model: AppModel
    @State private var selectedTab: SettingsTab
    @State private var languageRefreshToken = UUID()
    @State private var hidesTabScrollIndicator = false
    @State private var scrollIndicatorResetWorkItem: DispatchWorkItem?
    @State private var window: NSWindow?
    var initialTab: SettingsTab = .general

    init(initialTab: SettingsTab = .general) {
        self.initialTab = initialTab
        _selectedTab = State(initialValue: initialTab)
    }

    /// Dynamic content width based on selected tab
    private var currentContentWidth: CGFloat {
        SettingsWindowLayout.contentWidth(for: selectedTab)
    }

    /// Dynamic content height based on selected tab and debug settings
    private var currentContentHeight: CGFloat {
        switch selectedTab {
        case .general:
            return SettingsWindowLayout.generalContentHeight
        case .service:
            return SettingsWindowLayout.dictionaryContentHeight
        case .system:
            return SettingsWindowLayout.systemContentHeight
        case .about:
            #if DEBUG
            if UpdateChecker.shared.isGitHubRelease || model.settings.debugShowChannelSelector {
                return SettingsWindowLayout.aboutContentHeightWithChannelSelector
            }
            #else
            if UpdateChecker.shared.isGitHubRelease {
                return SettingsWindowLayout.aboutContentHeightWithChannelSelector
            }
            #endif
            return SettingsWindowLayout.aboutContentHeight
        }
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            GeneralSettingsView(
                hidesScrollIndicator: hidesTabScrollIndicator
            )
                .tabItem {
                    Label(L("General"), systemImage: "gear")
                }
                .tag(SettingsTab.general)

            DictionarySettingsView(
                hidesScrollIndicator: hidesTabScrollIndicator
            )
                .tabItem {
                    Label(L("Service"), systemImage: "square.grid.2x2")
                }
                .tag(SettingsTab.service)

            SystemSettingsView(
                hidesScrollIndicator: hidesTabScrollIndicator
            )
                .tabItem {
                    Label(L("System"), systemImage: "gearshape.2")
                }
                .tag(SettingsTab.system)

            AboutSettingsView(
                hidesScrollIndicator: hidesTabScrollIndicator
            )
                .tabItem {
                    Label(L("About"), systemImage: "info.circle")
                }
                .tag(SettingsTab.about)
        }
        .background(
            SettingsWindowAccessor(window: $window)
        )
        .onReceive(NotificationCenter.default.publisher(for: .switchSettingsTab)) { notification in
            if let tab = notification.object as? SettingsTab {
                selectedTab = tab
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .languageChanged)) { _ in
            // Force refresh when language changes
            languageRefreshToken = UUID()
        }
        .onAppear {
            updateTabScrollIndicator(for: selectedTab, animated: false)
            resizeWindow(for: selectedTab, animated: false)
        }
        .onChange(of: selectedTab) { _, newValue in
            updateTabScrollIndicator(for: newValue, animated: true)
            resizeWindow(for: newValue, animated: true)
        }
        #if DEBUG
        .onChange(of: model.settings.debugShowChannelSelector) { _, _ in
            // When debugShowChannelSelector changes, resize window if on About tab
            if selectedTab == .about {
                resizeWindowWithCurrentHeight(animated: true)
            }
        }
        #endif
        .onDisappear {
            scrollIndicatorResetWorkItem?.cancel()
        }
        .id(languageRefreshToken)
        .frame(
            width: currentContentWidth,
            height: currentContentHeight
        )
        .padding(SettingsWindowLayout.outerPadding)
    }

    private func resizeWindow(for tab: SettingsTab, animated: Bool) {
        guard let window else { return }

        let targetContentSize = SettingsWindowLayout.windowContentSize(for: tab)
        var targetFrame = window.frameRect(
            forContentRect: NSRect(origin: .zero, size: targetContentSize)
        )
        let currentFrame = window.frame

        // Center horizontally when width changes
        targetFrame.origin.x = currentFrame.midX - targetFrame.width / 2
        // Anchor to top edge
        targetFrame.origin.y = currentFrame.maxY - targetFrame.height

        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = SettingsWindowLayout.animationDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                context.allowsImplicitAnimation = true
                window.animator().setFrame(targetFrame, display: true)
            }
        } else {
            window.setFrame(targetFrame, display: true)
        }
    }

    private func resizeWindowWithCurrentHeight(animated: Bool) {
        guard let window else { return }

        // Calculate target size using current dynamic height
        let targetContentSize = CGSize(
            width: currentContentWidth + (SettingsWindowLayout.outerPadding * 2),
            height: currentContentHeight + (SettingsWindowLayout.outerPadding * 2)
        )
        var targetFrame = window.frameRect(
            forContentRect: NSRect(origin: .zero, size: targetContentSize)
        )
        let currentFrame = window.frame

        // Center horizontally when width changes
        targetFrame.origin.x = currentFrame.midX - targetFrame.width / 2
        // Anchor to top edge
        targetFrame.origin.y = currentFrame.maxY - targetFrame.height

        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = SettingsWindowLayout.animationDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                context.allowsImplicitAnimation = true
                window.animator().setFrame(targetFrame, display: true)
            }
        } else {
            window.setFrame(targetFrame, display: true)
        }
    }

    private func updateTabScrollIndicator(for tab: SettingsTab, animated: Bool) {
        scrollIndicatorResetWorkItem?.cancel()
        scrollIndicatorResetWorkItem = nil

        guard animated else {
            hidesTabScrollIndicator = false
            return
        }

        hidesTabScrollIndicator = true

        let workItem = DispatchWorkItem {
            hidesTabScrollIndicator = false
            scrollIndicatorResetWorkItem = nil
        }
        scrollIndicatorResetWorkItem = workItem

        DispatchQueue.main.asyncAfter(
            deadline: .now() + SettingsWindowLayout.animationDuration,
            execute: workItem
        )
    }
}

private struct SettingsWindowAccessor: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            window = view.window
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            window = nsView.window
        }
    }
}

// MARK: - General Settings Tab

struct GeneralSettingsView: View {
    @EnvironmentObject var model: AppModel
    var hidesScrollIndicator: Bool = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                ReadingGuideView()
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.background)
                            .shadow(color: .black.opacity(0.04), radius: 8, x: 0, y: 2)
                            .shadow(color: .black.opacity(0.02), radius: 1, x: 0, y: 1)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(.quaternary, lineWidth: 0.5)
                    )

                // Settings Section
                VStack(spacing: 0) {
                    VStack(spacing: 8) {
                        HotkeyKeycapSelector(selectedKey: $model.settings.singleKey)
                        Text(ReadingGuide(settings: model.settings).summary)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    if #available(macOS 15.0, *) {
                        GeneralTranslationLanguageRow(
                            targetLanguage: $model.settings.targetLanguage,
                            sourceLanguage: $model.settings.sourceLanguage
                        )

                        Divider()
                            .padding(.horizontal, 14)
                            .opacity(0.5)

                        ToggleRow(
                            title: L("Bidirectional Translation"),
                            subtitle: L("Automatically reverse direction when text matches the target language"),
                            isOn: $model.settings.bidirectionalTranslationEnabled
                        )
                        .onChange(of: model.settings.bidirectionalTranslationEnabled) { _, _ in
                            Task { @MainActor in
                                _ = await model.refreshLanguageAvailabilityStatusForCurrentSettings()
                            }
                        }

                        Divider()
                            .padding(.horizontal, 14)
                            .opacity(0.5)
                    }

                    WordAndSentenceToggleRow(
                        title: L("Pronunciation"),
                        subtitle: L("Audio playback after translation"),
                        word: $model.settings.playWordPronunciation,
                        sentence: $model.settings.playSentencePronunciation
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    WordAndSentenceToggleRow(
                        title: L("Copy to Clipboard"),
                        subtitle: L("Auto-copy original text after translation"),
                        word: $model.settings.copyWord,
                        sentence: $model.settings.copySentence
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    ToggleRow(
                        title: L("Continuous Translation"),
                        subtitle: L("Keep translating as mouse moves"),
                        isOn: $model.settings.continuousTranslation
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    ToggleRow(
                        title: L("Keep Translation Bubble After Tap"),
                        subtitle: L("Release the hotkey after one lookup; move the mouse to dismiss"),
                        isOn: $model.settings.keepWordOverlayAfterTap
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    ToggleRow(
                        title: L("Double-tap Sentence Translation"),
                        subtitle: L("Start sentence translation after double-tapping the hotkey"),
                        isOn: $model.settings.ocrSentenceTranslationEnabled
                    )

                    if model.settings.ocrSentenceTranslationEnabled {
                        Divider()
                            .padding(.horizontal, 14)
                            .opacity(0.5)

                        DoubleTapSentenceTranslationModePickerRow(
                            mode: $model.settings.doubleTapSentenceTranslationMode
                        )
                    }

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    ToggleRow(
                        title: L("Hide Original Text"),
                        subtitle: L("Only show translated text in sentence overlays"),
                        isOn: $model.settings.hideOriginalTextInSentenceOverlay
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    SentenceTranslationPresentationModePickerRow(
                        mode: $model.settings.sentenceTranslationPresentationMode
                    )

                    if model.settings.sentenceTranslationPresentationMode == .overlayPanel {
                        Divider()
                            .padding(.horizontal, 14)
                            .opacity(0.5)
                        SentencePopupSettingsRow(settings: model.settings)
                    }

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    DisclosureGroup(L("Advanced")) {
                        ToggleRow(
                            title: L("Debug OCR Region"),
                            subtitle: L("Show capture area when shortcut is pressed"),
                            isOn: $model.settings.debugShowOcrRegion
                        )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.background)
                        .shadow(color: .black.opacity(0.04), radius: 8, x: 0, y: 2)
                        .shadow(color: .black.opacity(0.02), radius: 1, x: 0, y: 1)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(.quaternary, lineWidth: 0.5)
                )
            }
            .padding()
            .background(
                ScrollViewScrollerConfigurator(
                    hidesVerticalScroller: hidesScrollIndicator
                )
            )
        }
        .scrollIndicators(hidesScrollIndicator ? .hidden : .automatic, axes: .vertical)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Helper Views

private struct WordAndSentenceToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var word: Bool
    @Binding var sentence: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Toggle(L("Word"), isOn: $word)
                .accessibilityLabel("\(title) · \(L("Word"))")
            Toggle(L("Sentence"), isOn: $sentence)
                .accessibilityLabel("\(title) · \(L("Sentence"))")
        }
        .toggleStyle(.checkbox)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct ToggleRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)
                if let subtitle = subtitle {
                    Text(subtitle)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct DoubleTapSentenceTranslationModePickerRow: View {
    @Binding var mode: DoubleTapSentenceTranslationMode

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(L("Translation Range"))
                Spacer()
                Picker(L("Translation Range"), selection: $mode) {
                    ForEach(DoubleTapSentenceTranslationMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(.accentColor)
                .frame(width: 180, alignment: .trailing)
            }
            Text(mode == .cursorParagraph
                 ? L("Automatic paragraph detection captures the display under the pointer on this Mac.")
                 : L("Screen capture is limited to the area you select."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct SentencePopupSettingsRow: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        VStack(spacing: 10) {
            pointStepper(L("Popup Text Size"), value: $settings.sentencePopupFontSize,
                         range: SettingsStore.sentencePopupFontRange, step: 0.5)
            HStack {
                Text(L("Popup Size"))
                Spacer()
                Picker(L("Popup Size"), selection: Binding(
                    get: { settings.sentencePopupSize != nil },
                    set: { settings.sentencePopupSize = $0 ? .standard : nil }
                )) {
                    Text(L("Automatic")).tag(false)
                    Text(L("Custom Size")).tag(true)
                }
                .labelsHidden()
                .fixedSize()
            }
            if let size = settings.sentencePopupSize {
                pointStepper(L("Width"), value: Binding(
                    get: { size.width },
                    set: { settings.sentencePopupSize = SentencePopupSize(width: $0, maxHeight: size.maxHeight) }
                ), range: SentencePopupSize.widthRange, step: 10)
                pointStepper(L("Maximum Height"), value: Binding(
                    get: { size.maxHeight },
                    set: { settings.sentencePopupSize = SentencePopupSize(width: size.width, maxHeight: $0) }
                ), range: SentencePopupSize.heightRange, step: 10)
                .help(L("When comparing translations, the popup can grow beyond this limit to fit the results. Drag the lower-right corner to adjust its height."))
            }
        }
        .font(.system(size: 13))
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func pointStepper(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(verbatim: "\(value.wrappedValue.formatted()) pt")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Stepper(title, value: value, in: range, step: step)
                .labelsHidden()
                .accessibilityValue(value.wrappedValue.formatted())
        }
    }
}

struct SentenceTranslationPresentationModePickerRow: View {
    @Binding var mode: SentenceTranslationPresentationMode

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Sentence Display"))
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)
                Text(L("Choose how sentence translations are shown"))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            Picker(L("Sentence Display"), selection: $mode) {
                ForEach(SentenceTranslationPresentationMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(.accentColor)
            .frame(width: 180, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

enum TranslationLanguages {
    static func localizedName(for identifier: String) -> String {
        let language = LocalizationManager.shared.currentLanguage.localeIdentifier
            ?? Bundle.main.preferredLocalizations.first
        let locale = language.map { Locale(identifier: $0) } ?? .current
        return locale.localizedString(forIdentifier: identifier) ?? identifier
    }

    static let common: [(id: String, name: String)] = [
        ("zh-Hans", "简体中文"),
        ("zh-Hant", "繁體中文"),
        ("en", "English"),
        ("ja", "日本語"),
        ("ko", "한국어"),
        ("fr", "Français"),
        ("de", "Deutsch"),
        ("es", "Español"),
        ("it", "Italiano"),
        ("pt", "Português"),
        ("ru", "Русский"),
        ("ar", "العربية"),
        ("th", "ไทย"),
        ("vi", "Tiếng Việt"),
    ]
}

@available(macOS 15.0, *)
struct GeneralTranslationLanguageRow: View {
    @Binding var targetLanguage: String
    @Binding var sourceLanguage: String
    @EnvironmentObject var model: AppModel
    @State private var showingUnavailableAlert = false
    @State private var unavailableAlertTitle = ""
    @State private var missingLanguagesMessage = ""
    @State private var unavailablePair: LookupLanguagePair?
    @State private var activeLanguageStatusRefreshCount = 0

    private let commonLanguages = TranslationLanguages.common

    private enum LanguageRole {
        case source
        case target
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Text(L("Translate from"))
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)

                Spacer()

                languageStatusIcon(for: .source)

                Picker(L("Translate from"), selection: $sourceLanguage) {
                    ForEach(commonLanguages, id: \.id) { lang in
                        Text(verbatim: languageMenuLabel(for: .source, language: lang)).tag(lang.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(.accentColor)
            }

            HStack(spacing: 12) {
                Text(L("Translate to"))
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)

                Spacer()

                languageStatusIcon(for: .target)

                Picker(L("Translate to"), selection: $targetLanguage) {
                    ForEach(commonLanguages, id: \.id) { lang in
                        Text(verbatim: languageMenuLabel(for: .target, language: lang)).tag(lang.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(.accentColor)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .onChange(of: sourceLanguage) { _, _ in
            Task { @MainActor in
                await refreshRequiredLanguageStatuses(showLoading: true)
            }
        }
        .onChange(of: targetLanguage) { _, _ in
            Task { @MainActor in
                await refreshRequiredLanguageStatuses(showLoading: true)
            }
        }
        .alert(unavailableAlertTitle, isPresented: $showingUnavailableAlert) {
            if shouldOfferTranslationSettingsLink {
                Button(L("Open Settings")) {
                    model.languagePackManager?.openTranslationSettings()
                }
            }
            Button(L("Cancel"), role: .cancel) { }
        } message: {
            Text(missingLanguagesMessage)
        }
        .onAppear {
            Task { @MainActor in
                await refreshRequiredLanguageStatuses()
            }
        }
    }

    private var requiredLanguagePairs: [LookupLanguagePair] {
        model.requiredLanguagePairsForCurrentSettings()
    }

    private var languageStatusProbePairs: [LookupLanguagePair] {
        let selectedLanguages = [sourceLanguage, targetLanguage]
        let commonLanguageIdentifiers = commonLanguages.map(\.id)
        let pairs = selectedLanguages.flatMap { selectedLanguage in
            commonLanguageIdentifiers.flatMap { commonLanguage in
                [
                    LookupLanguagePair.fixed(
                        sourceIdentifier: selectedLanguage,
                        targetIdentifier: commonLanguage
                    ),
                    LookupLanguagePair.fixed(
                        sourceIdentifier: commonLanguage,
                        targetIdentifier: selectedLanguage
                    ),
                ]
            }
        }
        var seenKeys = Set<String>()

        return pairs.filter { pair in
            guard !pair.isSameLanguage else { return false }
            return seenKeys.insert(pair.key).inserted
        }
    }

    private func selectedLanguageIdentifier(for role: LanguageRole) -> String {
        switch role {
        case .source:
            return sourceLanguage
        case .target:
            return targetLanguage
        }
    }

    private func languagePair(for role: LanguageRole, candidateIdentifier: String) -> LookupLanguagePair {
        switch role {
        case .source:
            return LookupLanguagePair.fixed(
                sourceIdentifier: candidateIdentifier,
                targetIdentifier: targetLanguage
            )
        case .target:
            return LookupLanguagePair.fixed(
                sourceIdentifier: sourceLanguage,
                targetIdentifier: candidateIdentifier
            )
        }
    }

    private func languagePackStatus(for role: LanguageRole) -> LanguageAvailability.Status? {
        languagePackStatus(for: selectedLanguageIdentifier(for: role))
    }

    private func languagePackStatus(for languageIdentifier: String) -> LanguageAvailability.Status? {
        if languageIdentifier == sourceLanguage && languageIdentifier == targetLanguage {
            return .installed
        }

        let statuses = languageStatusProbePairs.compactMap { pair -> LanguageAvailability.Status? in
            guard pair.sourceIdentifier == languageIdentifier || pair.targetIdentifier == languageIdentifier else {
                return nil
            }
            return getLanguagePackStatus(for: pair)
        }

        if statuses.contains(.installed) {
            return .installed
        }
        if statuses.contains(.supported) {
            return .supported
        }
        if statuses.contains(.unsupported) {
            return .unsupported
        }
        return nil
    }

    @ViewBuilder
    private func languageStatusIcon(for role: LanguageRole) -> some View {
        let status = languagePackStatus(for: role)

        if activeLanguageStatusRefreshCount > 0 {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.7)
        } else if status == nil {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.7)
        } else if status == .installed {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.green)
                .help(L("Fast translation language pack installed"))
        } else if let status {
            Button {
                Task { @MainActor in
                    await refreshRequiredLanguageStatuses(showLoading: true)
                }
            } label: {
                Image(systemName: status == .installed ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(status == .installed ? .green : .red)
            }
            .buttonStyle(.plain)
            .help(languagePackHelpText(for: status))
        }
    }

    private func refreshRequiredLanguageStatuses(showLoading: Bool = false) async {
        let pairsToRefresh = languageStatusProbePairs
        var requiredUnavailablePair: LookupLanguagePair?

        activeLanguageStatusRefreshCount += 1
        defer {
            activeLanguageStatusRefreshCount = max(0, activeLanguageStatusRefreshCount - 1)
        }

        for pair in pairsToRefresh where !pair.isSameLanguage {
            let status = await model.refreshLanguageAvailabilityStatus(
                from: pair.sourceIdentifier,
                to: pair.targetIdentifier,
                showLoading: false
            )
            if requiredLanguagePairs.contains(where: { $0.key == pair.key }),
               status != .installed,
               requiredUnavailablePair == nil {
                requiredUnavailablePair = pair
            }
        }

        if showLoading, let unavailablePair = requiredUnavailablePair {
            presentLanguageAvailabilityAlert(for: unavailablePair)
        } else if requiredUnavailablePair == nil {
            unavailablePair = nil
        }
    }

    private func getLanguagePackStatus(for pair: LookupLanguagePair) -> LanguageAvailability.Status? {
        guard !pair.isSameLanguage else { return .installed }
        return model.languagePackManager?.getStatus(
            from: pair.sourceIdentifier,
            to: pair.targetIdentifier
        )
    }

    private func menuItemStatus(for role: LanguageRole, candidateIdentifier: String) -> LanguageAvailability.Status? {
        let pair = languagePair(for: role, candidateIdentifier: candidateIdentifier)
        return getLanguagePackStatus(for: pair)
    }

    private func languageMenuLabel(for role: LanguageRole, language: (id: String, name: String)) -> String {
        if language.id == sourceLanguage && language.id == targetLanguage { return "● \(language.name)" }
        guard let status = menuItemStatus(for: role, candidateIdentifier: language.id) else { return "⋯ \(language.name)" }
        switch status {
        case .installed:   return "● \(language.name)"
        case .supported:   return "↓ \(language.name)"
        case .unsupported: return "✗ \(language.name)"
        @unknown default:  return "⋯ \(language.name)"
        }
    }

    private func languageName(for id: String) -> String {
        commonLanguages.first(where: { $0.id == id })?.name ?? id
    }

    private func languagePackHelpText(for status: LanguageAvailability.Status) -> String {
        switch status {
        case .installed:
            return L("Fast translation language pack installed")
        case .supported:
            return L("Fast translation language pack required — click to download")
        case .unsupported:
            return L("Fast translation is unavailable for this language pair.")
        @unknown default:
            return L("Fast translation is unavailable for this language pair.")
        }
    }

    private var shouldOfferTranslationSettingsLink: Bool {
        guard let unavailablePair,
              let status = getLanguagePackStatus(for: unavailablePair) else {
            return false
        }
        return status == .supported
    }

    private func presentLanguageAvailabilityAlert(for pair: LookupLanguagePair) {
        guard let status = getLanguagePackStatus(for: pair) else { return }

        unavailableAlertTitle = L("Fast Translation Language Pack Required")
        if status != .installed {
            unavailablePair = pair
            let sourceName = languageName(for: pair.sourceIdentifier)
            let targetName = languageName(for: pair.targetIdentifier)

            switch status {
            case .installed:
                return
            case .supported:
                missingLanguagesMessage = L("The language pack for \(sourceName) → \(targetName) translation is not installed. Please download the required language packs in System Settings > General > Language & Region > Translation Languages.")
            case .unsupported:
                missingLanguagesMessage = L("Fast translation is unavailable for this language pair.")
            @unknown default:
                missingLanguagesMessage = L("Fast translation is unavailable for this language pair.")
            }
            showingUnavailableAlert = true
        }
    }
}

// MARK: - App Language Picker

struct AppLanguagePickerRow: View {
    @Binding var language: AppLanguage

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("App Language"))
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)
                Text(L("Change the display language of the app"))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Picker("", selection: $language) {
                ForEach(AppLanguage.allCases) { lang in
                    Text(lang.displayName).tag(lang)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(.accentColor)
            .frame(width: 112, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - System Settings View

struct SystemSettingsView: View {
    @EnvironmentObject var model: AppModel
    var hidesScrollIndicator: Bool = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 0) {
                    ToggleRow(
                        title: L("Launch at Login"),
                        subtitle: L("Start automatically when you log in"),
                        isOn: $model.settings.launchAtLogin
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    ToggleRow(
                        title: L("Show Menu Bar Icon"),
                        subtitle: L("Display app icon in the status bar"),
                        isOn: $model.settings.showMenuBarIcon
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    MenuBarIconStylePickerRow(
                        style: $model.settings.menuBarIconStyle
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    ToggleRow(
                        title: L("Show Dock Icon"),
                        subtitle: L("Display app icon in the Dock"),
                        isOn: $model.settings.showDockIcon
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    AppLanguagePickerRow(
                        language: $model.settings.appLanguage
                    )
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.background)
                        .shadow(color: .black.opacity(0.04), radius: 8, x: 0, y: 2)
                        .shadow(color: .black.opacity(0.02), radius: 1, x: 0, y: 1)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(.quaternary, lineWidth: 0.5)
                )
            }
            .padding()
            .background(
                ScrollViewScrollerConfigurator(
                    hidesVerticalScroller: hidesScrollIndicator
                )
            )
        }
        .scrollIndicators(hidesScrollIndicator ? .hidden : .automatic, axes: .vertical)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct MenuBarIconStylePickerRow: View {
    @Binding var style: MenuBarIconStyle

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Menu Bar Icon Style"))
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)
                Text(L("Choose automatic, black, or white status bar icon rendering"))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Picker("", selection: $style) {
                ForEach(MenuBarIconStyle.allCases) { iconStyle in
                    Text(iconStyle.displayName).tag(iconStyle)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(.accentColor)
            .frame(width: 112, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
