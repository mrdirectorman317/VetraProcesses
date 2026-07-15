//  AppModel.swift  (Mac)
//
//  The conductor. Owns every subsystem and wires their callbacks together:
//
//    USBTunnel ──launches iproxy──▶ cable
//    MacClient ──connects localhost:2345──▶ (tunnel) ──▶ iPad
//        │  inbound packets
//        ├─ cursor/button/scroll ─▶ EventInjector ─▶ macOS
//        └─ shortcutTrigger ──────▶ ActionDispatcher ─▶ keystroke / KM macro
//    FrontmostAppWatcher ─▶ APP_CHANGED ─▶ iPad (swap button strips)
//    ProfileStore ────────▶ PROFILE_SYNC ─▶ iPad (button definitions)

import SwiftUI
import Combine

@MainActor
final class AppModel: ObservableObject {
    enum Link: Equatable {
        case waitingForPermission
        case tunnelDown            // iproxy missing / not running
        case waitingForDevice      // tunnel up, iPad not answering
        case connected
    }

    @Published private(set) var link: Link = .waitingForPermission
    @Published private(set) var latencyMs: Double = 0
    @Published private(set) var frontApp: String = "—"
    @Published private(set) var iproxyMissing = false
    @Published var mode: PositioningMode = .relative

    enum PositioningMode: String { case relative, absolute }

    private let tunnel = USBTunnel()
    private let client = MacClient()
    private let injector = EventInjector()
    private let store = ProfileStore()
    private let frontmost = FrontmostAppWatcher()
    private lazy var dispatcher = ActionDispatcher(store: store, injector: injector, frontmost: frontmost)

    var profileStore: ProfileStore { store }

    private var started = false

    func start() {
        // Idempotent: called from the menu-bar label at launch and again from
        // the menu content as a fallback — only the first call does anything.
        guard !started else { return }
        started = true
        wireCallbacks()

        // Gate everything on Accessibility. If we're already trusted, go.
        if Permissions.isAccessibilityTrusted {
            beginRunning()
        } else {
            Permissions.requestAccessibility()
            link = .waitingForPermission
            Permissions.pollUntilTrusted { [weak self] in
                Task { @MainActor in self?.beginRunning() }
            }
        }
    }

    func stop() {
        client.stop()
        tunnel.stop()
        frontmost.stop()
    }

    func setMode(_ newMode: PositioningMode) {
        mode = newMode
        injector.mode = (newMode == .relative) ? .relative(sensitivity: 1.35) : .absolute
    }

    // MARK: - Wiring

    private func beginRunning() {
        setMode(mode)
        tunnel.start()
        frontmost.start()
        client.connect()
    }

    private func wireCallbacks() {
        tunnel.onStateChange = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                self.iproxyMissing = (state == .iproxyMissing)
                self.recomputeLink()
            }
        }

        client.onStateChange = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                if case .connected = state {
                    // Fresh connection: push current profiles + app so the iPad
                    // can render its strips and letterbox immediately.
                    self.syncProfiles()
                    self.frontmost.forceEmit()
                }
                self.recomputeLink()
            }
        }

        client.onLatency = { [weak self] ms in
            Task { @MainActor in self?.latencyMs = ms }
        }

        client.onPacket = { [weak self] packet in
            Task { @MainActor in self?.handleInbound(packet) }
        }

        frontmost.onChange = { [weak self] bundleId, w, h in
            Task { @MainActor in
                guard let self else { return }
                self.frontApp = self.frontmost.currentAppName ?? bundleId ?? "—"
                self.injector.updateScreen(width: w, height: h)
                self.client.send(.appChanged(bundleId: bundleId ?? "",
                                             macScreenWidth: Float(w),
                                             macScreenHeight: Float(h)))
            }
        }

        store.onChange = { [weak self] _ in
            Task { @MainActor in self?.syncProfiles() }
        }
    }

    private func handleInbound(_ packet: Packet) {
        switch packet {
        case let .shortcutTrigger(buttonId):
            dispatcher.dispatch(buttonId: buttonId)
        case let .gesture(id):
            handleGesture(id: id)
        case .cursorMove, .buttonDown, .buttonUp, .scroll:
            injector.handle(packet)
        case .heartbeat, .appChanged, .profileSync, .ping, .pong:
            break   // Mac→iPad only / handled by the client (pong → latency)
        }
    }

    /// Pencil gesture ids mirror PadGesture on the iPad: 1 = double-tap,
    /// 2 = squeeze. Defaults are broadly useful on a pen surface; wire these to
    /// per-app profile entries later if you want them app-specific.
    private func handleGesture(id: UInt8) {
        switch id {
        case 1:                                   // double-tap → right click
            injector.click(.right)
        case 2:                                   // squeeze → undo
            if let undo = KeyCodeMap.parse("cmd+z") { injector.postKeystroke(undo) }
        default:
            break
        }
    }

    private func syncProfiles() {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(store.profiles) else { return }
        // The wire frame's length prefix is UInt16 — an oversize payload can't
        // be framed. Realistic profile sets are a few KB; if someone hand-edits
        // profiles.json into something enormous, skip the sync rather than
        // corrupt the stream.
        guard data.count <= Int(UInt16.max) else {
            NSLog("VetraProcesses: profile set too large to sync (\(data.count) bytes)")
            return
        }
        client.send(.profileSync(json: data))
    }

    private func recomputeLink() {
        if !Permissions.isAccessibilityTrusted {
            link = .waitingForPermission
        } else if iproxyMissing || !tunnel.isRunning {
            link = .tunnelDown
        } else if client.state == .connected {
            link = .connected
        } else {
            link = .waitingForDevice
        }
    }
}
