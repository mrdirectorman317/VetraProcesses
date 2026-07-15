//  VetraProcessesApp.swift  (Mac)
//
//  Menu-bar-only app (no dock icon — LSUIElement is set in Info.plist).
//  Uses SwiftUI's MenuBarExtra, the modern equivalent of hand-rolling an
//  NSStatusItem. The menu shows link state, latency, positioning mode, and
//  quick access to permissions / profiles.
//
//  Startup note: with .menuBarExtraStyle(.window) the menu *content* isn't
//  built until the user clicks the status item — so subsystems must NOT boot
//  from MenuContent.onAppear (the app would sit dead until the first click).
//  The status-item *label* renders immediately at launch, so that's where
//  AppModel.start() is kicked off. start() is idempotent, and MenuContent
//  keeps a belt-and-braces call.

import SwiftUI

@main
struct VetraProcessesApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            MenuBarIcon(model: model)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarIcon: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Image(systemName: model.link == .connected ? "ipad.landscape" : "ipad.landscape.slash")
            .onAppear { model.start() }   // fires at launch — see header note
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
            statusRow(title: "Front app", value: model.frontApp, color: .secondary)

            if let hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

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
                Label("iproxy not found — install with Homebrew:",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Button("Copy “brew install libimobiledevice”") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("brew install libimobiledevice", forType: .string)
                }
                .font(.caption)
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

    /// One next-step sentence per non-connected state, so the user never has
    /// to guess what the app is waiting on.
    private var hint: String? {
        switch model.link {
        case .waitingForPermission:
            return "Allow VetraProcesses under System Settings → Privacy & Security → Accessibility."
        case .tunnelDown:
            return model.iproxyMissing ? nil : "Starting the USB tunnel…"
        case .waitingForDevice:
            return "Open VetraPad on your iPad and connect the USB\u{2011}C cable."
        case .connected:
            return nil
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
}
