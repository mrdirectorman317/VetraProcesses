//  MacClient.swift  (Mac)
//
//  The Mac is the TCP *client*. It connects to localhost:2345, which
//  iproxy/usbmuxd transparently forwards over the USB-C cable to the
//  iPad's listener (see USBTunnel.swift for launching iproxy).
//
//  Responsibilities: keep the socket up, decode inbound packets, send
//  outbound ones (APP_CHANGED, profile sync, pings), and measure true
//  ping/pong round-trip latency for the menu-bar quality indicator.

import Foundation
import Network

public final class MacClient {
    public enum State: Equatable {
        case idle
        case connecting
        case connected
        case waitingForDevice     // tunnel up but iPad listener not answering yet
        case failed(String)
    }

    /// All callbacks delivered on the main queue.
    public var onPacket: ((Packet) -> Void)?
    public var onStateChange: ((State) -> Void)?
    /// Smoothed round-trip time in milliseconds, updated on each heartbeat echo.
    public var onLatency: ((Double) -> Void)?

    private let host: NWEndpoint.Host
    private let port: NWEndpoint.Port
    private var connection: NWConnection?
    private let decoder = FrameDecoder()
    private var pingTimer: Timer?
    private var reconnectWorkItem: DispatchWorkItem?
    private var pingSeq: UInt32 = 0
    private var lastPing: (seq: UInt32, at: Date)?
    private var lastPongAt = Date.distantPast
    private var smoothedRTT: Double = 0
    private var intentionalStop = false

    public private(set) var state: State = .idle {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    public init(host: String = "localhost", port: UInt16 = 2345) {
        self.host = NWEndpoint.Host(host)
        self.port = NWEndpoint.Port(rawValue: port)!
    }

    // MARK: Lifecycle

    public func connect() {
        intentionalStop = false
        openConnection()
    }

    public func stop() {
        intentionalStop = true
        reconnectWorkItem?.cancel()
        pingTimer?.invalidate()
        pingTimer = nil
        connection?.cancel()
        connection = nil
        decoder.reset()
        state = .idle
    }

    private func openConnection() {
        connection?.cancel()
        decoder.reset()
        state = .connecting

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true                 // TCP_NODELAY — same low-latency rule as the iPad
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 2
        let params = NWParameters(tls: nil, tcp: tcp)

        let conn = NWConnection(host: host, port: port, using: params)
        connection = conn
        conn.stateUpdateHandler = { [weak self] st in
            guard let self else { return }
            switch st {
            case .ready:
                self.state = .connected
                self.lastPongAt = Date()
                self.startPinging()
                self.receiveLoop()
            case .waiting:
                // iproxy is up but nothing is listening on the iPad yet
                // (app not foregrounded, cable just plugged). Keep retrying.
                self.state = .waitingForDevice
            case .failed(let err):
                self.scheduleReconnect(reason: err.localizedDescription)
            case .cancelled:
                if !self.intentionalStop { self.scheduleReconnect(reason: "cancelled") }
            default:
                break
            }
        }
        conn.start(queue: .main)
    }

    // MARK: Send

    public func send(_ packet: Packet) {
        guard let connection, case .connected = state else { return }
        let data = packet.encoded()
        guard !data.isEmpty else { return }   // encoded() refused (oversize payload)
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    // MARK: Receive

    private func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                for packet in self.decoder.push(data) {
                    if case let .pong(seq) = packet { self.recordPong(seq: seq) }
                    self.onPacket?(packet)
                }
            }
            if let error {
                self.scheduleReconnect(reason: error.localizedDescription)
                return
            }
            if isComplete {
                self.scheduleReconnect(reason: "closed by peer")
                return
            }
            self.receiveLoop()
        }
    }

    // MARK: Ping/pong latency + link liveness

    /// Send PING(seq) once a second; the iPad echoes PONG(seq). Matching the
    /// sequence number gives a true round-trip time (the old scheme measured
    /// against the iPad's *independent* heartbeat timer, which produced a
    /// random 0–1000 ms reading). The pongs also tell us the link is alive:
    /// if they stop while the socket still looks "ready" (which can happen
    /// when the tunnel wedges), force a reconnect.
    private func startPinging() {
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if Date().timeIntervalSince(self.lastPongAt) > 3.5 {
                self.scheduleReconnect(reason: "link stale — no pong")
                return
            }
            self.pingSeq &+= 1
            self.lastPing = (self.pingSeq, Date())
            self.send(.ping(seq: self.pingSeq))
        }
    }

    private func recordPong(seq: UInt32) {
        lastPongAt = Date()
        guard let ping = lastPing, ping.seq == seq else { return }
        let rtt = Date().timeIntervalSince(ping.at) * 1000.0
        // Exponential moving average so the indicator doesn't jitter.
        smoothedRTT = smoothedRTT == 0 ? rtt : (smoothedRTT * 0.7 + rtt * 0.3)
        onLatency?(smoothedRTT)
    }

    // MARK: Reconnect

    private func scheduleReconnect(reason: String) {
        pingTimer?.invalidate()
        pingTimer = nil
        connection?.cancel()
        connection = nil
        guard !intentionalStop else { return }
        state = .waitingForDevice
        reconnectWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.openConnection() }
        reconnectWorkItem = work
        // Fixed short delay — the cable either has a device or it doesn't;
        // no need for backoff, we just poll for the listener to come back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: work)
    }
}
