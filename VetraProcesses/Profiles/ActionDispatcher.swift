//  ActionDispatcher.swift  (Mac)
//
//  When the iPad taps a button strip button it sends SHORTCUT_TRIGGER with a
//  button id. Here we resolve that id against the active app's profile and
//  run its action — either a synthesized keystroke or a Keyboard Maestro
//  macro. Per §5e, the app itself stays a dumb dispatcher; KM owns anything
//  complicated.

import Foundation

public final class ActionDispatcher {
    private let store: ProfileStore
    private let injector: EventInjector
    private let frontmost: FrontmostAppWatcher

    public init(store: ProfileStore, injector: EventInjector, frontmost: FrontmostAppWatcher) {
        self.store = store
        self.injector = injector
        self.frontmost = frontmost
    }

    public func dispatch(buttonId: UInt16) {
        guard let button = store.button(id: buttonId, bundleId: frontmost.currentBundleId) else {
            NSLog("VetraProcesses: no button for id \(buttonId) in current profile")
            return
        }
        switch button.action {
        case let .shortcut(keys):
            guard let parsed = KeyCodeMap.parse(keys) else {
                NSLog("VetraProcesses: unparseable shortcut '\(keys)'")
                return
            }
            injector.postKeystroke(parsed)
        case let .keyboardMaestro(macro):
            runKeyboardMaestro(macro: macro)
        case .none:
            break
        }
    }

    /// Fire a KM macro by name. We use osascript against the KM Engine, which
    /// accepts either a macro name or UUID — simpler and more robust than the
    /// kmtrigger:// URL scheme for names with spaces/punctuation.
    private func runKeyboardMaestro(macro: String) {
        let escaped = macro.replacingOccurrences(of: "\"", with: "\\\"")
        let script = "tell application \"Keyboard Maestro Engine\" to do script \"\(escaped)\""
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        proc.standardError = Pipe()
        do {
            try proc.run()
        } catch {
            NSLog("VetraProcesses: failed to run KM macro '\(macro)': \(error)")
        }
    }
}
