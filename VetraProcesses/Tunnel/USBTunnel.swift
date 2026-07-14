//  USBTunnel.swift  (Mac)
//
//  Owns the iproxy child process that bridges Mac-localhost:2345 to the
//  iPad's listener over USB-C. This is the Phase 1 "shell out to iproxy"
//  approach — deliberately the simplest thing that works. The Phase 6
//  upgrade is to embed libusbmuxd so there's no external binary, but the
//  interface here (start/stop/isRunning + a state callback) stays the same
//  so the rest of the app doesn't care which implementation is behind it.
//
//  Requires:  brew install libimobiledevice   (provides `iproxy`)

import Foundation

public final class USBTunnel {
    public enum State: Equatable {
        case stopped
        case running
        case iproxyMissing        // binary not found on PATH / brew locations
        case failed(String)
    }

    public var onStateChange: ((State) -> Void)?

    private let localPort: UInt16
    private let devicePort: UInt16
    private var process: Process?
    private var relaunchTimer: Timer?

    public private(set) var state: State = .stopped {
        didSet { if state != oldValue { DispatchQueue.main.async { self.onStateChange?(self.state) } } }
    }

    public init(localPort: UInt16 = 2345, devicePort: UInt16 = 2345) {
        self.localPort = localPort
        self.devicePort = devicePort
    }

    /// Common install locations for iproxy across Intel/Apple-Silicon Homebrew
    /// and MacPorts. First one that exists wins.
    private static let candidatePaths = [
        "/opt/homebrew/bin/iproxy",   // Apple Silicon Homebrew
        "/usr/local/bin/iproxy",      // Intel Homebrew
        "/opt/local/bin/iproxy",      // MacPorts
    ]

    private func resolveIproxyPath() -> String? {
        Self.candidatePaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    // MARK: Lifecycle

    public func start() {
        guard process == nil else { return }
        guard let path = resolveIproxyPath() else {
            state = .iproxyMissing
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        // `iproxy <localPort> <devicePort>` forwards localhost:localPort to
        // devicePort on the first attached device.
        proc.arguments = ["\(localPort)", "\(devicePort)"]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        proc.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.process = nil
            // iproxy exits when the device is unplugged. If we didn't ask it
            // to stop, keep trying to relaunch so replugging just works.
            if self.state == .running {
                self.state = .stopped
                self.scheduleRelaunch()
            }
        }

        do {
            try proc.run()
            process = proc
            state = .running
        } catch {
            state = .failed(error.localizedDescription)
            scheduleRelaunch()
        }
    }

    public func stop() {
        relaunchTimer?.invalidate()
        relaunchTimer = nil
        process?.terminationHandler = nil
        process?.terminate()
        process = nil
        state = .stopped
    }

    public var isRunning: Bool { state == .running }

    private func scheduleRelaunch() {
        relaunchTimer?.invalidate()
        relaunchTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            self?.start()
        }
    }
}
