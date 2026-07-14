//  FrontmostAppWatcher.swift  (Mac)
//
//  Watches which macOS app is frontmost (and the display size) so the Mac
//  can push APP_CHANGED to the iPad — that's what makes the button strips
//  swap the instant you switch to Resolve/Photoshop/Lightroom, and what
//  lets the iPad recompute its letterboxed active region if the display
//  resolution changes.

import AppKit

public final class FrontmostAppWatcher {
    /// (bundleId, screenWidth, screenHeight). Fired on the main queue whenever
    /// the frontmost app changes or the screen configuration changes.
    public var onChange: ((String?, CGFloat, CGFloat) -> Void)?

    private var observers: [NSObjectProtocol] = []

    public private(set) var currentBundleId: String?

    public func start() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        observers.append(
            wsCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                 object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self?.emit(bundleId: app?.bundleIdentifier)
            }
        )
        observers.append(
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                   object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.emit(bundleId: self.currentBundleId)
            }
        )
        // Emit an initial value so the iPad has a layout immediately on connect.
        emit(bundleId: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    /// Re-send the current app + screen size (used right after the iPad
    /// (re)connects so it gets a layout without waiting for the next switch).
    public func forceEmit() {
        emit(bundleId: currentBundleId ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    public func stop() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for observer in observers {
            wsCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    /// The size we report is the frame of the screen currently containing the
    /// menu bar (the primary display), in points.
    private func currentScreenSize() -> CGSize {
        (NSScreen.main ?? NSScreen.screens.first)?.frame.size ?? CGSize(width: 1440, height: 900)
    }

    private func emit(bundleId: String?) {
        currentBundleId = bundleId
        let size = currentScreenSize()
        onChange?(bundleId, size.width, size.height)
    }
}
