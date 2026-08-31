import AppKit
import Combine
import CoreAudio
@testable import FluidVoice_Debug
import Foundation
import XCTest

final class HotkeyShortcutTests: XCTestCase {
    private let legacyHotkeyShortcutKey = "HotkeyShortcutKey"
    private let primaryDictationShortcutsKey = "PrimaryDictationShortcuts"
    private let pasteLastTranscriptionShortcutKey = "PasteLastTranscriptionHotkeyShortcut"
    private let pasteLastTranscriptionEnabledKey = "PasteLastTranscriptionShortcutEnabled"
    private let microphoneSelectionModeKey = "MicrophoneSelectionMode"
    private let preferredInputDeviceUIDKey = "PreferredInputDeviceUID"
    private let appOnlyMicMigrationVersionKey = "AppOnlyMicrophoneSelectionMigrationVersion"
    private let outputSelectionModeKey = "OutputSelectionMode"
    private let preferredOutputDeviceUIDKey = "PreferredOutputDeviceUID"
    private let onboardingCompletedKey = "OnboardingCompleted"
    private let experimentalDirectAudioCaptureEnabledKey = "ExperimentalDirectAudioCaptureEnabled"
    private let gaavLowercaseFirstLetterEnabledKey = "GAAVLowercaseFirstLetterEnabled"
    private let contextAwareCapitalizationEnabledKey = "ContextAwareCapitalizationEnabled"
    private let continuousDictationSpacingEnabledKey = "ContinuousDictationSpacingEnabled"

    @MainActor
    func testBottomOverlayRapidStopStartStopDoesNotDropFinalHide() async {
        let audioPublisher = Just(CGFloat.zero).eraseToAnyPublisher()
        let controller = BottomOverlayWindowController.shared

        controller.prepare()
        await Task.yield()
        controller.show(audioPublisher: audioPublisher, mode: .dictation)
        controller.hide()
        controller.show(audioPublisher: audioPublisher, mode: .dictation)
        let outcome = await controller.hideAndWait()

        XCTAssertEqual(outcome, .hidden)
        XCTAssertFalse(NotchContentState.shared.isBottomOverlayPresented)
    }

    @MainActor
    func testBottomOverlayReportsWhenRapidRestartSupersedesHide() async {
        let audioPublisher = Just(CGFloat.zero).eraseToAnyPublisher()
        let controller = BottomOverlayWindowController.shared

        controller.prepare()
        await Task.yield()
        controller.show(audioPublisher: audioPublisher, mode: .dictation)
        let hideTask = Task { @MainActor in
            await controller.hideAndWait()
        }
        await Task.yield()
        controller.show(audioPublisher: audioPublisher, mode: .dictation)

        let hideOutcome = await hideTask.value
        XCTAssertEqual(hideOutcome, .superseded)
        XCTAssertTrue(NotchContentState.shared.isBottomOverlayPresented)
        _ = await controller.hideAndWait()
    }

    func testCoreAudioFrameCountUsesActualBufferChannelLayout() {
        XCTAssertEqual(fv_core_audio_buffer_frame_count(512 * 4, 4, 1), 512)
        XCTAssertEqual(fv_core_audio_buffer_frame_count(512 * 8, 4, 2), 512)
        XCTAssertEqual(fv_core_audio_buffer_frame_count(512 * 12, 4, 3), 512)

        // Three non-interleaved buffers each contain one channel and must each
        // report 512 frames, never the 170-frame failure observed in the field.
        for _ in 0..<3 {
            XCTAssertEqual(fv_core_audio_buffer_frame_count(512 * 4, 4, 1), 512)
        }
    }

    func testShortAudioSilenceGateRejectsOnlyClearShortSilence() {
        let silence = [Float](repeating: 0.0005, count: 16_000)
        let silenceAssessment = ASRService.assessShortAudioSilence(silence)
        XCTAssertTrue(silenceAssessment.isEligible)
        XCTAssertTrue(silenceAssessment.shouldSkipTranscription)

        var quietSpeech = [Float](repeating: 0.0005, count: 16_000)
        for index in 4000..<4320 {
            quietSpeech[index] = index.isMultiple(of: 2) ? 0.012 : -0.012
        }
        let quietSpeechAssessment = ASRService.assessShortAudioSilence(quietSpeech)
        XCTAssertTrue(quietSpeechAssessment.isEligible)
        XCTAssertFalse(quietSpeechAssessment.shouldSkipTranscription)

        let longSilence = [Float](repeating: 0, count: 64_001)
        let longAssessment = ASRService.assessShortAudioSilence(longSilence)
        XCTAssertFalse(longAssessment.isEligible)
        XCTAssertFalse(longAssessment.shouldSkipTranscription)
    }

    func testShortAudioSilenceGateFailsOpenForInvalidSamples() {
        var samples = [Float](repeating: 0, count: 8000)
        samples[100] = .nan

        let assessment = ASRService.assessShortAudioSilence(samples)

        XCTAssertTrue(assessment.isEligible)
        XCTAssertFalse(assessment.shouldSkipTranscription)
    }

    func testShortAudioSilenceGateRunsOnlyWhenEnabledForUnrecognizedDictation() {
        XCTAssertFalse(ASRService.shouldAssessShortAudioSilence(
            isEnabled: false,
            useDictionaryTrainingPath: false,
            hasRecognizedStreamingPreview: false
        ))
        XCTAssertFalse(ASRService.shouldAssessShortAudioSilence(
            isEnabled: true,
            useDictionaryTrainingPath: true,
            hasRecognizedStreamingPreview: false
        ))
        XCTAssertFalse(ASRService.shouldAssessShortAudioSilence(
            isEnabled: true,
            useDictionaryTrainingPath: false,
            hasRecognizedStreamingPreview: true
        ))
        XCTAssertTrue(ASRService.shouldAssessShortAudioSilence(
            isEnabled: true,
            useDictionaryTrainingPath: false,
            hasRecognizedStreamingPreview: false
        ))
    }

    @MainActor
    func testSilentRecordingSettingRoundTripsAndOlderBackupsStillDecode() async throws {
        let settingsStore = SettingsStore.shared
        let originalValue = settingsStore.skipSilentRecordingsEnabled
        defer { settingsStore.skipSilentRecordingsEnabled = originalValue }

        settingsStore.skipSilentRecordingsEnabled = true
        let document = await BackupService.shared.makeBackupDocument()
        XCTAssertEqual(document.settings.skipSilentRecordingsEnabled, true)

        let encoded = try BackupService.shared.encode(document)
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var settings = try XCTUnwrap(root["settings"] as? [String: Any])
        settings.removeValue(forKey: "skipSilentRecordingsEnabled")
        root["settings"] = settings

        let legacyData = try JSONSerialization.data(withJSONObject: root)
        let decoded = try BackupService.shared.decode(legacyData)
        XCTAssertNil(decoded.settings.skipSilentRecordingsEnabled)
    }

    @MainActor
    func testSystemModeBackupRestoresSystemSelection() async throws {
        let document = await BackupService.shared.makeBackupDocument()

        try self.withRestoredDefaults(keys: [
            self.microphoneSelectionModeKey,
            self.preferredInputDeviceUIDKey,
            self.appOnlyMicMigrationVersionKey,
        ]) {
            SettingsStore.shared.appMicSelectionMigrationVersion = 1
            let encoded = try BackupService.shared.encode(document)
            var root = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            var settings = try XCTUnwrap(root["settings"] as? [String: Any])
            settings["microphoneSelectionMode"] = SettingsStore.MicrophoneSelectionMode.system.rawValue
            settings["preferredInputDeviceUID"] = "legacy-system-mic"
            root["settings"] = settings
            let backup = try BackupService.shared.decode(JSONSerialization.data(withJSONObject: root))

            SettingsStore.shared.restore(from: backup.settings)

            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "legacy-system-mic")
            XCTAssertEqual(SettingsStore.shared.microphoneSelectionMode, .system)
            XCTAssertEqual(SettingsStore.shared.appMicSelectionMigrationVersion, 1)
        }
    }

    @MainActor
    func testAppOnlyBackupKeepsCompletedMicrophoneMigration() async {
        let document = await BackupService.shared.makeBackupDocument()

        self.withRestoredDefaults(keys: [self.appOnlyMicMigrationVersionKey]) {
            SettingsStore.shared.appMicSelectionMigrationVersion = 1

            SettingsStore.shared.restore(from: document.settings)

            XCTAssertEqual(SettingsStore.shared.appMicSelectionMigrationVersion, 1)
        }
    }

    // MARK: - Smart Capitalization supersedes Lowercase First Letter

    @MainActor
    func testSmartCapitalizationOverridesLowercaseFirstLetterAtSentenceStart() {
        self.withCapitalizationDefaults(lowercaseFirst: true, smartCaps: true) {
            // Smart Capitalization owns the first letter, so the GAAV lowercase pass stands down.
            let afterGAAV = ASRService.applyGAAVFormatting("Hello there")
            XCTAssertEqual(afterGAAV, "Hello there")

            let final = ASRService.applyContinuousDictationFormatting(afterGAAV, precedingText: "")
            XCTAssertEqual(final, "Hello there")
        }
    }

    @MainActor
    func testLowercaseFirstLetterStillAppliesWhenSmartCapitalizationIsOff() {
        self.withCapitalizationDefaults(lowercaseFirst: true, smartCaps: false) {
            XCTAssertEqual(ASRService.applyGAAVFormatting("Hello there"), "hello there")
        }
    }

    @MainActor
    func testSmartCapitalizationCapitalizesInAnEmptyField() {
        self.withCapitalizationDefaults(lowercaseFirst: false, smartCaps: true) {
            let final = ASRService.applyContinuousDictationFormatting("hello there", precedingText: "")
            XCTAssertEqual(final, "Hello there")
        }
    }

    @MainActor
    func testSmartCapitalizationCapitalizesAfterSentenceEndingPunctuation() {
        self.withCapitalizationDefaults(lowercaseFirst: false, smartCaps: true) {
            let final = ASRService.applyContinuousDictationFormatting(
                "hello there",
                precedingText: "Done already."
            )
            XCTAssertEqual(final, "Hello there")
        }
    }

    @MainActor
    func testSmartCapitalizationLowercasesMidSentence() {
        self.withCapitalizationDefaults(lowercaseFirst: false, smartCaps: true) {
            let final = ASRService.applyContinuousDictationFormatting(
                "Hello there",
                precedingText: "some existing words"
            )
            XCTAssertEqual(final, "hello there")
        }
    }

    @MainActor
    func testSmartCapitalizationLeavesTextAloneWhenTheFieldCannotBeRead() {
        self.withCapitalizationDefaults(lowercaseFirst: true, smartCaps: true) {
            XCTAssertEqual(
                ASRService.applyContinuousDictationFormatting("Hello there", precedingText: nil),
                "Hello there"
            )
            XCTAssertEqual(
                ASRService.applyContinuousDictationFormatting("hello there", precedingText: nil),
                "hello there"
            )
        }
    }

    // MARK: - Smart Capitalization context rules

    @MainActor
    func testAbbreviationsAndEllipsesAreNotSentenceEnds() {
        for preceding in ["for example e.g.", "coffee, tea, etc.", "spoke with Dr.", "trailing off..."] {
            XCTAssertEqual(
                ASRService.smartCapitalizationDecision(before: preceding, after: ""),
                .lowercase,
                "\"\(preceding)\" should read as mid-sentence"
            )
        }
        XCTAssertEqual(
            ASRService.smartCapitalizationDecision(before: "That is all.", after: ""),
            .capitalize
        )
    }

    @MainActor
    func testFreshBlankLineFollowsTheNeighbouringLines() {
        XCTAssertEqual(
            ASRService.smartCapitalizationDecision(before: "The first line.\n", after: ""),
            .capitalize
        )
        XCTAssertEqual(
            ASRService.smartCapitalizationDecision(before: "- fix the parser\n", after: "- ship the build"),
            .lowercase
        )
        XCTAssertEqual(
            ASRService.smartCapitalizationDecision(before: "\n", after: "Ship the build"),
            .capitalize
        )
    }

    @MainActor
    func testEmptyFieldCapitalizesButUnreadableFieldDoesNot() {
        XCTAssertEqual(ASRService.smartCapitalizationDecision(before: "", after: ""), .capitalize)
        XCTAssertEqual(ASRService.smartCapitalizationDecision(before: nil, after: nil), .leaveAlone)
    }

    @MainActor
    func testProperNounsKeepTheirCapitalMidSentence() {
        for text in ["Apple shipped it", "I think so", "API keys rotated"] {
            XCTAssertTrue(ASRService.firstWordIsProperNoun(in: text), text)
        }
        XCTAssertFalse(ASRService.firstWordIsProperNoun(in: "Hello there"))
    }

    @MainActor
    func testMidSentenceDictationDoesNotLowercaseAProperNoun() {
        self.withCapitalizationDefaults(lowercaseFirst: false, smartCaps: true) {
            let final = ASRService.applyContinuousDictationFormatting(
                "Apple shipped it",
                precedingText: "and then"
            )
            XCTAssertEqual(final, "Apple shipped it")
        }
    }

    @MainActor
    private func withCapitalizationDefaults(
        lowercaseFirst: Bool,
        smartCaps: Bool,
        run: () throws -> Void
    ) rethrows {
        try self.withRestoredDefaults(keys: [
            self.gaavLowercaseFirstLetterEnabledKey,
            self.contextAwareCapitalizationEnabledKey,
            self.continuousDictationSpacingEnabledKey,
        ]) {
            SettingsStore.shared.gaavLowercaseFirstLetterEnabled = lowercaseFirst
            SettingsStore.shared.contextAwareCapitalizationEnabled = smartCaps
            SettingsStore.shared.continuousDictationSpacingEnabled = false
            try run()
        }
    }

    func testDirectAudioCaptureIsEnabledWhenLegacyPreferenceIsUnset() {
        self.withRestoredDefaults(keys: [self.experimentalDirectAudioCaptureEnabledKey]) {
            UserDefaults.standard.removeObject(forKey: self.experimentalDirectAudioCaptureEnabledKey)

            XCTAssertTrue(SettingsStore.shared.experimentalDirectAudioCaptureEnabled)
        }
    }

    func testDirectAudioCaptureIgnoresStoredDisabledPreference() {
        self.withRestoredDefaults(keys: [self.experimentalDirectAudioCaptureEnabledKey]) {
            UserDefaults.standard.set(false, forKey: self.experimentalDirectAudioCaptureEnabledKey)

            XCTAssertTrue(SettingsStore.shared.experimentalDirectAudioCaptureEnabled)
        }
    }

    func testLegacyAVAudioEngineDoesNotPrewarmWhileIdle() {
        XCTAssertFalse(AudioCaptureIdlePolicy.shouldPrewarmCapture(
            experimentalDirectAudioCaptureEnabled: false
        ))
    }

    func testPreparedDirectCaptureMayRemainWarmWhileIdle() {
        XCTAssertTrue(AudioCaptureIdlePolicy.shouldPrewarmCapture(
            experimentalDirectAudioCaptureEnabled: true
        ))
    }

    func testDirectRecoveryTracksOnlyPreferredInputAvailability() {
        let previousUIDs = Set(["preferred", "built-in"])

        XCTAssertFalse(AudioCaptureIdlePolicy.didPreferredInputAvailabilityChange(
            preferredInputUID: "preferred",
            previousInputUIDs: previousUIDs,
            currentInputUIDs: previousUIDs.union(["unrelated"])
        ))
        XCTAssertTrue(AudioCaptureIdlePolicy.didPreferredInputAvailabilityChange(
            preferredInputUID: "preferred",
            previousInputUIDs: previousUIDs,
            currentInputUIDs: ["built-in"]
        ))
        XCTAssertTrue(AudioCaptureIdlePolicy.didPreferredInputAvailabilityChange(
            preferredInputUID: "preferred",
            previousInputUIDs: ["built-in"],
            currentInputUIDs: previousUIDs
        ))
    }

    func testPendingMicrophoneMigrationRetriesWhenDevicesAppear() {
        XCTAssertFalse(AudioCaptureIdlePolicy.shouldReconcileInputSelection(
            preferredInputUID: "disconnected-usb",
            migrationPending: true,
            previousInputUIDs: [],
            currentInputUIDs: []
        ))
        XCTAssertTrue(AudioCaptureIdlePolicy.shouldReconcileInputSelection(
            preferredInputUID: "disconnected-usb",
            migrationPending: true,
            previousInputUIDs: [],
            currentInputUIDs: ["built-in"]
        ))
        XCTAssertTrue(AudioCaptureIdlePolicy.shouldReconcileInputSelection(
            preferredInputUID: nil,
            migrationPending: false,
            previousInputUIDs: [],
            currentInputUIDs: ["built-in"]
        ))
    }

    func testEngineConfigurationChangesRecoverOnlyDuringCaptureTransitions() {
        XCTAssertFalse(AudioCaptureIdlePolicy.shouldRecoverEngineConfigurationChange(
            isRunning: false,
            isStarting: false
        ))
        XCTAssertTrue(AudioCaptureIdlePolicy.shouldRecoverEngineConfigurationChange(
            isRunning: true,
            isStarting: false
        ))
        XCTAssertTrue(AudioCaptureIdlePolicy.shouldRecoverEngineConfigurationChange(
            isRunning: false,
            isStarting: true
        ))
    }

    func testSystemDefaultInputRefreshesOnlyWhileIdleAndFollowingSystemSettings() {
        XCTAssertTrue(AudioCaptureIdlePolicy.shouldRefreshSystemDefaultInput(
            selectionMode: .system,
            isRunning: false,
            isStarting: false
        ))
        XCTAssertFalse(AudioCaptureIdlePolicy.shouldRefreshSystemDefaultInput(
            selectionMode: .manual,
            isRunning: false,
            isStarting: false
        ))
        XCTAssertFalse(AudioCaptureIdlePolicy.shouldRefreshSystemDefaultInput(
            selectionMode: .system,
            isRunning: true,
            isStarting: false
        ))
        XCTAssertFalse(AudioCaptureIdlePolicy.shouldRefreshSystemDefaultInput(
            selectionMode: .system,
            isRunning: false,
            isStarting: true
        ))
    }

    func testLegacyKeyboardShortcutPayloadDefaultsToKeyboardKind() throws {
        let json = #"{"keyCode":61,"modifierFlagsRawValue":0}"#
        let data = try XCTUnwrap(json.data(using: .utf8))

        let shortcut = try JSONDecoder().decode(HotkeyShortcut.self, from: data)

        XCTAssertEqual(shortcut.kind, .keyboard)
        XCTAssertFalse(shortcut.isMouseShortcut)
        XCTAssertEqual(shortcut.keyCode, 61)
        XCTAssertTrue(shortcut.matches(keyCode: 61, modifiers: NSEvent.ModifierFlags()))
    }

    func testKeyboardPayloadIgnoresStrayMouseButtonField() throws {
        let json = #"{"kind":"keyboard","keyCode":0,"modifierFlagsRawValue":0,"mouseButton":3}"#
        let data = try XCTUnwrap(json.data(using: .utf8))

        let shortcut = try JSONDecoder().decode(HotkeyShortcut.self, from: data)

        XCTAssertFalse(shortcut.isMouseShortcut)
        XCTAssertEqual(shortcut.displayString, "A")
        XCTAssertFalse(shortcut.matchesMouse(button: 3, modifiers: NSEvent.ModifierFlags()))
    }

    func testMouseShortcutRoundTripsAndMatchesOnlyMouseEvents() throws {
        let shortcut = HotkeyShortcut(mouseButton: 3, modifierFlags: [.option])

        let data = try JSONEncoder().encode(shortcut)
        let decoded = try JSONDecoder().decode(HotkeyShortcut.self, from: data)

        XCTAssertEqual(decoded.kind, .mouse)
        XCTAssertTrue(decoded.isMouseShortcut)
        XCTAssertEqual(decoded.mouseButton, 3)
        XCTAssertTrue(decoded.matchesMouse(button: 3, modifiers: [.option]))
        XCTAssertFalse(decoded.matchesMouse(button: 3, modifiers: NSEvent.ModifierFlags()))
        XCTAssertFalse(decoded.matches(keyCode: 0, modifiers: [.option]))
    }

    func testUnmodifiedLeftAndRightClicksDoNotMatchMouseEvents() {
        let leftClick = HotkeyShortcut(mouseButton: 0, modifierFlags: NSEvent.ModifierFlags())
        let rightClick = HotkeyShortcut(mouseButton: 1, modifierFlags: NSEvent.ModifierFlags())
        let sideButton = HotkeyShortcut(mouseButton: 3, modifierFlags: NSEvent.ModifierFlags())
        let modifiedLeftClick = HotkeyShortcut(mouseButton: 0, modifierFlags: [.control])

        XCTAssertTrue(leftClick.isUnmodifiedLeftOrRightClick)
        XCTAssertTrue(rightClick.isUnmodifiedLeftOrRightClick)
        XCTAssertFalse(leftClick.matchesMouse(button: 0, modifiers: NSEvent.ModifierFlags()))
        XCTAssertFalse(rightClick.matchesMouse(button: 1, modifiers: NSEvent.ModifierFlags()))
        XCTAssertTrue(sideButton.matchesMouse(button: 3, modifiers: NSEvent.ModifierFlags()))
        XCTAssertTrue(modifiedLeftClick.matchesMouse(button: 0, modifiers: [.control]))
    }

    func testMouseShortcutDisplayIncludesModifiers() {
        let shortcut = HotkeyShortcut(mouseButton: 0, modifierFlags: [.control, .shift])

        XCTAssertEqual(shortcut.displayString, "⌃ + ⇧ + Left Click")
    }

    func testMouseShortcutDoesNotEqualKeyboardShortcutWithPlaceholderKeyCode() {
        let mouseShortcut = HotkeyShortcut(mouseButton: 3, modifierFlags: NSEvent.ModifierFlags())
        let keyboardShortcut = HotkeyShortcut(keyCode: 0, modifierFlags: NSEvent.ModifierFlags())

        XCTAssertEqual(mouseShortcut.displayString, "Mouse 4")
        XCTAssertNotEqual(mouseShortcut, keyboardShortcut)
    }

    func testModifiedMouseShortcutConflictsWithModifierOnlyShortcut() {
        let optionOnly = HotkeyShortcut(keyCode: 61, modifierFlags: [])
        let modifiedClick = HotkeyShortcut(mouseButton: 0, modifierFlags: [.option])
        let unmodifiedSideButton = HotkeyShortcut(mouseButton: 3, modifierFlags: [])

        XCTAssertTrue(modifiedClick.conflictsWith(optionOnly))
        XCTAssertTrue(optionOnly.conflictsWith(modifiedClick))
        XCTAssertFalse(unmodifiedSideButton.conflictsWith(optionOnly))
    }

    func testPrimaryDictationShortcutsFallbackToLegacyShortcut() throws {
        try self.withRestoredDefaults(keys: [self.legacyHotkeyShortcutKey, self.primaryDictationShortcutsKey]) {
            let legacyShortcut = HotkeyShortcut(keyCode: 12, modifierFlags: [.option])
            let data = try JSONEncoder().encode(legacyShortcut)
            UserDefaults.standard.set(data, forKey: self.legacyHotkeyShortcutKey)
            UserDefaults.standard.removeObject(forKey: self.primaryDictationShortcutsKey)

            XCTAssertEqual(SettingsStore.shared.primaryDictationShortcuts, [legacyShortcut])
            XCTAssertEqual(SettingsStore.shared.hotkeyShortcut, legacyShortcut)
        }
    }

    func testPrimaryDictationShortcutsPersistMultipleAndUpdateLegacyFirst() throws {
        try self.withRestoredDefaults(keys: [self.legacyHotkeyShortcutKey, self.primaryDictationShortcutsKey]) {
            let mouseShortcut = HotkeyShortcut(mouseButton: 3, modifierFlags: NSEvent.ModifierFlags())
            let keyboardShortcut = HotkeyShortcut(keyCode: 12, modifierFlags: [.option])

            SettingsStore.shared.primaryDictationShortcuts = [mouseShortcut, keyboardShortcut, mouseShortcut]

            XCTAssertEqual(SettingsStore.shared.primaryDictationShortcuts, [mouseShortcut, keyboardShortcut])
            XCTAssertEqual(SettingsStore.shared.hotkeyShortcut, mouseShortcut)
            XCTAssertEqual(
                SettingsStore.shared.primaryDictationShortcutDisplayString,
                "\(mouseShortcut.displayString) / \(keyboardShortcut.displayString)"
            )
        }
    }

    func testPasteLastTranscriptionShortcutDefaultsToUnboundAndDisabled() throws {
        try self.withRestoredDefaults(keys: [
            self.pasteLastTranscriptionShortcutKey,
            self.pasteLastTranscriptionEnabledKey,
        ]) {
            UserDefaults.standard.removeObject(forKey: self.pasteLastTranscriptionShortcutKey)
            UserDefaults.standard.removeObject(forKey: self.pasteLastTranscriptionEnabledKey)

            XCTAssertNil(SettingsStore.shared.pasteLastTranscriptionHotkeyShortcut)
            XCTAssertFalse(SettingsStore.shared.pasteLastTranscriptionShortcutEnabled)
        }
    }

    func testPasteLastTranscriptionShortcutPersistsAndClears() throws {
        try self.withRestoredDefaults(keys: [
            self.pasteLastTranscriptionShortcutKey,
            self.pasteLastTranscriptionEnabledKey,
        ]) {
            let shortcut = HotkeyShortcut(keyCode: 9, modifierFlags: [.command, .shift])
            SettingsStore.shared.pasteLastTranscriptionHotkeyShortcut = shortcut
            SettingsStore.shared.pasteLastTranscriptionShortcutEnabled = true

            XCTAssertEqual(SettingsStore.shared.pasteLastTranscriptionHotkeyShortcut, shortcut)
            XCTAssertTrue(SettingsStore.shared.pasteLastTranscriptionShortcutEnabled)

            // Removing the shortcut returns to the unbound state.
            SettingsStore.shared.pasteLastTranscriptionHotkeyShortcut = nil
            XCTAssertNil(SettingsStore.shared.pasteLastTranscriptionHotkeyShortcut)
        }
    }

    func testPasteLastTranscriptionShortcutSupportsMouseButton() throws {
        try self.withRestoredDefaults(keys: [self.pasteLastTranscriptionShortcutKey]) {
            let mouseShortcut = HotkeyShortcut(mouseButton: 3, modifierFlags: [.option])
            SettingsStore.shared.pasteLastTranscriptionHotkeyShortcut = mouseShortcut

            let stored = SettingsStore.shared.pasteLastTranscriptionHotkeyShortcut
            XCTAssertEqual(stored, mouseShortcut)
            XCTAssertTrue(stored?.isMouseShortcut ?? false)
            XCTAssertTrue(stored?.matchesMouse(button: 3, modifiers: [.option]) ?? false)
        }
    }

    func testMicrophoneSelectionModePersistsAndManualSelectionRestoresPinnedMicrophone() throws {
        try self.withRestoredDefaults(keys: [
            self.microphoneSelectionModeKey,
            self.preferredInputDeviceUIDKey,
        ]) {
            SettingsStore.shared.recordInputDeviceSelection("studio-mic")
            SettingsStore.shared.microphoneSelectionMode = .system

            XCTAssertEqual(SettingsStore.shared.microphoneSelectionMode, .system)
            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "studio-mic")

            SettingsStore.shared.recordInputDeviceSelection("macbook-mic")

            XCTAssertEqual(SettingsStore.shared.microphoneSelectionMode, .manual)
            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "macbook-mic")
        }
    }

    func testInputSelectionPersistsAppPreference() throws {
        try self.withRestoredDefaults(keys: [
            self.microphoneSelectionModeKey,
            self.preferredInputDeviceUIDKey,
        ]) {
            SettingsStore.shared.microphoneSelectionMode = .system
            SettingsStore.shared.recordInputDeviceSelection("studio-mic")

            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "studio-mic")
            XCTAssertEqual(SettingsStore.shared.microphoneSelectionMode, .manual)
        }
    }

    func testAudioDeviceClassifiesBluetoothTransports() {
        let bluetoothDevice = Self.device(
            uid: "bluetooth",
            name: "Bluetooth Microphone",
            transportType: kAudioDeviceTransportTypeBluetooth
        )
        let bluetoothLEDevice = Self.device(
            uid: "bluetooth-le",
            name: "Bluetooth LE Microphone",
            transportType: kAudioDeviceTransportTypeBluetoothLE
        )

        XCTAssertTrue(bluetoothDevice.isBluetooth)
        XCTAssertTrue(bluetoothLEDevice.isBluetooth)
        XCTAssertFalse(bluetoothDevice.isBuiltIn)
        XCTAssertFalse(bluetoothLEDevice.isBuiltIn)
    }

    func testAudioDeviceClassifiesBuiltInTransport() {
        let builtInDevice = Self.device(
            uid: "built-in",
            name: "MacBook Pro Microphone",
            transportType: kAudioDeviceTransportTypeBuiltIn
        )

        XCTAssertTrue(builtInDevice.isBuiltIn)
        XCTAssertFalse(builtInDevice.isBluetooth)
    }

    @MainActor
    func testMicrophoneMigrationChoosesBuiltInOnce() throws {
        try self.withRestoredDefaults(keys: [
            self.microphoneSelectionModeKey,
            self.preferredInputDeviceUIDKey,
            self.appOnlyMicMigrationVersionKey,
        ]) {
            UserDefaults.standard.set(
                SettingsStore.MicrophoneSelectionMode.system.rawValue,
                forKey: self.microphoneSelectionModeKey
            )
            SettingsStore.shared.preferredInputDeviceUID = "airpods"
            SettingsStore.shared.appMicSelectionMigrationVersion = 0
            let devices = FakeAudioDeviceManager(
                inputs: [
                    Self.device(
                        uid: "internal",
                        name: "MacBook Pro Microphone",
                        transportType: kAudioDeviceTransportTypeBuiltIn
                    ),
                    Self.device(uid: "airpods", name: "AirPods"),
                ],
                defaultInputUID: "airpods"
            )
            let coordinator = MicrophonePreferenceCoordinator(settings: .shared, devices: devices)

            coordinator.migrateToAppOnlySelectionIfNeeded()

            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "internal")
            XCTAssertEqual(SettingsStore.shared.microphoneSelectionMode, .manual)
            XCTAssertEqual(SettingsStore.shared.appMicSelectionMigrationVersion, 1)
            XCTAssertEqual(
                UserDefaults.standard.string(forKey: self.microphoneSelectionModeKey),
                SettingsStore.MicrophoneSelectionMode.manual.rawValue
            )
            XCTAssertEqual(devices.defaultInputUID, "airpods")

            SettingsStore.shared.recordInputDeviceSelection("airpods")
            coordinator.migrateToAppOnlySelectionIfNeeded()
            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "airpods")
        }
    }

    @MainActor
    func testMicrophoneMigrationWaitsForAUsableDeviceList() throws {
        try self.withRestoredDefaults(keys: [
            self.preferredInputDeviceUIDKey,
            self.appOnlyMicMigrationVersionKey,
        ]) {
            SettingsStore.shared.preferredInputDeviceUID = "airpods"
            SettingsStore.shared.appMicSelectionMigrationVersion = 0
            let devices = FakeAudioDeviceManager(inputs: [], defaultInputUID: nil)
            let coordinator = MicrophonePreferenceCoordinator(settings: .shared, devices: devices)

            coordinator.migrateToAppOnlySelectionIfNeeded()

            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "airpods")
            XCTAssertEqual(SettingsStore.shared.appMicSelectionMigrationVersion, 0)
        }
    }

    @MainActor
    func testMicrophoneMigrationWithoutBuiltInPreservesAvailableSelection() throws {
        try self.withRestoredDefaults(keys: [
            self.preferredInputDeviceUIDKey,
            self.appOnlyMicMigrationVersionKey,
        ]) {
            SettingsStore.shared.preferredInputDeviceUID = "studio-mic"
            SettingsStore.shared.appMicSelectionMigrationVersion = 0
            let devices = FakeAudioDeviceManager(
                inputs: [
                    Self.device(uid: "display-mic", name: "Display Mic"),
                    Self.device(uid: "studio-mic", name: "Studio Mic"),
                ],
                defaultInputUID: "display-mic"
            )
            let coordinator = MicrophonePreferenceCoordinator(settings: .shared, devices: devices)

            coordinator.migrateToAppOnlySelectionIfNeeded()

            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "studio-mic")
            XCTAssertEqual(SettingsStore.shared.appMicSelectionMigrationVersion, 1)
            XCTAssertEqual(devices.defaultInputUID, "display-mic")
        }
    }

    @MainActor
    func testMicrophoneMigrationWithoutBuiltInReplacesMissingSelectionWithDefault() throws {
        try self.withRestoredDefaults(keys: [
            self.preferredInputDeviceUIDKey,
            self.appOnlyMicMigrationVersionKey,
        ]) {
            SettingsStore.shared.preferredInputDeviceUID = "disconnected-usb"
            SettingsStore.shared.appMicSelectionMigrationVersion = 0
            let devices = FakeAudioDeviceManager(
                inputs: [
                    Self.device(uid: "display-mic", name: "Display Mic"),
                    Self.device(uid: "studio-mic", name: "Studio Mic"),
                ],
                defaultInputUID: "studio-mic"
            )
            let coordinator = MicrophonePreferenceCoordinator(settings: .shared, devices: devices)

            coordinator.migrateToAppOnlySelectionIfNeeded()

            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "studio-mic")
            XCTAssertEqual(SettingsStore.shared.appMicSelectionMigrationVersion, 1)
            XCTAssertEqual(devices.defaultInputUID, "studio-mic")
        }
    }

    @MainActor
    func testCompletedMigrationReconcilesMissingSavedInputAtLaunch() throws {
        try self.withRestoredDefaults(keys: [
            self.microphoneSelectionModeKey,
            self.preferredInputDeviceUIDKey,
            self.appOnlyMicMigrationVersionKey,
        ]) {
            SettingsStore.shared.microphoneSelectionMode = .manual
            SettingsStore.shared.preferredInputDeviceUID = "disconnected-usb"
            SettingsStore.shared.appMicSelectionMigrationVersion = 1
            let builtIn = Self.device(
                uid: "internal",
                name: "MacBook Pro Microphone",
                transportType: kAudioDeviceTransportTypeBuiltIn
            )
            let devices = FakeAudioDeviceManager(
                inputs: [builtIn, Self.device(uid: "usb", name: "USB Mic")],
                defaultInputUID: "usb"
            )
            let coordinator = MicrophonePreferenceCoordinator(settings: .shared, devices: devices)

            let reconciled = coordinator.reconcileAppOnlySelection(
                availableInputs: devices.inputs,
                defaultInputUID: devices.defaultInputUID
            )

            XCTAssertEqual(reconciled, builtIn)
            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "internal")
            XCTAssertEqual(devices.defaultInputUID, "usb")
        }
    }

    @MainActor
    func testMicrophoneCoordinatorKeepsAvailableUserSelection() throws {
        try self.withRestoredDefaults(keys: [
            self.microphoneSelectionModeKey,
            self.preferredInputDeviceUIDKey,
        ]) {
            SettingsStore.shared.microphoneSelectionMode = .manual
            SettingsStore.shared.preferredInputDeviceUID = "studio-mic"
            let studioMic = Self.device(uid: "studio-mic", name: "Studio Mic")
            let devices = FakeAudioDeviceManager(
                inputs: [
                    Self.device(
                        uid: "internal",
                        name: "MacBook Pro Microphone",
                        transportType: kAudioDeviceTransportTypeBuiltIn
                    ),
                    studioMic,
                ],
                defaultInputUID: "internal"
            )
            let coordinator = MicrophonePreferenceCoordinator(settings: .shared, devices: devices)

            let resolved = coordinator.inputDeviceForCapture()

            XCTAssertEqual(resolved, studioMic)
            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "studio-mic")
        }
    }

    @MainActor
    func testMicrophoneCoordinatorFallsBackToBuiltInWhenSelectionDisappears() throws {
        try self.withRestoredDefaults(keys: [
            self.microphoneSelectionModeKey,
            self.preferredInputDeviceUIDKey,
        ]) {
            SettingsStore.shared.microphoneSelectionMode = .manual
            SettingsStore.shared.preferredInputDeviceUID = "airpods"
            let builtIn = Self.device(
                uid: "internal",
                name: "MacBook Pro Microphone",
                transportType: kAudioDeviceTransportTypeBuiltIn
            )
            let devices = FakeAudioDeviceManager(
                inputs: [builtIn, Self.device(uid: "usb", name: "USB Mic")],
                defaultInputUID: "usb"
            )
            let coordinator = MicrophonePreferenceCoordinator(settings: .shared, devices: devices)

            let previewFallback = coordinator.inputDeviceForCapture()

            XCTAssertEqual(previewFallback, builtIn)
            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "airpods")
            XCTAssertEqual(devices.defaultInputUID, "usb")

            let settledFallback = coordinator.inputDeviceForCapture(
                availableInputs: devices.inputs,
                defaultInputUID: devices.defaultInputUID,
                persistFallback: true
            )
            XCTAssertEqual(settledFallback, builtIn)
            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "internal")
            XCTAssertEqual(devices.defaultInputUID, "usb")

            let afterReconnect = coordinator.inputDeviceForCapture(availableInputs: [
                builtIn,
                Self.device(uid: "airpods", name: "AirPods"),
            ])
            XCTAssertEqual(afterReconnect, builtIn)
            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "internal")
        }
    }

    @MainActor
    func testMicrophoneCoordinatorUsesCurrentInputWhenNoBuiltInExists() throws {
        try self.withRestoredDefaults(keys: [
            self.microphoneSelectionModeKey,
            self.preferredInputDeviceUIDKey,
        ]) {
            SettingsStore.shared.microphoneSelectionMode = .manual
            SettingsStore.shared.preferredInputDeviceUID = "disconnected"
            let currentInput = Self.device(uid: "usb", name: "USB Mic")
            let devices = FakeAudioDeviceManager(
                inputs: [Self.device(uid: "other", name: "Other Mic"), currentInput],
                defaultInputUID: "usb"
            )
            let coordinator = MicrophonePreferenceCoordinator(settings: .shared, devices: devices)

            let previewFallback = coordinator.inputDeviceForCapture()

            XCTAssertEqual(previewFallback, currentInput)
            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "disconnected")

            let settledFallback = coordinator.inputDeviceForCapture(
                availableInputs: devices.inputs,
                defaultInputUID: devices.defaultInputUID,
                persistFallback: true
            )
            XCTAssertEqual(settledFallback, currentInput)
            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "usb")
        }
    }

    @MainActor
    func testSystemModeUsesInjectedDefaultWithoutReplacingPinnedMicrophone() throws {
        try self.withRestoredDefaults(keys: [
            self.microphoneSelectionModeKey,
            self.preferredInputDeviceUIDKey,
        ]) {
            let builtIn = Self.device(
                uid: "internal",
                name: "MacBook Pro Microphone",
                transportType: kAudioDeviceTransportTypeBuiltIn
            )
            let studio = Self.device(uid: "studio", name: "Studio Display Microphone")
            let devices = FakeAudioDeviceManager(
                inputs: [builtIn, studio],
                defaultInputUID: "studio"
            )
            let coordinator = MicrophonePreferenceCoordinator(settings: .shared, devices: devices)
            SettingsStore.shared.preferredInputDeviceUID = "internal"
            SettingsStore.shared.microphoneSelectionMode = .system

            let resolved = coordinator.inputDeviceForCapture(
                availableInputs: devices.inputs,
                persistFallback: true
            )

            XCTAssertEqual(resolved, studio)
            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "internal")
            XCTAssertEqual(SettingsStore.shared.microphoneSelectionMode, .system)
        }
    }

    @MainActor
    func testSystemModeFallbackDoesNotPersistWhenDefaultIsUnavailable() throws {
        try self.withRestoredDefaults(keys: [
            self.microphoneSelectionModeKey,
            self.preferredInputDeviceUIDKey,
        ]) {
            let builtIn = Self.device(
                uid: "internal",
                name: "MacBook Pro Microphone",
                transportType: kAudioDeviceTransportTypeBuiltIn
            )
            let devices = FakeAudioDeviceManager(inputs: [builtIn], defaultInputUID: nil)
            let coordinator = MicrophonePreferenceCoordinator(settings: .shared, devices: devices)
            SettingsStore.shared.preferredInputDeviceUID = "disconnected-usb"
            SettingsStore.shared.microphoneSelectionMode = .system

            let resolved = coordinator.inputDeviceForCapture(
                availableInputs: devices.inputs,
                defaultInputUID: "missing-default",
                persistFallback: true
            )

            XCTAssertEqual(resolved, builtIn)
            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "disconnected-usb")
            XCTAssertEqual(SettingsStore.shared.microphoneSelectionMode, .system)
        }
    }

    @MainActor
    func testCompletedMigrationDoesNotOverrideSystemMode() throws {
        try self.withRestoredDefaults(keys: [
            self.microphoneSelectionModeKey,
            self.preferredInputDeviceUIDKey,
            self.appOnlyMicMigrationVersionKey,
        ]) {
            let device = Self.device(uid: "internal", name: "MacBook Pro Microphone")
            let devices = FakeAudioDeviceManager(inputs: [device], defaultInputUID: "internal")
            let coordinator = MicrophonePreferenceCoordinator(settings: .shared, devices: devices)
            SettingsStore.shared.preferredInputDeviceUID = "internal"
            SettingsStore.shared.microphoneSelectionMode = .system
            SettingsStore.shared.appMicSelectionMigrationVersion = 1

            coordinator.migrateToAppOnlySelectionIfNeeded()

            XCTAssertEqual(SettingsStore.shared.microphoneSelectionMode, .system)
            XCTAssertEqual(SettingsStore.shared.preferredInputDeviceUID, "internal")
        }
    }

    // MARK: - Output device follow-system tests

    @MainActor
    func testOutputSystemModeResolvesToCurrentDefault() throws {
        try self.withRestoredDefaults(keys: [
            self.outputSelectionModeKey,
            self.preferredOutputDeviceUIDKey,
        ]) {
            let razer = Self.outputDevice(uid: "razer", name: "Razer Speakers")
            let devices = FakeAudioDeviceManager(
                inputs: [],
                defaultInputUID: nil,
                outputs: [Self.outputDevice(uid: "macbook", name: "MacBook Pro Speakers"), razer],
                defaultOutputUID: "razer"
            )
            let coordinator = OutputDevicePreferenceCoordinator(settings: .shared, devices: devices)
            SettingsStore.shared.outputSelectionMode = .system

            let resolved = coordinator.outputDeviceForPlayback()

            XCTAssertEqual(resolved, razer)
        }
    }

    @MainActor
    func testOutputSystemModeFallsBackWhenDefaultIsAbsent() throws {
        try self.withRestoredDefaults(keys: [
            self.outputSelectionModeKey,
            self.preferredOutputDeviceUIDKey,
        ]) {
            let macbook = Self.outputDevice(uid: "macbook", name: "MacBook Pro Speakers")
            let devices = FakeAudioDeviceManager(
                inputs: [],
                defaultInputUID: nil,
                outputs: [macbook],
                defaultOutputUID: nil
            )
            let coordinator = OutputDevicePreferenceCoordinator(settings: .shared, devices: devices)
            SettingsStore.shared.outputSelectionMode = .system

            let resolved = coordinator.outputDeviceForPlayback(
                availableOutputs: devices.outputs,
                defaultOutputUID: "disconnected-device",
                persistFallback: true
            )

            XCTAssertEqual(resolved, macbook)
        }
    }

    @MainActor
    func testOutputSystemModeNeverPersistsResolvedUID() throws {
        try self.withRestoredDefaults(keys: [
            self.outputSelectionModeKey,
            self.preferredOutputDeviceUIDKey,
        ]) {
            let razer = Self.outputDevice(uid: "razer", name: "Razer Speakers")
            let devices = FakeAudioDeviceManager(
                inputs: [],
                defaultInputUID: nil,
                outputs: [razer],
                defaultOutputUID: "razer"
            )
            let coordinator = OutputDevicePreferenceCoordinator(settings: .shared, devices: devices)
            SettingsStore.shared.outputSelectionMode = .system
            SettingsStore.shared.preferredOutputDeviceUID = nil

            _ = coordinator.outputDeviceForPlayback(
                availableOutputs: devices.outputs,
                persistFallback: true
            )

            XCTAssertNil(SettingsStore.shared.preferredOutputDeviceUID)
        }
    }

    @MainActor
    func testOutputManualModeResolvesToPinnedUIDWhenConnectedAndFallsBackWhenNot() throws {
        try self.withRestoredDefaults(keys: [
            self.outputSelectionModeKey,
            self.preferredOutputDeviceUIDKey,
        ]) {
            let studio = Self.outputDevice(uid: "studio", name: "Studio Display Speakers")
            let macbook = Self.outputDevice(uid: "macbook", name: "MacBook Pro Speakers")
            let devices = FakeAudioDeviceManager(
                inputs: [],
                defaultInputUID: nil,
                outputs: [macbook, studio],
                defaultOutputUID: "macbook"
            )
            let coordinator = OutputDevicePreferenceCoordinator(settings: .shared, devices: devices)
            SettingsStore.shared.outputSelectionMode = .manual
            SettingsStore.shared.preferredOutputDeviceUID = "studio"

            XCTAssertEqual(coordinator.outputDeviceForPlayback(), studio)

            SettingsStore.shared.preferredOutputDeviceUID = "disconnected-usb"
            XCTAssertEqual(coordinator.outputDeviceForPlayback(), macbook)
        }
    }

    @MainActor
    func testSwitchingToSystemAndBackRestoresPreviousOutputPin() throws {
        try self.withRestoredDefaults(keys: [
            self.outputSelectionModeKey,
            self.preferredOutputDeviceUIDKey,
        ]) {
            SettingsStore.shared.outputSelectionMode = .manual
            SettingsStore.shared.preferredOutputDeviceUID = "studio"

            SettingsStore.shared.outputSelectionMode = .system
            XCTAssertEqual(SettingsStore.shared.preferredOutputDeviceUID, "studio")

            SettingsStore.shared.outputSelectionMode = .manual
            XCTAssertEqual(SettingsStore.shared.preferredOutputDeviceUID, "studio")
        }
    }

    func testOutputSelectionModePersistsAcrossRelaunch() throws {
        try self.withRestoredDefaults(keys: [self.outputSelectionModeKey]) {
            SettingsStore.shared.outputSelectionMode = .system

            // Simulate relaunch: a fresh read must observe the same persisted mode.
            XCTAssertEqual(SettingsStore.shared.outputSelectionMode, .system)
        }
    }

    func testUIDBasedLabelingAnnotatesExactlyOneOfTwoIdenticallyNamedDevices() {
        let first = Self.outputDevice(uid: "lg-1", name: "LG UltraFine Display Audio")
        let second = Self.outputDevice(uid: "lg-2", name: "LG UltraFine Display Audio")
        let devices = [first, second]

        XCTAssertTrue(AudioDevice.isSystemDefault(first, defaultUID: "lg-1"))
        XCTAssertFalse(AudioDevice.isSystemDefault(second, defaultUID: "lg-1"))
        XCTAssertEqual(devices.filter { AudioDevice.isSystemDefault($0, defaultUID: "lg-1") }.count, 1)
    }

    func testRepeatedDeviceNamesGetDistinctOccurrenceIndexes() {
        let first = Self.outputDevice(uid: "lg-1", name: "LG UltraFine Display Audio")
        let second = Self.outputDevice(uid: "lg-2", name: "LG UltraFine Display Audio")
        let unique = Self.outputDevice(uid: "macbook", name: "MacBook Pro Speakers")
        let devices = [first, second, unique]

        XCTAssertEqual(AudioDevice.occurrenceIndex(of: first, in: devices), 1)
        XCTAssertEqual(AudioDevice.occurrenceIndex(of: second, in: devices), 2)
        XCTAssertNil(AudioDevice.occurrenceIndex(of: unique, in: devices))
    }

    @MainActor
    func testBackupWithoutOutputModeDecodesToManual() async throws {
        let document = await BackupService.shared.makeBackupDocument()

        try self.withRestoredDefaults(keys: [self.outputSelectionModeKey]) {
            let encoded = try BackupService.shared.encode(document)
            var root = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            var settings = try XCTUnwrap(root["settings"] as? [String: Any])
            settings.removeValue(forKey: "outputSelectionMode")
            root["settings"] = settings

            let backup = try BackupService.shared.decode(JSONSerialization.data(withJSONObject: root))
            XCTAssertNil(backup.settings.outputSelectionMode)

            SettingsStore.shared.restore(from: backup.settings)
            XCTAssertEqual(SettingsStore.shared.outputSelectionMode, .manual)
        }
    }

    @MainActor
    func testBackupWithExplicitSystemOutputModeIsHonored() async throws {
        let document = await BackupService.shared.makeBackupDocument()

        try self.withRestoredDefaults(keys: [
            self.outputSelectionModeKey,
            self.preferredOutputDeviceUIDKey,
        ]) {
            let encoded = try BackupService.shared.encode(document)
            var root = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            var settings = try XCTUnwrap(root["settings"] as? [String: Any])
            settings["outputSelectionMode"] = SettingsStore.OutputSelectionMode.system.rawValue
            settings["preferredOutputDeviceUID"] = "legacy-system-speakers"
            root["settings"] = settings

            let backup = try BackupService.shared.decode(JSONSerialization.data(withJSONObject: root))
            SettingsStore.shared.restore(from: backup.settings)

            XCTAssertEqual(SettingsStore.shared.outputSelectionMode, .system)
            XCTAssertEqual(SettingsStore.shared.preferredOutputDeviceUID, "legacy-system-speakers")
        }
    }

    @MainActor
    func testFirstRunSeedsSystemModeForBothInputAndOutputWithoutMigrationOverride() throws {
        try self.withRestoredDefaults(keys: [
            self.onboardingCompletedKey,
            self.microphoneSelectionModeKey,
            self.outputSelectionModeKey,
            self.appOnlyMicMigrationVersionKey,
            self.preferredInputDeviceUIDKey,
            "PlaygroundUsed",
            self.legacyHotkeyShortcutKey,
            self.primaryDictationShortcutsKey,
            "SelectedProviderID",
            "CustomDictionaryEntries",
            "SavedProviders",
            "SelectedSpeechModel",
        ]) {
            // Clear every hasLegacyUsageSignals() input so this reads as a genuinely new install.
            UserDefaults.standard.removeObject(forKey: self.onboardingCompletedKey)
            UserDefaults.standard.removeObject(forKey: self.microphoneSelectionModeKey)
            UserDefaults.standard.removeObject(forKey: self.outputSelectionModeKey)
            UserDefaults.standard.removeObject(forKey: "PlaygroundUsed")
            UserDefaults.standard.removeObject(forKey: self.legacyHotkeyShortcutKey)
            UserDefaults.standard.removeObject(forKey: self.primaryDictationShortcutsKey)
            UserDefaults.standard.removeObject(forKey: "SelectedProviderID")
            UserDefaults.standard.removeObject(forKey: "CustomDictionaryEntries")
            UserDefaults.standard.removeObject(forKey: "SavedProviders")
            UserDefaults.standard.removeObject(forKey: "SelectedSpeechModel")
            SettingsStore.shared.appMicSelectionMigrationVersion = 0

            SettingsStore.shared.bootstrapOnboardingState(isTrueFirstOpen: true)

            XCTAssertEqual(SettingsStore.shared.microphoneSelectionMode, .system)
            XCTAssertEqual(SettingsStore.shared.outputSelectionMode, .system)

            // The seeded install must be treated as already migrated, or the
            // built-in-mic migration would silently pin over the seeded .system mode.
            let builtIn = Self.device(
                uid: "internal",
                name: "MacBook Pro Microphone",
                transportType: kAudioDeviceTransportTypeBuiltIn
            )
            let devices = FakeAudioDeviceManager(inputs: [builtIn], defaultInputUID: "internal")
            let coordinator = MicrophonePreferenceCoordinator(settings: .shared, devices: devices)
            coordinator.migrateToAppOnlySelectionIfNeeded()

            XCTAssertEqual(SettingsStore.shared.microphoneSelectionMode, .system)
        }
    }

    @MainActor
    func testUpgradingInstallKeepsExistingInputModeAndDefaultsOutputToManual() throws {
        try self.withRestoredDefaults(keys: [
            self.onboardingCompletedKey,
            self.microphoneSelectionModeKey,
            self.outputSelectionModeKey,
            self.legacyHotkeyShortcutKey,
        ]) {
            UserDefaults.standard.removeObject(forKey: self.onboardingCompletedKey)
            UserDefaults.standard.set(
                SettingsStore.MicrophoneSelectionMode.manual.rawValue,
                forKey: self.microphoneSelectionModeKey
            )
            UserDefaults.standard.removeObject(forKey: self.outputSelectionModeKey)

            // hasLegacyUsageSignals() becomes true via a pre-existing hotkey shortcut, marking
            // this as an upgrading install rather than a genuinely new one.
            let legacyShortcut = HotkeyShortcut(keyCode: 12, modifierFlags: [.option])
            let data = try JSONEncoder().encode(legacyShortcut)
            UserDefaults.standard.set(data, forKey: self.legacyHotkeyShortcutKey)

            SettingsStore.shared.bootstrapOnboardingState(isTrueFirstOpen: false)

            XCTAssertEqual(SettingsStore.shared.microphoneSelectionMode, .manual)
            XCTAssertEqual(SettingsStore.shared.outputSelectionMode, .manual)
        }
    }

    private static func device(
        uid: String,
        name: String,
        transportType: UInt32 = kAudioDeviceTransportTypeUnknown
    ) -> AudioDevice.Device {
        AudioDevice.Device(
            id: AudioObjectID(abs(uid.hashValue % 100_000) + 1),
            uid: uid,
            name: name,
            hasInput: true,
            hasOutput: false,
            transportType: transportType
        )
    }

    private static func outputDevice(
        uid: String,
        name: String,
        transportType: UInt32 = kAudioDeviceTransportTypeUnknown
    ) -> AudioDevice.Device {
        AudioDevice.Device(
            id: AudioObjectID(abs(uid.hashValue % 100_000) + 1),
            uid: uid,
            name: name,
            hasInput: false,
            hasOutput: true,
            transportType: transportType
        )
    }

    private func withRestoredDefaults(keys: [String], run: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        var snapshot: [String: Any] = [:]
        for key in keys {
            if let value = defaults.object(forKey: key) {
                snapshot[key] = value
            }
        }

        defer {
            for key in keys {
                if let previous = snapshot[key] {
                    defaults.set(previous, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }

        try run()
    }
}

@MainActor
private final class FakeAudioDeviceManager: AudioDeviceManaging {
    let inputs: [AudioDevice.Device]
    var defaultInputUID: String?
    let outputs: [AudioDevice.Device]
    var defaultOutputUID: String?

    init(
        inputs: [AudioDevice.Device],
        defaultInputUID: String?,
        outputs: [AudioDevice.Device] = [],
        defaultOutputUID: String? = nil
    ) {
        self.inputs = inputs
        self.defaultInputUID = defaultInputUID
        self.outputs = outputs
        self.defaultOutputUID = defaultOutputUID
    }

    func listInputDevices() -> [AudioDevice.Device] {
        self.inputs
    }

    func defaultInputDevice() -> AudioDevice.Device? {
        guard let defaultInputUID else { return nil }
        return self.inputs.first { $0.uid == defaultInputUID }
    }

    func listOutputDevices() -> [AudioDevice.Device] {
        self.outputs
    }

    func defaultOutputDevice() -> AudioDevice.Device? {
        guard let defaultOutputUID else { return nil }
        return self.outputs.first { $0.uid == defaultOutputUID }
    }
}
