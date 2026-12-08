import AppKit
import Carbon.HIToolbox
import Observation

/// Command-Shift-2: drag a rectangle on screen and the picture goes to the clipboard,
/// like Command-Shift-4 but with no file on the Desktop. The clipboard monitor then
/// records it in the history like any other copy.
///
/// The shortcut works in every app. It is registered with Carbon's hot key API,
/// which needs no Accessibility permission. The capture itself is macOS's own
/// `screencapture -i -c`: the same crosshair, Space to pick a window, Escape to cancel.
@MainActor @Observable
final class ScreenshotHotkey {
    static let shared = ScreenshotHotkey()

    /// True when another app already owns Command-Shift-2. Settings shows a note.
    private(set) var registrationFailed = false

    @ObservationIgnored private var hotKey: EventHotKeyRef?
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private var capture: Process?

    /// Turns the shortcut on or off (Settings > General > Options).
    func setEnabled(_ on: Bool) {
        if on { register() } else { unregister() }
    }

    private func register() {
        guard hotKey == nil else { return }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), screenshotHotKeyPressed, 1, &spec, nil, &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x434C_5342), id: 1) // 'CLSB'
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_2), UInt32(cmdKey | shiftKey), id,
                                         GetApplicationEventTarget(), 0, &hotKey)
        registrationFailed = status != noErr
        if status != noErr { hotKey = nil }
    }

    private func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        registrationFailed = false
    }

    /// Starts the region capture. Ignored while one is already on screen.
    func captureArea() {
        guard capture == nil else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-c"] // interactive, to the clipboard
        process.terminationHandler = { _ in
            Task { @MainActor in ScreenshotHotkey.shared.capture = nil }
        }
        do {
            try process.run()
            capture = process
        } catch {
            NSSound.beep()
        }
    }
}

/// Carbon calls this on the main thread when the shortcut is pressed.
nonisolated private func screenshotHotKeyPressed(_ next: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    Task { @MainActor in ScreenshotHotkey.shared.captureArea() }
    return noErr
}
