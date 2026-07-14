//  Permissions.swift  (Mac)
//
//  Synthetic input via CGEvent requires the app to be trusted for
//  Accessibility. macOS also surfaces an "Input Monitoring" prompt the
//  first time you post HID-level events. We check/prompt for Accessibility
//  explicitly; Input Monitoring is granted through the same System
//  Settings pane flow once events start posting.

import ApplicationServices
import AppKit

public enum Permissions {
    /// True if the app is already trusted for Accessibility.
    public static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Ask macOS to show the "grant Accessibility" prompt if not yet trusted.
    /// Returns the current trust state. The user must toggle us on in
    /// System Settings → Privacy & Security → Accessibility, then relaunch
    /// (or we re-poll — see `pollUntilTrusted`).
    @discardableResult
    public static func requestAccessibility() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Poll for the trust flag flipping to true (there's no KVO/notification
    /// for it). Calls `onTrusted` on the main queue once granted.
    public static func pollUntilTrusted(interval: TimeInterval = 1.0,
                                        onTrusted: @escaping () -> Void) {
        guard !isAccessibilityTrusted else { onTrusted(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
            pollUntilTrusted(interval: interval, onTrusted: onTrusted)
        }
    }

    /// Deep-link straight to the Accessibility settings pane.
    public static func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }
}
