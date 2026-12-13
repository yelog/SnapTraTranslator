import AppKit
import Carbon
import XCTest
@testable import SnapTra_Translator

final class HotkeyManagerTests: XCTestCase {
    func testFirstPressTriggersImmediately() {
        var stateMachine = HotkeyGestureStateMachine()

        let events = stateMachine.handlePress(now: Date())

        XCTAssertEqual(events, [.trigger])
    }

    func testShortTapDelaysReleaseForDoubleTapWindow() {
        var stateMachine = HotkeyGestureStateMachine()
        let start = Date()

        _ = stateMachine.handlePress(now: start)
        let resolution = stateMachine.handleRelease(now: start.addingTimeInterval(0.08))

        XCTAssertEqual(resolution, .delayed(0.25, .tap))
    }

    func testSecondPressWithinWindowEmitsDoubleTapWithoutNewTrigger() {
        var stateMachine = HotkeyGestureStateMachine()
        let start = Date()

        _ = stateMachine.handlePress(now: start)
        _ = stateMachine.handleRelease(now: start.addingTimeInterval(0.08))
        let events = stateMachine.handlePress(now: start.addingTimeInterval(0.16))

        XCTAssertEqual(events, [.doubleTap])
    }

    func testExpiredTapWindowReleasesBeforeNextTrigger() {
        var stateMachine = HotkeyGestureStateMachine()
        let start = Date()

        _ = stateMachine.handlePress(now: start)
        _ = stateMachine.handleRelease(now: start.addingTimeInterval(0.08))
        let events = stateMachine.handlePress(now: start.addingTimeInterval(0.40))

        XCTAssertEqual(events, [.release, .trigger])
    }

    func testDoubleTapSecondQuickReleaseBecomesPersistent() {
        var stateMachine = HotkeyGestureStateMachine()
        let start = Date()

        _ = stateMachine.handlePress(now: start)
        _ = stateMachine.handleRelease(now: start.addingTimeInterval(0.08))
        _ = stateMachine.handlePress(now: start.addingTimeInterval(0.16))
        let resolution = stateMachine.handleRelease(now: start.addingTimeInterval(0.24))

        XCTAssertEqual(resolution, .persistent)
    }

    func testDoubleTapSecondLongHoldStillReleasesNormally() {
        var stateMachine = HotkeyGestureStateMachine()
        let start = Date()

        _ = stateMachine.handlePress(now: start)
        _ = stateMachine.handleRelease(now: start.addingTimeInterval(0.08))
        _ = stateMachine.handlePress(now: start.addingTimeInterval(0.16))
        let resolution = stateMachine.handleRelease(now: start.addingTimeInterval(1.30))

        XCTAssertEqual(resolution, .immediate(.hold))
    }

    func testLongPressReleaseEmitsImmediateRelease() {
        var stateMachine = HotkeyGestureStateMachine()
        let start = Date()

        _ = stateMachine.handlePress(now: start)
        let resolution = stateMachine.handleRelease(now: start.addingTimeInterval(0.30))

        XCTAssertEqual(resolution, .immediate(.hold))
    }

    func testResetAllowsFreshPressAfterLostRelease() {
        var stateMachine = HotkeyGestureStateMachine()
        let start = Date()

        _ = stateMachine.handlePress(now: start)
        stateMachine.reset()
        let events = stateMachine.handlePress(now: start.addingTimeInterval(2.0))

        XCTAssertEqual(events, [.trigger])
    }

    @MainActor
    func testRejectedModifierCombinationDoesNotTriggerOnRelease() throws {
        let manager = HotkeyManager()
        manager.start(singleKey: .rightOption)
        defer { manager.stop() }
        var triggerCount = 0
        manager.onTrigger = { triggerCount += 1 }
        let start = Date()
        let command = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELCMDKEYMASK)).union(.command)
        let option = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK)).union(.option)

        manager.handleFlagsChanged(try modifierEvent(keyCode: 55, flags: command), now: start)
        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: command.union(option)), now: start)
        manager.handleFlagsChanged(try modifierEvent(keyCode: 55, flags: option), now: start)
        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: []), now: start)
        XCTAssertEqual(triggerCount, 0)

        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: option), now: start.addingTimeInterval(1))
        XCTAssertEqual(triggerCount, 1)
    }

    @MainActor
    func testRightOptionReleaseIsRecognizedWhileLeftOptionRemainsDown() throws {
        let manager = HotkeyManager()
        manager.start(singleKey: .rightOption)
        defer { manager.stop() }
        var doubleTapCount = 0
        var persistentReleaseCount = 0
        manager.onDoubleTap = { doubleTapCount += 1 }
        manager.onPersistentRelease = { persistentReleaseCount += 1 }
        let start = Date()
        let left = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELALTKEYMASK)).union(.option)
        let both = left.union(NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK)))

        manager.handleFlagsChanged(try modifierEvent(keyCode: 58, flags: left), now: start)
        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: both), now: start)
        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: left), now: start.addingTimeInterval(0.08))
        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: both), now: start.addingTimeInterval(0.16))
        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: left), now: start.addingTimeInterval(0.24))

        XCTAssertEqual(doubleTapCount, 1)
        XCTAssertEqual(persistentReleaseCount, 1)
    }

    @MainActor
    func testReleaseAfterResetDoesNotStartLookup() throws {
        let manager = HotkeyManager()
        manager.start(singleKey: .rightOption)
        defer { manager.stop() }
        var triggerCount = 0
        manager.onTrigger = { triggerCount += 1 }
        let option = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK)).union(.option)

        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: option))
        manager.resetState()
        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: []))
        XCTAssertEqual(triggerCount, 1)

        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: option))
        XCTAssertEqual(triggerCount, 2)
    }

    @MainActor
    func testDuplicatePressDoesNotBecomeReleaseOrDoubleTap() throws {
        let manager = HotkeyManager()
        manager.start(singleKey: .rightOption)
        defer { manager.stop() }
        var triggerCount = 0
        var doubleTapCount = 0
        manager.onTrigger = { triggerCount += 1 }
        manager.onDoubleTap = { doubleTapCount += 1 }
        let option = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK)).union(.option)
        let event = try modifierEvent(keyCode: 61, flags: option)

        for _ in 0..<3 {
            manager.handleFlagsChanged(event)
        }

        XCTAssertEqual(triggerCount, 1)
        XCTAssertEqual(doubleTapCount, 0)
    }

    @MainActor
    func testRejectedCombinationDoesNotSuppressPendingTapRelease() async throws {
        let manager = HotkeyManager()
        manager.start(singleKey: .rightOption)
        defer { manager.stop() }
        let released = expectation(description: "Standalone tap is released during a modifier combination")
        manager.onTapRelease = { released.fulfill() }
        let start = Date()
        let option = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK)).union(.option)
        let command = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELCMDKEYMASK)).union(.command)

        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: option), now: start)
        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: []), now: start.addingTimeInterval(0.08))
        manager.handleFlagsChanged(try modifierEvent(keyCode: 55, flags: command), now: start.addingTimeInterval(0.10))
        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: command.union(option)), now: start.addingTimeInterval(0.12))

        await fulfillment(of: [released], timeout: 2)
    }

    @MainActor
    func testContinuousLookupStopsBeforeDelayedReleaseCallback() throws {
        let option = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK)).union(.option)
        for duration in [0.08, 0.30] {
            var pendingRelease: DispatchWorkItem?
            let manager = HotkeyManager { workItem, _ in pendingRelease = workItem }
            manager.start(singleKey: .rightOption)
            defer { manager.stop() }
            let start = Date()

            manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: option), now: start)
            XCTAssertTrue(manager.isHotkeyHeld)
            manager.handleFlagsChanged(
                try modifierEvent(keyCode: 61, flags: []),
                now: start.addingTimeInterval(duration)
            )
            XCTAssertNotNil(pendingRelease)
            XCTAssertFalse(manager.isHotkeyHeld)
        }
    }

    @MainActor
    func testConsumedHeldGestureDoesNotReleaseAndAllowsNextPress() throws {
        var scheduledWorkItems: [DispatchWorkItem] = []
        let manager = HotkeyManager { workItem, _ in
            scheduledWorkItems.append(workItem)
        }
        manager.start(singleKey: .rightOption)
        defer { manager.stop() }
        var triggerCount = 0
        var releaseCount = 0
        manager.onTrigger = { triggerCount += 1 }
        manager.onRelease = { releaseCount += 1 }
        let option = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK)).union(.option)

        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: option))
        XCTAssertEqual(triggerCount, 1)
        manager.consumeCurrentGesture()
        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: []))

        XCTAssertEqual(releaseCount, 0)
        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: option))
        XCTAssertEqual(triggerCount, 2)
        XCTAssertTrue(scheduledWorkItems.isEmpty)
    }

    @MainActor
    func testConsumedGestureInvalidatesAlreadyScheduledRelease() throws {
        var scheduledWorkItems: [DispatchWorkItem] = []
        let manager = HotkeyManager { workItem, _ in
            scheduledWorkItems.append(workItem)
        }
        manager.start(singleKey: .rightOption)
        defer { manager.stop() }
        var releaseCount = 0
        manager.onRelease = { releaseCount += 1 }
        let option = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK)).union(.option)
        let start = Date()

        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: option), now: start)
        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: []), now: start.addingTimeInterval(0.30))
        XCTAssertEqual(scheduledWorkItems.count, 1)

        manager.consumeCurrentGesture()
        scheduledWorkItems[0].perform()

        XCTAssertEqual(releaseCount, 0)
    }

    @MainActor
    func testModifierObserverCanConsumeReleaseScheduledBySameEvent() throws {
        var scheduledWorkItems: [DispatchWorkItem] = []
        let manager = HotkeyManager { workItem, _ in
            scheduledWorkItems.append(workItem)
        }
        manager.start(singleKey: .rightOption)
        defer { manager.stop() }
        var releaseCount = 0
        manager.onRelease = { releaseCount += 1 }
        manager.onModifierFlagsChanged = { [weak manager] _ in
            manager?.consumeCurrentRelease()
        }
        let option = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK)).union(.option)
        let start = Date()

        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: option), now: start)
        manager.handleFlagsChanged(try modifierEvent(keyCode: 61, flags: []), now: start.addingTimeInterval(0.30))

        XCTAssertEqual(scheduledWorkItems.count, 1)
        scheduledWorkItems[0].perform()
        XCTAssertEqual(releaseCount, 0)
    }

    @MainActor
    func testModifierChangesAreObservedEvenForOtherPhysicalKeys() throws {
        let manager = HotkeyManager()
        manager.start(singleKey: .rightOption)
        defer { manager.stop() }
        var observedFlags: [NSEvent.ModifierFlags] = []
        manager.onModifierFlagsChanged = { observedFlags.append($0) }
        let command = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELCMDKEYMASK)).union(.command)

        manager.handleFlagsChanged(try modifierEvent(keyCode: 55, flags: command))

        XCTAssertEqual(observedFlags, [command])
    }

    @MainActor
    func testLetterPressedAfterModifierCancelsTapAndDoubleTap() throws {
        var count: UInt32 = 10
        let manager = HotkeyManager(keyDownCount: { count })
        manager.start(singleKey: .leftCommand)
        defer { manager.stop() }
        var events = [String]()
        manager.onTrigger = { events.append("down") }
        manager.onTapRelease = { events.append("tap") }
        manager.onRelease = { events.append("release") }
        manager.onDoubleTap = { events.append("double") }
        let command = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELCMDKEYMASK)).union(.command)
        let start = Date()
        manager.handleFlagsChanged(try modifierEvent(keyCode: 55, flags: command), now: start)
        count += 1
        manager.handleFlagsChanged(try modifierEvent(keyCode: 55, flags: []), now: start.addingTimeInterval(0.08))
        manager.handleFlagsChanged(try modifierEvent(keyCode: 55, flags: command), now: start.addingTimeInterval(0.15))
        XCTAssertEqual(events, ["down", "release", "down"])
    }

    private func modifierEvent(keyCode: UInt16, flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .flagsChanged,
            location: .zero,
            modifierFlags: flags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: keyCode
        ))
    }
}

@MainActor
final class ContinuousLookupTests: XCTestCase {
    func testSelectionOnlyYieldsToAnotherKnownExternalWindow() {
        func shouldLeave(from source: Int?, to target: Int?) -> Bool {
            ContinuousLookupPolicy.shouldLeaveSelection(
                sourceWindowNumber: source,
                currentWindowNumber: target,
                isPinned: false,
                isTrackingMenu: false,
                isReplacing: false
            )
        }

        XCTAssertTrue(shouldLeave(from: 40, to: 41))
        XCTAssertFalse(shouldLeave(from: 40, to: 40))
        XCTAssertFalse(shouldLeave(from: nil, to: 41))
        XCTAssertFalse(shouldLeave(from: 40, to: nil))
    }

    func testPanelInteractionsKeepTheSelectionWithoutHitTesting() {
        func unexpectedWindowProbe() -> Int? {
            XCTFail("Should not probe underlying windows during panel interaction")
            return 41
        }

        for (pinned, menu, replacing) in [(true, false, false), (false, true, false), (false, false, true)] {
            XCTAssertFalse(ContinuousLookupPolicy.shouldLeaveSelection(
                sourceWindowNumber: 40,
                currentWindowNumber: unexpectedWindowProbe(),
                isPinned: pinned,
                isTrackingMenu: menu,
                isReplacing: replacing
            ))
        }
    }
}

@MainActor
final class ReadingGuideTests: XCTestCase {
    func testGestureSummaryFollowsTheCurrentHotkeyAndEnabledActions() throws {
        let suite = "ReadingGuideTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        let initial = ReadingGuide(settings: settings)
        XCTAssertEqual(initial.key.shortcutLabel, "\(L("Left Control")) ⌃")
        XCTAssertEqual(initial.summary, [L("Tap to keep"), L("Hold to scan"), L("Double-tap to select")].joined(separator: " · "))
        XCTAssertEqual(initial.practiceHint, L("Point to charge and tap %@.", SingleKey.leftControl.title))
        XCTAssertEqual(initial.nextStep, L("Next, double-tap %@ and select a line to translate.", SingleKey.leftControl.title))

        settings.singleKey = .rightOption
        settings.keepWordOverlayAfterTap = false
        settings.continuousTranslation = false
        settings.doubleTapSentenceTranslationMode = .cursorParagraph
        let changed = ReadingGuide(settings: settings)
        XCTAssertEqual(changed.key.shortcutLabel, "\(L("Right Option")) ⌥")
        XCTAssertEqual(changed.practiceHint, L("Point to charge and hold %@.", SingleKey.rightOption.title))
        XCTAssertEqual(changed.summary, [L("Hold to look up"), L("Double-tap for paragraph")].joined(separator: " · "))
        XCTAssertEqual(changed.nextStep, L("Next, point to a paragraph and double-tap %@.", SingleKey.rightOption.title))

        settings.singleKey = .fn
        settings.ocrSentenceTranslationEnabled = false
        let holdOnly = ReadingGuide(settings: settings)
        XCTAssertEqual(holdOnly.key.shortcutLabel, "Fn")
        XCTAssertEqual(holdOnly.summary, L("Hold to look up"))
        XCTAssertNil(holdOnly.nextStep)
    }

    func testWordCompletionRequiresATranslationOrDefinition() {
        var word = OverlayContent(
            word: "charge",
            phonetic: nil,
            primaryTranslationState: .loading,
            usesCompactPrimaryTranslationStyle: false
        )
        for state in [OverlayPrimaryTranslationState.loading, .empty, .failed("offline"),
                      .ready("  ", isFallback: false), .ready("charge", isFallback: false)] {
            word.primaryTranslationState = state
            XCTAssertFalse(ReadingGuide.hasUsableResult(.result(word)))
        }
        word.primaryTranslationState = .ready("充电", isFallback: false)
        XCTAssertTrue(ReadingGuide.hasUsableResult(.result(word)))

        word.primaryTranslationState = .ready("charge", isFallback: false)
        let entry = DictionaryEntry(
            word: "charge",
            phonetic: nil,
            definitions: [.init(partOfSpeech: "v.", field: nil, meaning: "to supply power", translation: nil, examples: [])],
            source: .systemDictionary,
            synonyms: []
        )
        word.dictionarySections = [.init(sourceType: .system, state: .ready(entry))]
        XCTAssertTrue(ReadingGuide.hasUsableResult(.result(word)))
    }

    func testGuideIgnoresBlankErrorsAndIncompleteParagraphs() {
        for state in [OverlayState.idle, .noWord, .loading(nil), .paragraphLoading, .error("denied")] {
            XCTAssertFalse(ReadingGuide.hasUsableResult(state))
        }
        var paragraph = ParagraphOverlayContent(
            originalText: "Please charge the battery.",
            translationState: .failed("missing language pack"),
            serviceResults: [.init(sourceType: .youdao, modelName: nil, state: .ready("请"))]
        )
        XCTAssertFalse(ReadingGuide.hasUsableResult(.paragraphResult(paragraph)))
        paragraph.serviceResults[0].state = .ready("请给电池充电。")
        paragraph.serviceResults[0].isComplete = true
        XCTAssertTrue(ReadingGuide.hasUsableResult(.paragraphResult(paragraph)))
        paragraph.serviceResults = []
        paragraph.translationState = .ready("请给电池充电。")
        XCTAssertTrue(ReadingGuide.hasUsableResult(.paragraphResult(paragraph)))
        paragraph.isManualTextEntry = true
        XCTAssertFalse(ReadingGuide.hasUsableResult(.paragraphResult(paragraph)))
        paragraph.isManualTextEntry = false
        paragraph.isManualInputFallback = true
        XCTAssertFalse(ReadingGuide.hasUsableResult(.paragraphResult(paragraph)))
    }
}
