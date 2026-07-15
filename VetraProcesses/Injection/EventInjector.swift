//  EventInjector.swift  (Mac)
//
//  Translates decoded packets into synthetic macOS input via CGEvent.
//  This is the whole point of the Mac app: the iPad describes intent
//  ("cursor at normalized 0.4,0.6", "middle button down"), and here we
//  turn that into real HID-level events the OS and every app respect.
//
//  Coordinate note: CGEvent uses a global display space with the origin at
//  the TOP-LEFT (y grows downward), which is already what we want since the
//  iPad sends y=0 at the top of its active region.

import CoreGraphics
import AppKit

public final class EventInjector {

    /// Positioning mode. Relative = "giant trackpad" feel (default, per spec);
    /// absolute = iPad active region maps 1:1 onto the Mac screen.
    public enum Mode {
        case relative(sensitivity: CGFloat)
        case absolute
    }

    public var mode: Mode = .relative(sensitivity: 1.35)

    /// Which screen we map onto in absolute mode / clamp against in relative.
    /// Defaults to the main display; updated when APP_CHANGED reports a size.
    private var screenBounds: CGRect = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

    private var cursor: CGPoint
    private var pressedButtons: Set<MouseButton> = []

    // Relative-mode anchoring: remember the last normalized sample so we can
    // apply deltas, and re-anchor (skip the delta) after a lift/gap so the
    // cursor doesn't teleport when the Pencil comes back down elsewhere.
    private var lastNormalized: CGPoint?
    private var lastMoveTime = Date.distantPast
    private let reanchorGap: TimeInterval = 0.12

    public init() {
        cursor = CGPoint(x: screenBounds.midX, y: screenBounds.midY)
    }

    public func updateScreen(width: CGFloat, height: CGFloat) {
        // Keep the origin of the main screen; just adopt the reported size.
        let origin = NSScreen.main?.frame.origin ?? .zero
        screenBounds = CGRect(origin: origin, size: CGSize(width: width, height: height))
        cursor.x = min(max(cursor.x, screenBounds.minX), screenBounds.maxX)
        cursor.y = min(max(cursor.y, screenBounds.minY), screenBounds.maxY)
    }

    // MARK: - Packet entry point

    public func handle(_ packet: Packet) {
        switch packet {
        case let .cursorMove(x, y, pressure, _):
            moveCursor(normX: CGFloat(x), normY: CGFloat(y), pressure: CGFloat(pressure))
        case let .buttonDown(button):
            buttonDown(button)
        case let .buttonUp(button):
            buttonUp(button)
        case let .scroll(dx, dy):
            scroll(dx: CGFloat(dx), dy: CGFloat(dy))
        case .gesture, .heartbeat, .shortcutTrigger, .appChanged, .profileSync, .ping, .pong:
            break   // handled elsewhere (dispatcher / app model / transport)
        }
    }

    // MARK: - Cursor

    private func moveCursor(normX: CGFloat, normY: CGFloat, pressure: CGFloat) {
        let now = Date()
        let normalized = CGPoint(x: normX, y: normY)

        switch mode {
        case .absolute:
            cursor = CGPoint(x: screenBounds.minX + normX * screenBounds.width,
                             y: screenBounds.minY + normY * screenBounds.height)

        case let .relative(sensitivity):
            defer { lastNormalized = normalized; lastMoveTime = now }
            // Re-anchor after a gap (Pencil lifted and set back down).
            guard let last = lastNormalized,
                  now.timeIntervalSince(lastMoveTime) < reanchorGap else {
                lastNormalized = normalized
                lastMoveTime = now
                return
            }
            let dx = (normalized.x - last.x) * screenBounds.width * sensitivity
            let dy = (normalized.y - last.y) * screenBounds.height * sensitivity
            cursor.x += dx
            cursor.y += dy
        }

        clampCursor()
        postMouseMoveOrDrag(pressure: pressure)
    }

    private func clampCursor() {
        cursor.x = min(max(cursor.x, screenBounds.minX), screenBounds.maxX - 1)
        cursor.y = min(max(cursor.y, screenBounds.minY), screenBounds.maxY - 1)
    }

    /// While a button is held, macOS expects *dragged* events (so selections,
    /// brush strokes, and window drags track); otherwise a plain move.
    private func postMouseMoveOrDrag(pressure: CGFloat) {
        let (type, button): (CGEventType, CGMouseButton)
        if pressedButtons.contains(.left) {
            (type, button) = (.leftMouseDragged, .left)
        } else if pressedButtons.contains(.right) {
            (type, button) = (.rightMouseDragged, .right)
        } else if pressedButtons.contains(.middle) {
            (type, button) = (.otherMouseDragged, .center)
        } else {
            (type, button) = (.mouseMoved, .left)
        }

        guard let event = CGEvent(mouseEventSource: nil, mouseType: type,
                                  mouseCursorPosition: cursor, mouseButton: button) else { return }
        // Feed Pencil pressure into the event so pressure-aware apps
        // (Photoshop brushes, etc.) can read it as tablet input.
        event.setDoubleValueField(.mouseEventPressure, value: Double(pressure))
        event.setDoubleValueField(.tabletEventPointPressure, value: Double(pressure))
        event.post(tap: .cghidEventTap)
    }

    // MARK: - Buttons

    /// One full press+release at the current cursor (used by gesture actions).
    public func click(_ button: MouseButton) {
        postButton(button, down: true)
        postButton(button, down: false)
    }

    private func buttonDown(_ button: MouseButton) {
        pressedButtons.insert(button)
        postButton(button, down: true)
    }

    private func buttonUp(_ button: MouseButton) {
        pressedButtons.remove(button)
        postButton(button, down: false)
    }

    private func postButton(_ button: MouseButton, down: Bool) {
        let type: CGEventType
        let cgButton: CGMouseButton
        switch button {
        case .left:   type = down ? .leftMouseDown  : .leftMouseUp;  cgButton = .left
        case .right:  type = down ? .rightMouseDown : .rightMouseUp; cgButton = .right
        case .middle: type = down ? .otherMouseDown : .otherMouseUp; cgButton = .center
        }

        guard let event = CGEvent(mouseEventSource: nil, mouseType: type,
                                  mouseCursorPosition: cursor, mouseButton: cgButton) else { return }
        // Click count of 1 so double-click-capable targets behave.
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.post(tap: .cghidEventTap)
    }

    // MARK: - Scroll

    // CGEvent scroll deltas are integers, but slow two-finger drags arrive as
    // sub-pixel increments. Carry the fraction forward instead of rounding it
    // away, so a gentle scroll still crawls smoothly rather than stalling.
    private var scrollRemainderX: CGFloat = 0
    private var scrollRemainderY: CGFloat = 0

    private func scroll(dx: CGFloat, dy: CGFloat) {
        let totalX = dx + scrollRemainderX
        let totalY = dy + scrollRemainderY
        let wholeX = totalX.rounded(.towardZero)
        let wholeY = totalY.rounded(.towardZero)
        scrollRemainderX = totalX - wholeX
        scrollRemainderY = totalY - wholeY
        guard wholeX != 0 || wholeY != 0 else { return }

        // Pixel-precise scrolling feels right for a trackpad-like surface.
        guard let event = CGEvent(scrollWheelEvent2Source: nil,
                                  units: .pixel,
                                  wheelCount: 2,
                                  wheel1: Int32(wholeY),   // vertical
                                  wheel2: Int32(wholeX),   // horizontal
                                  wheel3: 0) else { return }
        event.post(tap: .cghidEventTap)
    }

    // MARK: - Keystrokes (used by ActionDispatcher for "shortcut" actions)

    public func postKeystroke(_ shortcut: ParsedShortcut) {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: shortcut.keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: shortcut.keyCode, keyDown: false)
        else { return }
        down.flags = shortcut.flags
        up.flags = shortcut.flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
