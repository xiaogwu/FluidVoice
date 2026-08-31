import Combine
import Foundation

// Sibling to MicrophonePreferenceCoordinator, not a subtype of it: output resolution has no
// built-in/Bluetooth-quality opinions, so folding it into the mic coordinator would leak
// microphone-specific fallback behavior into speaker selection.
@MainActor
final class OutputDevicePreferenceCoordinator: ObservableObject {
    private let settings: SettingsStore
    private let devices: any AudioDeviceManaging

    init(
        settings: SettingsStore? = nil,
        devices: (any AudioDeviceManaging)? = nil
    ) {
        self.settings = settings ?? .shared
        self.devices = devices ?? CoreAudioDeviceManager()
    }

    func outputDeviceForPlayback() -> AudioDevice.Device? {
        self.outputDeviceForPlayback(
            availableOutputs: self.devices.listOutputDevices(),
            defaultOutputUID: self.devices.defaultOutputDevice()?.uid
        )
    }

    func outputDeviceForPlayback(
        availableOutputs: [AudioDevice.Device],
        defaultOutputUID: String? = nil,
        persistFallback: Bool = false
    ) -> AudioDevice.Device? {
        let resolvedDefaultOutputUID = defaultOutputUID ?? self.devices.defaultOutputDevice()?.uid

        if self.settings.outputSelectionMode == .system {
            if let defaultOutputUID = resolvedDefaultOutputUID,
               let defaultOutput = availableOutputs.first(where: { $0.uid == defaultOutputUID })
            {
                return defaultOutput
            }
            // Never persist here: writing the resolved UID would silently convert a
            // following user into a pinned one on the next device change.
            return self.fallbackOutput(from: availableOutputs, defaultOutputUID: resolvedDefaultOutputUID)
        }

        if let preferredUID = self.settings.preferredOutputDeviceUID,
           preferredUID.isEmpty == false,
           let preferredDevice = availableOutputs.first(where: { $0.uid == preferredUID })
        {
            return preferredDevice
        }

        guard let fallback = self.fallbackOutput(
            from: availableOutputs,
            defaultOutputUID: resolvedDefaultOutputUID
        ) else { return nil }
        if persistFallback {
            self.settings.preferredOutputDeviceUID = fallback.uid
            DebugLogger.shared.info(
                "Selected fallback FluidVoice output '\(fallback.name)'",
                source: "OutputDevicePreferenceCoordinator"
            )
        }
        return fallback
    }

    private func fallbackOutput(
        from outputs: [AudioDevice.Device],
        defaultOutputUID: String?
    ) -> AudioDevice.Device? {
        guard outputs.isEmpty == false else { return nil }
        if let defaultUID = defaultOutputUID,
           let defaultOutput = outputs.first(where: { $0.uid == defaultUID })
        {
            return defaultOutput
        }
        return outputs.first
    }
}
