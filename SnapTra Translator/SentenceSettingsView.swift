//
//  SentenceSettingsView.swift
//  SnapTra Translator
//
//  Sentence translation services management with priority ordering.
//

import AppKit
import SwiftUI

struct SentenceRequestModeView: View {
    @ObservedObject var settings: SettingsStore

    private var contextRecipients: [String] {
        settings.initialSentenceTranslationSources
            .filter { !$0.isNative }
            .map { settings.sentenceDestination($0.type) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(L("Translation requests"), selection: $settings.requestsSentenceTranslationsInParallel) {
                Text(L("Compare on demand")).tag(false)
                Text(L("Request in parallel")).tag(true)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            Text(settings.requestsSentenceTranslationsInParallel
                 ? L("Request all enabled services at once. The first readable translation stays selected.")
                 : L("Drag to reorder. Only the first enabled service receives the text until you choose another in Compare."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            let recipients = contextRecipients
            if !recipients.isEmpty {
                Text(L(
                    "View Context automatically sends even partial text to %@. Screenshots stay on your Mac.",
                    recipients.joined(separator: ", ")
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SentenceSettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var sources: [SentenceTranslationSource] = []
    @StateObject private var latencyTester = SentenceLatencyTester()
    var hidesScrollIndicator: Bool = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Sentence Translation Services"))
                        .font(.headline)
                    SentenceRequestModeView(settings: model.settings)
                }
                .padding(.horizontal)
                .padding(.top)

                ReorderableVStack(items: $sources, content: { source, index in
                    SentenceServiceRow(
                        source: source,
                        settings: model.settings,
                        latency: latencyTester.latencies[source.wrappedValue.type] ?? .pending,
                        onToggle: { updateSources() },
                        onConfigurationChange: refreshLatencyState
                    )
                }, onMove: moveSource)
                .padding(.horizontal)

                ImageTranslationSettingsSection(settings: model.settings)
                    .padding(.horizontal)

                // Refresh latency button
                HStack {
                    Spacer()
                    Button {
                        Task {
                            await latencyTester.testAll(settings: model.settings)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if latencyTester.isTesting {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.7)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            Text(L("Test with sample text"))
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(.quaternary)
                    )
                    .disabled(latencyTester.isTesting || model.settings.localQueriesOnly)
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
            .background(
                ScrollViewScrollerConfigurator(
                    hidesVerticalScroller: hidesScrollIndicator
                )
            )
        }
        .scrollIndicators(hidesScrollIndicator ? .hidden : .automatic, axes: .vertical)
        .onAppear {
            loadSources()
        }
    }

    private func loadSources() {
        sources = model.settings.sentenceTranslationSources
    }

    private func updateSources() {
        model.settings.sentenceTranslationSources = sources
    }

    private func refreshLatencyState() {
        for source in sources where source.type.isLLMProvider {
            latencyTester.latencies[source.type] = .pending
        }
    }

    private func moveSource(from indices: IndexSet, to offset: Int) {
        sources.move(fromOffsets: indices, toOffset: offset)
        updateSources()
    }
}

// MARK: - Sentence Service Row

struct SentenceServiceRow: View {
    @Binding var source: SentenceTranslationSource
    @ObservedObject var settings: SettingsStore
    var latency: SentenceLatencyTester.LatencyResult
    var onToggle: () -> Void
    var onConfigurationChange: () -> Void
    @StateObject private var localizationManager = LocalizationManager.shared
    @State private var apiKeyText = ""
    @State private var showsModelPicker = false

    private var isNativeUnavailable: Bool {
        if source.isNative {
            if #available(macOS 15.0, *) {
                return false
            }
            return true
        }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top: Drag handle + Icon + Name + Toggle (single row)
            HStack(spacing: 12) {
                // Drag handle
                Image(systemName: "line.horizontal.3")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .frame(width: 16)

                // Icon
                iconView
                    .frame(width: 24)

                // Name and description - use L() for real-time localization
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(source.displayName)
                            .font(.system(size: 13, weight: .medium))

                        // Latency indicator (for non-native sources)
                        if !source.isNative {
                            latencyView
                        }

                        if showsMissingAPIKeyBadge {
                            missingAPIKeyBadge
                        }
                    }
                    Text(localizedSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .id("lang-\(localizationManager.currentLanguage.rawValue)-\(source.type.rawValue)")

                Spacer()

                // Toggle
                Toggle("", isOn: $source.isEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(isNativeUnavailable)
                    .onChange(of: source.isEnabled) { _, _ in
                        onToggle()
                        loadAPIKey()
                    }
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())

            // Unavailable warning for native translation on macOS 14
            if isNativeUnavailable {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                    Text(L("Requires macOS 15 or later"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }

            if #available(macOS 26.4, *), source.isNative && source.isEnabled {
                VStack(alignment: .leading, spacing: 4) {
                    Picker(L("Translation Strategy"), selection: $settings.appleTranslationStrategy) {
                        Text(L("Fast")).tag(AppleTranslationStrategy.fast)
                        Text(L("Prefer Quality")).tag(AppleTranslationStrategy.qualityPreferred)
                    }
                    .pickerStyle(.menu)
                    .controlSize(.small)

                    if settings.appleTranslationStrategy == .qualityPreferred {
                        Text(L("Uses Apple Intelligence when available. Falls back to fast translation when needed."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 64)
                .padding(.bottom, 4)
            }

            if source.type.isLLMProvider && source.isEnabled {
                llmConfigurationView
                    .padding(.top, 8)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5)
        )
        // Special styling for native translation
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.accentColor.opacity(isNativeUnavailable ? 0 : 0.3), lineWidth: source.isNative ? 1.5 : 0)
        )
        .onAppear {
            loadAPIKey()
        }
    }

    @ViewBuilder
    private var iconView: some View {
        switch source.type {
        case .native:
            Image(systemName: "apple.logo")
                .font(.system(size: 16))
                .foregroundStyle(Color.accentColor)
        case .google:
            Image("TTSGoogle")
                .resizable()
                .interpolation(.high)
        case .bing:
            Image("TTSBing")
                .resizable()
                .interpolation(.high)
        case .youdao:
            Image("TTSYoudao")
                .resizable()
                .interpolation(.high)
        case .openAI:
            Image(systemName: "sparkles")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.teal)
        case .anthropic:
            Image(systemName: "brain.head.profile")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.purple)
        case .gemini:
            Image(systemName: "diamond")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.blue)
        case .deepSeek:
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.cyan)
        case .zhipu:
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.indigo)
        case .ollama:
            Image(systemName: "desktopcomputer")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.green)
        case .omlx:
            Image(systemName: "cpu")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.orange)
        case .magpie:
            Image(systemName: "bird.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.indigo)
        }
    }

    @ViewBuilder
    private var latencyView: some View {
        switch latency {
        case .pending:
            Text("--")
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 60, alignment: .trailing)
        case .testing:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
                Text(L("Testing"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 60)
        case .local:
            Text(L("Local"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color.secondary.opacity(0.1))
                )
                .frame(width: 60)
        case .success(let ms):
            Text(formattedLatency(ms))
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(ms < 500 ? .green : (ms < 1000 ? .orange : .red))
                .frame(width: 60, alignment: .trailing)
        case .failed(let message):
            Text(L("Failed"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.red)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color.red.opacity(0.1))
                )
                .frame(width: 60)
                .overlay(
                    TooltipView(text: message ?? L("Translation failed"))
                )
        }
    }

    private func formattedLatency(_ ms: TimeInterval) -> String {
        if ms < 1000 {
            return String(format: "%.0f ms", ms)
        } else {
            return String(format: "%.1f s", ms / 1000)
        }
    }

    private var localizedSubtitle: String {
        if source.isNative { return L("On this Mac") }
        if settings.localQueriesOnly { return L("Paused for on-device queries") }
        return L("Sends text to %@", settings.sentenceDestination(source.type))
    }

    private var modelBinding: Binding<String> {
        Binding(
            get: { settings.llmProviderConfiguration(for: source.type).model },
            set: { model in
                let configuration = settings.llmProviderConfiguration(for: source.type)
                settings.updateLLMProviderConfiguration(for: source.type, model: model, baseURL: configuration.baseURL)
                onConfigurationChange()
            }
        )
    }

    // Loading a stored credential into the field must never write it back to Keychain.
    private var apiKeyBinding: Binding<String> {
        Binding(
            get: { apiKeyText },
            set: { value in
                apiKeyText = value
                showsModelPicker = false
                LLMProviderCredentialStore.setAPIKey(value, for: source.type)
                onConfigurationChange()
            }
        )
    }

    @ViewBuilder
    private var llmConfigurationView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
                .padding(.leading, 52)

            if source.type == .magpie {
                Text(source.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 52)
            }

            llmFieldRow(title: L("Model")) {
                TextField(source.type == .magpie ? "provider/model" : source.type.defaultLLMModel, text: modelBinding)
                    .accessibilityLabel(L("Model"))
                Button(L("Choose Model…")) { showsModelPicker = true }
                    .controlSize(.small)
                    .disabled(settings.localQueriesOnly)
                    .popover(isPresented: $showsModelPicker) {
                        if !settings.localQueriesOnly {
                            LLMModelPicker(
                                configuration: settings.llmProviderConfiguration(for: source.type),
                                selection: modelBinding
                            )
                        }
                    }
                    .onChange(of: settings.localQueriesOnly) { _, _ in showsModelPicker = false }
                    .onChange(of: settings.llmProviderConfiguration(for: source.type).baseURL) { _, _ in
                        showsModelPicker = false
                    }
            }

            if source.type == .zhipu {
                llmFieldRow(title: L("Region")) {
                    Picker(
                        "",
                        selection: Binding(
                            get: {
                                settings.llmProviderConfiguration(for: source.type).zhipuRegion ?? .domestic
                            },
                            set: { region in
                                let configuration = settings.llmProviderConfiguration(for: source.type)
                                settings.updateLLMProviderConfiguration(
                                    for: source.type,
                                    model: configuration.model,
                                    baseURL: region.defaultBaseURL,
                                    zhipuRegion: region
                                )
                                onConfigurationChange()
                            }
                        )
                    ) {
                        ForEach(ZhipuAPIRegion.allCases, id: \.self) { region in
                            Text(region.displayName).tag(region)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }

            llmFieldRow(title: L("Base URL")) {
                TextField(
                    source.type.defaultLLMBaseURL,
                    text: Binding(
                        get: {
                            settings.llmProviderConfiguration(for: source.type).baseURL
                        },
                        set: { baseURL in
                            let configuration = settings.llmProviderConfiguration(for: source.type)
                            settings.updateLLMProviderConfiguration(
                                for: source.type,
                                model: configuration.model,
                                baseURL: baseURL
                            )
                            onConfigurationChange()
                        }
                    )
                )
            }

            if source.type.requiresAPIKey || source.type.acceptsOptionalAPIKey {
                llmFieldRow(title: credentialLabel) {
                    SecureField(
                        source.type.requiresAPIKey ? L("Required") : L("Optional"),
                        text: apiKeyBinding
                    )
                }
            }

            HStack(spacing: 8) {
                Spacer()
                Button {
                    settings.resetLLMProviderConfiguration(for: source.type)
                    onConfigurationChange()
                } label: {
                    Label(L("Reset Defaults"), systemImage: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.leading, 52)
        }
    }

    private var credentialLabel: String {
        if source.type == .magpie { return L("Gateway Key") }
        return source.type.requiresAPIKey ? L("API Key") : L("API Key Optional")
    }

    private func llmFieldRow<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)

            content()
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
        }
        .padding(.leading, 52)
    }

    private var showsMissingAPIKeyBadge: Bool {
        source.isEnabled
            && source.type.requiresAPIKey
            && !LLMProviderCredentialStore.hasAPIKey(for: source.type)
    }

    private var missingAPIKeyBadge: some View {
        Text(L("API Key Required"))
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(Color.orange.opacity(0.12))
            )
    }

    private func loadAPIKey() {
        apiKeyText = LLMProviderCredentialStore.apiKey(for: source.type) ?? ""
    }
}

private struct LLMModelPicker: View {
    let configuration: LLMProviderConfiguration
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var models: Result<[String], Error>?
    @State private var refreshID = 0
    private var isMagpie: Bool { configuration.provider == .magpie }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                TextField(isMagpie ? L("Search models and groups") : L("Search models"), text: $search)
                    .textFieldStyle(.roundedBorder)
                Button(L("Refresh"), systemImage: "arrow.clockwise") {
                    refreshID += 1
                }
                .labelStyle(.iconOnly)
                .disabled(models == nil)
            }
            Group {
                switch models {
                case nil:
                    ProgressView().controlSize(.small)
                case .failure(let error):
                    Text(loadErrorMessage(error))
                        .foregroundStyle(.secondary)
                case .success(let ids):
                    modelList(ids)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(12)
        .frame(width: 340, height: 280)
        .task(id: refreshID) {
            models = nil
            do {
                let ids = try await SentenceTranslationService().modelIDs(for: configuration)
                guard !Task.isCancelled else { return }
                models = .success(ids)
            } catch {
                guard !Task.isCancelled else { return }
                models = .failure(error)
            }
        }
    }

    private func loadErrorMessage(_ error: Error) -> String {
        switch error {
        case SentenceTranslationError.missingConfiguration(_, "API Key"):
            return L("Enter an API key to load models.")
        case SentenceTranslationError.providerRejected(_, 401, _),
             SentenceTranslationError.providerRejected(_, 403, _):
            return L("Check the API key and model access permissions.")
        default:
            return isMagpie
                ? L("Couldn’t load models. Check that Magpie is running and verify the base URL and gateway key.")
                : L("Couldn’t load models. Check the base URL and connection, or enter a model ID manually.")
        }
    }

    @ViewBuilder
    private func modelList(_ ids: [String]) -> some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = query.isEmpty ? ids : ids.filter { $0.localizedCaseInsensitiveContains(query) }
        if matches.isEmpty {
            let emptyMessage = isMagpie
                ? L("Enable a chat model in Magpie first.")
                : L("No models available. You can enter a model ID manually.")
            Text(ids.isEmpty ? emptyMessage : L("No matching models"))
                .foregroundStyle(.secondary)
        } else {
            List(matches, id: \.self) { id in
                Button {
                    selection = id
                    dismiss()
                } label: {
                    HStack {
                        Text(verbatim: id)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        if id == selection {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(id)
            }
            .listStyle(.plain)
        }
    }
}

// MARK: - Tooltip Support

private struct TooltipView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSView {
        let view = TooltipNSView()
        view.toolTip = text
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.toolTip = text
    }
}

private class TooltipNSView: NSView {
    override func mouseDown(with event: NSEvent) {
        // Pass through mouse events to views below
        super.mouseDown(with: event)
    }
    
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return false
    }
}

// MARK: - Image Translation Settings

struct ImageTranslationSettingsSection: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("Image Translation"))
                    .font(.headline)
                Text(L("Used when Sentence Display is set to Image Translation"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ImageTranslationProviderRow(provider: .local, settings: settings)
            ImageTranslationProviderRow(provider: .baidu, settings: settings)
        }
        .padding(.top, 4)
    }
}

private struct ImageTranslationProviderRow: View {
    let provider: ImageTranslationProvider
    @ObservedObject var settings: SettingsStore
    @State private var secretText = ""

    private var configuration: ImageTranslationProviderConfiguration {
        settings.imageTranslationProviderConfiguration(for: provider)
    }

    private var subtitle: String {
        if provider == .local { return provider.subtitle }
        if settings.localQueriesOnly { return L("Paused for on-device queries") }
        return L("Sends the previewed image to %@", configuration.destination)
    }

    private var isEnabled: Binding<Bool> {
        Binding(
            get: {
                settings.imageTranslationSource.provider == provider
                    && settings.imageTranslationSource.isEnabled
            },
            set: { isEnabled in
                settings.updateImageTranslationSource(provider: provider, isEnabled: isEnabled)
                loadSecret()
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                providerIcon
                    .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(provider.displayName)
                            .font(.system(size: 13, weight: .medium))

                        if showsMissingCredentialsBadge {
                            missingCredentialsBadge
                        }
                    }

                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Toggle(provider.displayName, isOn: isEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.vertical, 8)

            if isEnabled.wrappedValue && provider == .local {
                LocalImageEnginePicker(settings: settings)
                    .padding(.leading, 36)
            } else if isEnabled.wrappedValue {
                VStack(alignment: .leading, spacing: 8) {
                    Divider()
                        .padding(.leading, 36)

                    imageFieldRow(title: L("App ID")) {
                        TextField(
                            L("Required"),
                            text: Binding(
                                get: { configuration.appID },
                                set: { appID in
                                    settings.updateImageTranslationProviderConfiguration(
                                        for: provider,
                                        appID: appID,
                                        endpoint: configuration.endpoint
                                    )
                                }
                            )
                        )
                    }

                    imageFieldRow(title: L("V2 Access Token")) {
                        SecureField(L("Required"), text: $secretText)
                            .onChange(of: secretText) { _, newValue in
                                ImageTranslationCredentialStore.setSecret(newValue, for: provider)
                            }
                            .onAppear {
                                loadSecret()
                            }
                    }

                    imageFieldRow(title: L("Endpoint")) {
                        TextField(
                            provider.defaultEndpoint,
                            text: Binding(
                                get: { configuration.endpoint },
                                set: { endpoint in
                                    settings.updateImageTranslationProviderConfiguration(
                                        for: provider,
                                        appID: configuration.appID,
                                        endpoint: endpoint
                                    )
                                }
                            )
                        )
                    }

                    HStack(spacing: 8) {
                        Spacer()
                        Button {
                            settings.resetImageTranslationProviderConfiguration(for: provider)
                            secretText = ""
                        } label: {
                            Label(L("Reset Defaults"), systemImage: "arrow.counterclockwise")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.leading, 36)
                }
                .padding(.top, 8)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5)
        )
        .onAppear {
            loadSecret()
        }
    }

    @ViewBuilder
    private var providerIcon: some View {
        switch provider {
        case .baidu:
            Image("TTSBaidu")
                .resizable()
                .interpolation(.high)
        case .local:
            Image(systemName: "text.viewfinder")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.accentColor)
        }
    }

    private func imageFieldRow<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)

            content()
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
        }
        .padding(.leading, 36)
    }

    private var showsMissingCredentialsBadge: Bool {
        provider == .baidu && isEnabled.wrappedValue
            && (configuration.appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !ImageTranslationCredentialStore.hasSecret(for: provider))
    }

    private var missingCredentialsBadge: some View {
        Text(L("Credentials Required"))
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(Color.orange.opacity(0.12))
            )
    }

    private func loadSecret() {
        guard provider == .baidu else { return }
        secretText = ImageTranslationCredentialStore.secret(for: provider) ?? ""
    }
}

private struct LocalImageEnginePicker: View {
    @ObservedObject var settings: SettingsStore

    private typealias Engine = SentenceTranslationSource.SourceType

    var body: some View {
        let engines = settings.availableLocalImageEngines
        let engine = settings.localImageTranslationEngine
        let needsSelection = !engines.contains(engine)
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Picker(L("Text translation"), selection: $settings.localImageTranslationEngine) {
                if needsSelection {
                    Text(L("Choose a service…"))
                        .tag(engine)
                        .disabled(true)
                }
                ForEach(engines, id: \.self) { type in
                    Text(type == .native ? L("Apple Translation") : type.displayName)
                        .tag(type)
                }
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .disabled(engines.isEmpty)

            Group {
                if needsSelection {
                    Text(unavailableMessage(engines, selected: engine))
                        .foregroundStyle(.orange)
                } else if engine == .native {
                    Text(L("The image and recognized text stay on this Mac."))
                } else if let service = settings.localImageTextService {
                    if service.requiresTextConfirmation {
                        Text(L("After confirmation, only recognized text goes to %@.", service.destination))
                    } else {
                        Text(L("Recognized text is sent automatically to %@. The image stays on this Mac.", service.destination))
                    }
                    if let configuration = service.configuration {
                        Text(verbatim: "\(L("Model")) · \(configuration.model)")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if engine == .magpie {
                        Text(engine.subtitle)
                    }
                } else {
                    Text(L("Enable and configure %@ above.", engine.displayName)).foregroundStyle(.orange)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func unavailableMessage(_ engines: [Engine], selected engine: Engine) -> String {
        if settings.localQueriesOnly {
            if #unavailable(macOS 15.0) { return L("Translation requires macOS 15") }
            return engines.isEmpty
                ? L("No on-device translation service is enabled. Check System Translation in Settings > Service > Sentence.")
                : L("Choose Apple Translation for on-device image translation.")
        }
        if engines.isEmpty { return L("Enable a sentence translation service above.") }
        if #unavailable(macOS 15.0), engine == .native { return L("Requires macOS 15 or later") }
        return L("Choose an enabled service or re-enable %@ above.", engine.displayName)
    }
}
