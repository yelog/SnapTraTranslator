#if DIRECT_DISTRIBUTION || DEBUG
import AppKit
import ApplicationServices

enum PermissionGuideTarget: Hashable {
    case screenRecording
    case accessibility

    var anchor: String {
        switch self {
        case .screenRecording: "Privacy_ScreenCapture"
        case .accessibility: "Privacy_Accessibility"
        }
    }

    var manualInstructions: String {
        L("In System Settings, go to Privacy & Security → %@ and enable SnapTra Translator.", destination().title)
    }

    func isGranted(in status: PermissionStatus) -> Bool {
        switch self {
        case .screenRecording: status.screenRecording
        case .accessibility: status.accessibility
        }
    }

    // Only non-prompting checks belong in the guide's polling loop.
    nonisolated var isGranted: Bool {
        switch self {
        case .screenRecording: CGPreflightScreenCaptureAccess()
        case .accessibility: AXIsProcessTrusted()
        }
    }

    func destination(
        on version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> PermissionGuideDestination {
        let usesPicker = version.majorVersion > 27 || (version.majorVersion == 27 && version.minorVersion >= 3)
        switch self {
        case .screenRecording:
            return usesPicker ? .recordingPicker : .recordingList
        case .accessibility:
            if usesPicker { return .appSelection }
            return version.majorVersion >= 27 ? .deviceControl : .accessibility
        }
    }
}

enum PermissionGuideDestination {
    case recordingList, recordingPicker, accessibility, deviceControl, appSelection

    var title: String {
        switch self {
        case .recordingList, .recordingPicker: L("Screen & System Audio Recording")
        case .accessibility: L("Accessibility")
        case .deviceControl: L("Device Control and Data Access")
        case .appSelection: L("System & App Protection Override")
        }
    }

    var instructions: String {
        switch self {
        case .recordingList, .accessibility, .deviceControl:
            L("Turn on SnapTra in %@. If it’s missing, drag the icon into the list or click +.", title)
        case .recordingPicker:
            L("Turn on SnapTra in %@. If it’s missing, click + and drag the icon into the file picker.", title)
        case .appSelection:
            L("In %@, click + to add SnapTra and choose the apps you want to translate from.", title)
        }
    }
}

/// A single, short-lived guide. System Settings is a different process, so
/// neither child-window attachment nor AX window notifications are available
/// to an app that is still asking for permission.
@MainActor
final class PermissionGuide {
    private var tracking: Task<Void, Never>?
    private var panel: PermissionGuidePanel?
    private(set) var target: PermissionGuideTarget?
    private let preflight: (PermissionGuideTarget) -> Bool

    init(preflight: @escaping (PermissionGuideTarget) -> Bool = { $0.isGranted }) {
        self.preflight = preflight
    }

    func start(_ target: PermissionGuideTarget, onGrant: @escaping () -> Void) {
        stop()
        self.target = target
        tracking = Task { [weak self] in
            let start = ContinuousClock.now
            var nextCheck = start
            var lastActive: ContinuousClock.Instant?
            while !Task.isCancelled, let self {
                let now = ContinuousClock.now
                if now - start >= .seconds(120) || (lastActive == nil && now - start >= .seconds(15)) {
                    self.stop()
                    return
                }
                if now >= nextCheck {
                    if self.preflight(target) {
                        self.stop()
                        onGrant()
                        return
                    }
                    nextCheck = now + .milliseconds(500)
                }

                let front = NSWorkspace.shared.frontmostApplication
                var interval = Duration.milliseconds(250)
                if let front, front.bundleIdentifier == "com.apple.systempreferences" {
                    lastActive = now
                    if self.panel?.ignoresMouseEvents != true {
                        let pid = front.processIdentifier
                        let bounds = await Self.settingsBounds(pid: pid)
                        guard !Task.isCancelled else { return }
                        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                            self.placePanel(for: target, bounds: bounds)
                        }
                        // Track a window drag closely without scanning at that rate while idle.
                        interval = NSEvent.pressedMouseButtons & 1 == 1 ? .milliseconds(33) : .milliseconds(160)
                    }
                } else {
                    if self.panel?.isVisible == true { self.panel?.orderOut(nil) }
                    // Authentication can briefly take focus away from Settings.
                    if let lastActive, front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
                        || now - lastActive > .seconds(5) {
                        self.stop()
                        return
                    }
                }
                do {
                    try await Task.sleep(for: interval)
                } catch { return }
            }
        }
    }

    func stop() {
        tracking?.cancel()
        tracking = nil
        target = nil
        panel?.close()
        panel = nil
    }

    private func placePanel(for target: PermissionGuideTarget, bounds: CGRect?) {
        guard let bounds, let primary = NSScreen.screens.first else {
            if panel?.isVisible == true { panel?.orderOut(nil) }
            return
        }
        let settingsFrame = CGRect(
            x: bounds.minX, y: primary.frame.maxY - bounds.maxY,
            width: bounds.width, height: bounds.height
        )
        if panel == nil {
            panel = PermissionGuidePanel(destination: target.destination()) { [weak self] in self?.stop() }
        }
        guard let panel, !panel.ignoresMouseEvents else { return }
        panel.follow(settingsFrame, visibleFrames: NSScreen.screens.map(\.visibleFrame))
    }

    @concurrent
    private static func settingsBounds(pid: pid_t) async -> CGRect? {
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return nil }
        return mainWindowBounds(in: windows, pid: pid)
    }

    // Do not rely on window titles. They can be redacted before screen recording
    // is granted. Prefer the main window over small popovers and sheets.
    nonisolated static func mainWindowBounds(in windows: [[String: Any]], pid: pid_t) -> CGRect? {
        var largest: CGRect?
        for info in windows {
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                  info[kCGWindowLayer as String] as? Int == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: raw as CFDictionary),
                  rect.width >= 400, rect.height >= 300 else { continue }
            if let largest, largest.width * largest.height >= rect.width * rect.height { continue }
            largest = rect
        }
        return largest
    }
}
#endif
