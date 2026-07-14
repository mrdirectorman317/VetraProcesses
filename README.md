# VetraProcesses (Mac)

The macOS half of the VetraPad wired tablet system. A menu-bar-only agent that
receives pen/touch packets from the iPad over the USB-C cable and injects them
as real synthetic input (CGEvent), plus a per-app shortcut-button dispatcher.

The iPad half lives in the **vetrapad** repo.

```
[VetraPad · iPad] --touch/pencil--> packets --> TCP :2345 (listener on device)
        ^                                              |
        | usbmux tunnel over USB-C (iproxy / usbmuxd)  |
        v                                              v
[VetraProcesses · Mac] <-- connects localhost:2345 -- decodes --> CGEvent --> macOS
```

## What's here

| Area | Files |
|------|-------|
| Wire protocol (shared, keep identical with the iPad repo) | `VetraProcesses/Shared/PacketProtocol.swift` |
| Profile model (shared) | `VetraProcesses/Shared/ProfileModel.swift` |
| USB tunnel (iproxy lifecycle) | `VetraProcesses/Tunnel/USBTunnel.swift` |
| TCP client + latency | `VetraProcesses/Transport/MacClient.swift` |
| Event injection (mouse/scroll/keys) | `VetraProcesses/Injection/EventInjector.swift` |
| Permissions, keycode mapping | `VetraProcesses/Injection/*` |
| Per-app profiles, front-app watch, KM bridge | `VetraProcesses/Profiles/*` |
| Menu-bar app | `VetraProcesses/App/*` |
| Default button profiles | `VetraProcesses/Resources/DefaultProfiles.json` |

## Prerequisites

```bash
brew install libimobiledevice   # provides `iproxy` for the USB tunnel
brew install xcodegen           # generates the Xcode project
```

## Build & run

```bash
xcodegen generate               # creates VetraProcesses.xcodeproj
open VetraProcesses.xcodeproj
```

In Xcode set your development team, then run. On first launch it will:

1. Ask for **Accessibility** permission (required to synthesize input). Grant
   it in System Settings → Privacy & Security → Accessibility, then it resumes
   automatically.
2. Launch `iproxy 2345 2345` to open the USB tunnel (auto-relaunches on
   replug). If `iproxy` isn't found, the menu shows a hint.
3. Connect to the iPad's listener and start injecting.

The app has no Dock icon — everything is in the menu-bar item (link state,
latency, relative/absolute pointer mode, profile access).

## Per-app profiles

`Resources/DefaultProfiles.json` seeds `~/Library/Application
Support/VetraProcesses/profiles.json` on first launch. Edit that file (menu →
**Reveal Profiles in Finder**) to change the shortcut strips; changes sync to
the iPad live. Profiles are keyed by macOS bundle id, with a `fallback` used
for any app without its own entry. Ships with Resolve, Photoshop, and Lightroom
Classic strips.

Each button's action is either:
- `"action": "shortcut", "keys": "cmd+shift+r"` — a synthesized keystroke, or
- `"action": "keyboardMaestro", "macro": "Name"` — fires a Keyboard Maestro
  macro (the app stays a dumb dispatcher; KM owns the complex logic).

## Sandbox note

The App Sandbox is intentionally **off** (`VetraProcesses.entitlements`).
Injecting input into other apps, watching the frontmost app, launching
`iproxy`, and driving Keyboard Maestro all require an unsandboxed agent. This is
fine for a personal, dev-signed app and matches the spec (not App Store bound).

## Shared files (important)

`Shared/PacketProtocol.swift` and `Shared/ProfileModel.swift` are **byte-identical
copies** of the same files in the vetrapad repo. Edit one, copy it verbatim to
the other. A mismatch is silent.

## Status

Full spec build order implemented (transport, protocol, injection, letterbox
button zones, per-app profiles, APP_CHANGED live-swap, KM bridge). **Not yet
compiled/run** (developed on Linux); the first Xcode build is the point to
validate the Phase-1 ping over the cable.
