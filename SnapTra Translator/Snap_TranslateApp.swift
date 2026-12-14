//
//  Snap_TranslateApp.swift
//  Snap Translate
//
//  Created by 杨玉杰 on 2026/1/12.
//

import AppKit
import Combine
import SwiftUI
import SwiftData
import os.log

@main
struct Snap_TranslateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings...") {
                    NSApp.sendAction(#selector(AppDelegate.openSettingsWindow), to: nil, from: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

extension ProcessInfo {
    nonisolated static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private static let logger = Logger(subsystem: "com.yelog.SnapTra-Translator", category: "AppDelegate")
    private let isRunningTests = ProcessInfo.isRunningTests
    private let modelContainer: ModelContainer
    private let modelContainerDidFallBackToMemory: Bool
    private var backgroundActivityToken: NSObjectProtocol?
    @MainActor private lazy var model: AppModel = {
        // Keep the app model and UpdateChecker on the same settings instance.
        AppModel(
            settings: SettingsStore.shared,
            modelContext: modelContainer.mainContext,
            // A failure to load the history database must not silently turn
            // explicit bookmarks into temporary, session-only records.
            favoritesInMemory: isRunningTests
        )
    }()
    private var cancellables = Set<AnyCancellable>()
    private var statusItem: NSStatusItem?
    private var settingsWindowController: SettingsWindowController?

    override init() {
        let schema = Schema([WordRecord.self])
        let persistentConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: isRunningTests)
        do {
            modelContainer = try ModelContainer(for: schema, configurations: [persistentConfiguration])
            modelContainerDidFallBackToMemory = false
        } catch {
            // Avoid crashing on disk / migration / quota failures (especially under
            // App Store sandbox). Fall back to an in-memory store so the app keeps
            // running; the user just won't have persistent learning history this
            // session. We surface this through Logger and the About screen later.
            Self.logger.error("Persistent SwiftData container failed: \(error.localizedDescription, privacy: .public). Falling back to in-memory store.")
            do {
                let memoryConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
                modelContainer = try ModelContainer(for: schema, configurations: [memoryConfiguration])
                modelContainerDidFallBackToMemory = true
            } catch {
                // If even the in-memory container can't be created, we genuinely
                // cannot continue — but log first so crash reports are actionable.
                Self.logger.fault("In-memory SwiftData container also failed: \(error.localizedDescription, privacy: .public)")
                fatalError("Failed to initialize SwiftData model container: \(error)")
            }
        }
        super.init()
    }

    private var settingsWindow: NSWindow? {
        settingsWindowController?.window
    }

    // Store menu items that need state updates
    private weak var shortcutTitleItem: NSMenuItem?
    private weak var gestureMenuItem: NSMenuItem?
    private weak var pronunciationMenuItem: NSMenuItem?
    private weak var wordPronunciationMenuItem: NSMenuItem?
    private weak var sentencePronunciationMenuItem: NSMenuItem?
    private weak var copyMenuItem: NSMenuItem?
    private weak var copyWordMenuItem: NSMenuItem?
    private weak var copySentenceMenuItem: NSMenuItem?
    private weak var continuousTranslationMenuItem: NSMenuItem?
    private weak var providerInfoMenuItem: NSMenuItem?
    #if DEBUG
    private weak var debugShowChannelMenuItem: NSMenuItem?
    #endif

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard !isRunningTests else { return }
        if model.settings.showDockIcon {
            NSApp.setActivationPolicy(.regular)
        } else {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isRunningTests else { return }

        // Keep the menu bar utility alive even when it has no visible windows.
        // `disableAutomaticTermination` blocks Cocoa's "automatic termination"
        // path; `disableSuddenTermination` is also required so the system does
        // not SIGKILL us under memory pressure / logout / idle conditions —
        // this is the dominant cause of App Store users seeing the app
        // disappear in the background.
        ProcessInfo.processInfo.disableAutomaticTermination("SnapTra Translator is a menu bar utility that must remain running")
        ProcessInfo.processInfo.disableSuddenTermination()

        // Hold a long-lived activity assertion so App Nap doesn't freeze our
        // global hotkey monitor / OCR pipeline while the app sits idle in the
        // menu bar. We pair this with `endActivity` in
        // `applicationWillTerminate`.
        backgroundActivityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "SnapTra Translator menu bar agent"
        )

        if modelContainerDidFallBackToMemory {
            Self.logger.warning("Running with in-memory SwiftData store; learning history will not persist this session.")
        }

        MemoryMonitor.shared.start()
        configureStatusItem()

        model.settings.$playWordPronunciation
            .combineLatest(model.settings.$playSentencePronunciation)
            .combineLatest(model.settings.$wordTTSProvider)
            .combineLatest(model.settings.$sentenceTTSProvider)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.updateDynamicMenuItems()
                }
            }
            .store(in: &cancellables)

        model.settings.$showMenuBarIcon
            .sink { [weak self] show in
                Task { @MainActor in
                    self?.updateStatusItemVisibility(show: show)
                }
            }
            .store(in: &cancellables)

        model.settings.$menuBarIconStyle
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.updateStatusItemImage()
                }
            }
            .store(in: &cancellables)

        model.settings.$showDockIcon
            .dropFirst()
            .sink { [weak self] show in
                Task { @MainActor in
                    self?.updateDockIconVisibility(show: show)
                }
            }
            .store(in: &cancellables)

        // Listen for language changes to update menu
        NotificationCenter.default.publisher(for: .languageChanged)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.updateMenuLanguage()
                }
            }
            .store(in: &cancellables)

        #if DEBUG
        // Listen for debugShowChannelSelector changes to refresh settings window size
        model.settings.$debugShowChannelSelector
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.refreshSettingsWindowSize()
                }
            }
            .store(in: &cancellables)
        #endif

        // Initialize localization manager with saved language
        LocalizationManager.shared.setLanguage(model.settings.appLanguage)

        // Initialize Sparkle auto-updater
        UpdateChecker.shared.initialize()
        UpdateChecker.shared.startAutoCheckIfNeeded()

        if !UserDefaults.standard.bool(forKey: AppSettingKey.hasCompletedInitialSetup) {
            // A granted permission alone does not mean a lookup worked. Keep the
            // guide available even when the app restarts after a permission grant.
            model.$overlayState
                .first(where: { ReadingGuide.hasUsableResult($0) })
                .sink { _ in
                    UserDefaults.standard.set(true, forKey: AppSettingKey.hasCompletedInitialSetup)
                }
                .store(in: &cancellables)
            showSettingsWindow()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard !isRunningTests else { return }
        model.permissions.refreshStatus()
        if #available(macOS 15.0, *), settingsWindow?.isVisible == true {
            // Recheck downloaded language packs when returning from System Settings.
            Task { _ = await model.refreshLanguageAvailabilityStatusForCurrentSettings() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let token = backgroundActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            backgroundActivityToken = nil
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NSApp.setActivationPolicy(.regular)
        if let window = settingsWindow, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            showSettingsWindow()
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window == settingsWindow else { return }
        if !model.settings.showDockIcon {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    @MainActor private func configureStatusItem() {
        guard model.settings.showMenuBarIcon else { return }
        
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = item.button {
            button.image = makeStatusBarImage()
            button.imagePosition = .imageOnly
            button.toolTip = "SnapTra Translator"
        }

        let menu = createStatusBarMenu()
        item.menu = menu

        statusItem = item
    }

    @MainActor private func updateStatusItemVisibility(show: Bool) {
        if show {
            if statusItem == nil {
                configureStatusItem()
            } else {
                updateStatusItemImage()
            }
        } else {
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
            }
        }
    }

    @MainActor private func updateStatusItemImage() {
        statusItem?.button?.image = makeStatusBarImage()
    }

    @MainActor private func createStatusBarMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        
        let titleItem = NSMenuItem(title: "SnapTra", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        shortcutTitleItem = titleItem

        let gestures = NSMenuItem(title: "", action: #selector(openSettingsWindow), keyEquivalent: "")
        gestures.target = self
        menu.addItem(gestures)
        gestureMenuItem = gestures

        menu.addItem(.separator())

        let manual = NSMenuItem(title: L("Type to Translate…"), action: #selector(openManualTranslation), keyEquivalent: "")
        manual.target = self
        menu.addItem(manual)

        let review = NSMenuItem(title: L("Review 3 Words"), action: #selector(openReview), keyEquivalent: "")
        review.target = self
        menu.addItem(review)
        menu.addItem(.separator())

        // Status section - toggle items with checkmarks
        // Continuous translation toggle
        let continuousItem = NSMenuItem(
            title: L("Continuous Translation"),
            action: #selector(toggleContinuousTranslation),
            keyEquivalent: ""
        )
        continuousItem.target = self
        menu.addItem(continuousItem)
        self.continuousTranslationMenuItem = continuousItem

        // Pronunciation submenu
        let pronunciationSubmenu = NSMenu()
        
        let wordPronunciationItem = NSMenuItem(
            title: L("Word"),
            action: #selector(toggleWordPronunciation),
            keyEquivalent: ""
        )
        wordPronunciationItem.target = self
        pronunciationSubmenu.addItem(wordPronunciationItem)
        self.wordPronunciationMenuItem = wordPronunciationItem
        
        let sentencePronunciationItem = NSMenuItem(
            title: L("Sentence"),
            action: #selector(toggleSentencePronunciation),
            keyEquivalent: ""
        )
        sentencePronunciationItem.target = self
        pronunciationSubmenu.addItem(sentencePronunciationItem)
        self.sentencePronunciationMenuItem = sentencePronunciationItem
        
        // Provider info in submenu
        let providerItem = NSMenuItem(
            title: "",
            action: nil,
            keyEquivalent: ""
        )
        providerItem.isEnabled = false
        providerItem.indentationLevel = 1
        pronunciationSubmenu.addItem(providerItem)
        self.providerInfoMenuItem = providerItem
        
        let pronunciationMenuItem = NSMenuItem(
            title: L("Pronunciation"),
            action: nil,
            keyEquivalent: ""
        )
        pronunciationMenuItem.submenu = pronunciationSubmenu
        menu.addItem(pronunciationMenuItem)
        self.pronunciationMenuItem = pronunciationMenuItem

        // Copy to Clipboard submenu
        let copySubmenu = NSMenu()

        let copyWordItem = NSMenuItem(
            title: L("Word"),
            action: #selector(toggleCopyWord),
            keyEquivalent: ""
        )
        copyWordItem.target = self
        copySubmenu.addItem(copyWordItem)
        self.copyWordMenuItem = copyWordItem

        let copySentenceItem = NSMenuItem(
            title: L("Sentence"),
            action: #selector(toggleCopySentence),
            keyEquivalent: ""
        )
        copySentenceItem.target = self
        copySubmenu.addItem(copySentenceItem)
        self.copySentenceMenuItem = copySentenceItem

        let copyMenuItem = NSMenuItem(
            title: L("Copy to Clipboard"),
            action: nil,
            keyEquivalent: ""
        )
        copyMenuItem.submenu = copySubmenu
        menu.addItem(copyMenuItem)
        self.copyMenuItem = copyMenuItem
        
        // Actions section
        // Settings
        let settingsItem = NSMenuItem(
            title: L("Settings..."),
            action: #selector(openSettingsWindow),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)
        
        // About
        let aboutItem = NSMenuItem(
            title: L("About SnapTra"),
            action: #selector(openAbout),
            keyEquivalent: ""
        )
        aboutItem.target = self
        menu.addItem(aboutItem)

        #if DEBUG
        // Debug section
        menu.addItem(.separator())

        // Debug: Show Update Channel Selector
        let debugShowChannelItem = NSMenuItem(
            title: "GitHub Release",
            action: #selector(toggleDebugShowChannelSelector),
            keyEquivalent: ""
        )
        debugShowChannelItem.target = self
        menu.addItem(debugShowChannelItem)
        self.debugShowChannelMenuItem = debugShowChannelItem
        #endif

        // Quit
        let quitItem = NSMenuItem(
            title: L("Quit"),
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
        
        // Update dynamic menu item states
        updateDynamicMenuItems()
        
        return menu
    }
    
    @MainActor private func updateDynamicMenuItems() {
        let guide = ReadingGuide(settings: model.settings)
        shortcutTitleItem?.attributedTitle = NSAttributedString(
            string: "SnapTra   ·   \(guide.key.shortcutLabel)",
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: NSColor.labelColor,
            ]
        )
        gestureMenuItem?.title = guide.summary
        gestureMenuItem?.toolTip = L("Settings...")

        // Update pronunciation submenu item states
        wordPronunciationMenuItem?.state = model.settings.playWordPronunciation ? .on : .off
        sentencePronunciationMenuItem?.state = model.settings.playSentencePronunciation ? .on : .off

        // Update copy submenu item states
        copyWordMenuItem?.state = model.settings.copyWord ? .on : .off
        copySentenceMenuItem?.state = model.settings.copySentence ? .on : .off

        // Update continuous translation menu item state (checkmark)
        continuousTranslationMenuItem?.state = model.settings.continuousTranslation ? .on : .off
        
        // Update provider info item to show both Word and Sentence providers
        let wordProvider = model.settings.speechProvider(for: .word)
        let sentenceProvider = model.settings.speechProvider(for: .sentence)
        let wordName = wordProvider == .apple ? L("System") : wordProvider.displayName
        let sentenceName = sentenceProvider == .apple ? L("System") : sentenceProvider.displayName
        let providerTitle = "\(L("Word")): \(wordName)  ·  \(L("Sentence")): \(sentenceName)"
        
        // Style the provider info with secondary color
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        providerInfoMenuItem?.attributedTitle = NSAttributedString(
            string: providerTitle,
            attributes: attributes
        )
        
        #if DEBUG
        // Update debug menu item state
        debugShowChannelMenuItem?.state = model.settings.debugShowChannelSelector ? .on : .off
        #endif
    }

    @MainActor private func updateMenuLanguage() {
        // Recreate menu with new language
        if let item = statusItem {
            let menu = createStatusBarMenu()
            item.menu = menu
        }
    }

    // MARK: - NSMenuDelegate

    @MainActor func menuWillOpen(_ menu: NSMenu) {
        // Update menu item states before showing
        updateDynamicMenuItems()
    }

    // This method is kept for compatibility but no longer used
    // When statusItem.menu is set, the system handles menu display automatically
    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {}

    @MainActor @objc private func openManualTranslation() {
        // Present after the status menu closes so the input panel keeps focus.
        DispatchQueue.main.async { [weak self] in self?.model.openManualTranslation() }
    }

    @MainActor @objc private func openReview() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            QuickReviewWindowController.show(service: self.model.learningService)
        }
    }

    @MainActor @objc private func toggleWordPronunciation() {
        model.settings.playWordPronunciation.toggle()
    }

    @MainActor @objc private func toggleSentencePronunciation() {
        model.settings.playSentencePronunciation.toggle()
    }

    @MainActor @objc private func toggleCopyWord() {
        model.settings.copyWord.toggle()
    }

    @MainActor @objc private func toggleCopySentence() {
        model.settings.copySentence.toggle()
    }

    @MainActor @objc private func toggleContinuousTranslation() {
        model.settings.continuousTranslation.toggle()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    @MainActor @objc private func openAbout() {
        openSettings(initialTab: .about)
    }

    @MainActor @objc func openSettingsWindow() {
        openSettings(initialTab: .general)
    }

    @MainActor
    private func openSettings(initialTab: SettingsTab) {
        NSApp.setActivationPolicy(.regular)
        if let window = settingsWindow, window.isVisible {
            NotificationCenter.default.post(name: .switchSettingsTab, object: initialTab)
            // Defer activation to after the status bar menu fully closes,
            // otherwise makeKeyAndOrderFront may fail while the menu is dismissing.
            DispatchQueue.main.async {
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        } else {
            showSettingsWindow(initialTab: initialTab)
        }
    }

    private func makeStatusBarImage() -> NSImage? {
        guard let sourceImage = NSImage(named: "StatusBarIcon") ?? NSApp.applicationIconImage else {
            return nil
        }

        let size = NSSize(width: 18, height: 18)
        switch model.settings.menuBarIconStyle {
        case .auto:
            guard let image = sourceImage.copy() as? NSImage else { return nil }
            image.size = size
            image.isTemplate = true
            return image
        case .black:
            return fixedStatusBarImage(from: sourceImage, color: .black, size: size)
        case .white:
            return fixedStatusBarImage(from: sourceImage, color: .white, size: size)
        }
    }

    private func fixedStatusBarImage(from sourceImage: NSImage, color: NSColor, size: NSSize) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        defer { image.unlockFocus() }

        let rect = NSRect(origin: .zero, size: size)
        sourceImage.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        color.setFill()
        rect.fill(using: .sourceAtop)
        image.isTemplate = false
        return image
    }

    @MainActor
    private func showSettingsWindow(initialTab: SettingsTab = .general) {
        if settingsWindowController != nil {
            NotificationCenter.default.post(name: .switchSettingsTab, object: initialTab)
        }
        let windowController = settingsWindowController ?? SettingsWindowController(model: model, initialTab: initialTab)
        settingsWindowController = windowController
        settingsWindow?.delegate = self
        NSApp.setActivationPolicy(.regular)
        windowController.showWindow(nil)
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @MainActor
    private func updateDockIconVisibility(show: Bool) {
        if show {
            NSApp.setActivationPolicy(.regular)
        } else {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    #if DEBUG
    @objc private func toggleDebugShowChannelSelector() {
        model.settings.debugShowChannelSelector.toggle()
        updateDynamicMenuItems()
    }

    @MainActor
    private func refreshSettingsWindowSize() {
        guard let window = settingsWindow, window.isVisible else { return }
        
        if window.contentView is NSHostingView<SettingsWindowView> {
            settingsWindowController?.close()
            settingsWindowController = nil
            showSettingsWindow(initialTab: .about)
        }
    }
    #endif

}

@MainActor
final class SettingsWindowController: NSWindowController {
    init(model: AppModel, initialTab: SettingsTab = .general) {
        let contentView = SettingsWindowView(initialTab: initialTab)
            .environmentObject(model)
        let hostingView = NSHostingView(rootView: contentView)
        let initialContentSize = SettingsWindowLayout.windowContentSize(for: initialTab)
        let initialContentRect = NSRect(origin: .zero, size: initialContentSize)
        hostingView.frame = initialContentRect

        let window = NSWindow(
            contentRect: initialContentRect,
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.title = L("Settings")
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@available(macOS 15.0, *)
class TranslationServiceWindowHolder {
    static let shared = TranslationServiceWindowHolder()
    var window: NSWindow?
    private init() {}
}
