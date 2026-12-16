import AppKit
import ApplicationServices
import Combine
import Foundation
import ScreenCaptureKit

struct PermissionStatus: Equatable {
    var screenRecording: Bool
    var accessibility: Bool
}

@MainActor
final class PermissionManager: ObservableObject {
    private var requestedScreenRecording = false
    #if DIRECT_DISTRIBUTION
    private let guide = PermissionGuide()
    #endif

    @Published private(set) var status: PermissionStatus = PermissionStatus(
        screenRecording: false,
        accessibility: false
    )

    func refreshStatus() {
        Task { await refreshStatusAsync() }
    }

    func refreshStatusAsync() async {
        let screenRecordingAllowed = await screenRecordingStatus()
        let accessibilityAllowed = accessibilityStatus()
        let refreshed = PermissionStatus(
            screenRecording: screenRecordingAllowed,
            accessibility: accessibilityAllowed
        )
        if status != refreshed {
            status = refreshed
        }
        #if DIRECT_DISTRIBUTION
        if guide.target?.isGranted(in: refreshed) == true {
            guide.stop()
        }
        #endif
    }

    func requestScreenRecording() {
        requestedScreenRecording = true
        CGRequestScreenCaptureAccess()
    }

    func requestAndOpenScreenRecording() {
        #if DIRECT_DISTRIBUTION
        // Recovery actions explicitly ask to check Settings, including after
        // an earlier denial when the system no longer presents a prompt.
        if !requestedScreenRecording { requestScreenRecording() }
        openGuide(.screenRecording)
        #else
        requestScreenRecording()
        openScreenRecordingSettings()
        refreshAfterDelay()
        #endif
    }

    func requestAccessibility() {
        activateAppForPermissionPrompt()
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func requestAndOpenAccessibility() {
        #if DIRECT_DISTRIBUTION
        openGuide(.accessibility)
        #else
        guard !accessibilityStatus() else {
            openAccessibilitySettings()
            refreshAfterDelay()
            return
        }

        requestAccessibility()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, !self.accessibilityStatus() else { return }
            self.openAccessibilitySettings()
        }
        refreshAfterDelay()
        refreshAfterDelay(seconds: 1.5)
        refreshAfterDelay(seconds: 3.0)
        #endif
    }

    #if DIRECT_DISTRIBUTION
    // Let the native prompt's own Open System Settings button take the user
    // there. When no prompt is shown the guide also offers an explicit link.
    func requestWithGuide(_ target: PermissionGuideTarget) {
        guide.stop()
        guard !target.isGranted else {
            refreshStatus()
            return
        }
        watchForGrant(target)
        switch target {
        case .screenRecording: requestScreenRecording()
        case .accessibility: requestAccessibility()
        }
    }

    func dismissGuide() {
        guide.stop()
    }

    func openGuide(_ target: PermissionGuideTarget) {
        guide.stop()
        guard !target.isGranted else {
            refreshStatus()
            return
        }
        if target == .screenRecording { requestedScreenRecording = true }
        guard openPrivacyPane(anchor: target.anchor) else {
            let alert = NSAlert()
            alert.messageText = L("Open System Settings")
            alert.informativeText = target.manualInstructions
            alert.runModal()
            return
        }
        watchForGrant(target)
    }

    private func watchForGrant(_ target: PermissionGuideTarget) {
        guide.start(target) { [weak self] in
            guard let self else { return }
            var updated = self.status
            switch target {
            case .screenRecording: updated.screenRecording = true
            case .accessibility: updated.accessibility = true
            }
            if self.status != updated { self.status = updated }
        }
    }
    #else
    func openScreenRecordingSettings() {
        openPrivacyPane(anchor: "Privacy_ScreenCapture")
    }

    func openAccessibilitySettings() {
        openPrivacyPane(anchor: "Privacy_Accessibility")
    }
    #endif

    @discardableResult
    private func openPrivacyPane(anchor: String) -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + anchor) else { return false }
        return NSWorkspace.shared.open(url)
    }

    private func screenRecordingStatus() async -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }
        // A ScreenCaptureKit probe can show an authorization prompt. Only use
        // this fallback after the user has explicitly chosen screen lookup.
        guard requestedScreenRecording else { return false }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else {
                return false
            }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let configuration = SCStreamConfiguration()
            configuration.width = 1
            configuration.height = 1
            configuration.queueDepth = 1
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
            _ = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            return true
        } catch {
            return false
        }
    }

    private func accessibilityStatus() -> Bool {
        AXIsProcessTrusted()
    }

    private func activateAppForPermissionPrompt() {
        NSApp.activate(ignoringOtherApps: true)
    }

    private func refreshAfterDelay(seconds: TimeInterval = 0.6) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.refreshStatus()
        }
    }
}
