//  VetraProcessesApp.swift  (Mac)
//
//  Menu-bar-only app (no dock icon — LSUIElement is set in Info.plist).
//  Uses SwiftUI's MenuBarExtra, the modern equivalent of hand-rolling an
//  NSStatusItem. The menu shows link state, latency, positioning mode, and
//  quick access to permissions / profiles.

import SwiftUI

@main
struct VetraProcessesApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: model.link == .connected ? "ipad.landscape" : "ipad.landscape.slash")
        }
        .menuBarExtraStyle(.window)
    }

    init() {
        // Kick off subsystems as soon as the app launches.
        // (StateObject isn't available in init, so we start on first appearance
        //  via MenuContent.onAppear.)
    }
}

private struct MenuContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            Divider()

            statusRow(title: "Link", value: linkText, color: linkColor)
            if model.link == .connected {
                statusRow(title: "Latency",
                          value: String(format: "%.0f ms · %@", model.latencyMs, latencyQuality),
                          color: latencyColor)
            }
            statusRow(title: "Front app", value: shortBundle(model.frontApp), color: .secondary)

            Divider()

            Picker("Pointer", selection: Binding(
                get: { model.mode },
                set: { model.setMode($0) })) {
                Text("Relative (trackpad)").tag(AppModel.PositioningMode.relative)
                Text("Absolute (screen-mapped)").tag(AppModel.PositioningMode.absolute)
            }
            .pickerStyle(.radioGroup)

            Divider()

            if model.link == .waitingForPermission {
                Button("Grant Accessibility…") { Permissions.openAccessibilitySettings() }
            }
            if model.iproxyMissing {
                Label("iproxy not found — run: brew install libimobiledevice",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Button("Reveal Profiles in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([model.profileStore.storeURL])
            }

            Divider()

            Button("Quit VetraProcesses") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(14)
        .frame(width: 280)
        .onAppear { model.start() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "ipad.landscape")
            Text("VetraProcesses").font(.headline)
            Spacer()
            Circle().fill(linkColor).frame(width: 9, height: 9)
        }
    }

    private func statusRow(title: String, value: String, color: Color) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).foregroundStyle(color).font(.system(.body, design: .rounded))
        }
        .font(.callout)
    }

    private var linkText: String {
        switch model.link {
        case .waitingForPermission: return "Needs Accessibility"
        case .tunnelDown:           return "Tunnel down"
        case .waitingForDevice:     return "Waiting for iPad"
        case .connected:            return "Connected"
        }
    }

    private var linkColor: Color {
        switch model.link {
        case .connected:            return .green
        case .waitingForDevice:     return .yellow
        case .tunnelDown,
             .waitingForPermission: return .red
        }
    }

    private var latencyColor: Color {
        switch model.latencyMs {
        case ..<8:   return .green
        case ..<20:  return .yellow
        default:     return .orange
        }
    }

    private var latencyQuality: String {
        switch model.latencyMs {
        case ..<8:   return "Excellent"
        case ..<20:  return "Good"
        default:     return "Laggy"
        }
    }

    private func shortBundle(_ id: String) -> String {
        id.split(separator: ".").last.map(String.init) ?? id
    }
}
