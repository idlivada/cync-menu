# CyncMenu

[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](LICENSE)

A lightweight, native macOS menu bar app built with Swift and SwiftUI to control **GE Cync** lightbulbs directly over the Cync Cloud API — no extra hub, Docker container, or router DNS tweaks required.

## Features

- **Native macOS Menu Bar UI (`MenuBarExtra`)**: Runs cleanly as an accessory app (`LSUIElement = true`, no Dock icon) with a dynamic lightbulb icon reflecting whether any lights are on.
- **Full Light Controls**:
  - Master **All On / All Off** toggle
  - Room/group power toggles & shared room brightness sliders
  - Per-bulb power toggle & brightness slider (1–100%)
  - Tunable White color temperature slider (2000K–7000K) with quick presets (Candle, Warm, Neutral, Daylight)
  - Full RGB color swatches + native macOS color picker
- **Live State Sync**: Maintains a persistent TLS connection (`cm.gelighting.com:23779`) so changes made from the Cync mobile app or wall switches stay in sync.
- **Secure & Resilient**:
  - Two-step email 2FA sign-in with session tokens stored in macOS Keychain
  - Debounced slider commands with optimistic UI updates
  - Automatic reconnection after Mac sleep/wake or Wi-Fi changes
  - Optional **Launch at Login** (`SMAppService`)
- **CLI Tool (`cync-cli`)**: Control and inspect bulbs straight from the terminal.

## Requirements

- macOS 14.0 (Sonoma) or later
- Swift 6 / Xcode Command Line Tools (`xcode-select --install`)
- GE Cync Wi-Fi ("Direct Connect") or Matter-compatible bulbs paired in the **GE Cync mobile app** under your **primary** Cync account

## Project Structure

```text
├── Package.swift
├── Sources/
│   ├── CyncKit/        # Reusable Swift library (2FA REST auth, binary packet codec, TLS socket, Keychain)
│   ├── CyncCLI/        # Command-line tool for testing and scripting
│   └── CyncMenu/       # SwiftUI macOS menu bar application
├── Tests/
│   └── CyncKitTests/   # Binary packet encoding & state-frame decoding self-tests
└── Scripts/
    └── bundle.sh       # Builds a standalone CyncMenu.app bundle
```

## Getting Started

### Build & Run the Menu Bar App

```bash
./Scripts/bundle.sh
open build/CyncMenu.app
```

To install permanently, copy `build/CyncMenu.app` to `/Applications`, then enable **Launch at Login** in `CyncMenu` → Settings.

### Using the CLI (`cync-cli`)

`cync-cli` and `CyncMenu.app` share the same macOS Keychain session, so signing in with either authorizes both.

```bash
swift build --product cync-cli

# Sign in (prompts for email, password, and 6-digit email 2FA code)
.build/debug/cync-cli login

# List discovered homes, rooms, bulbs, and live states
.build/debug/cync-cli list

# Control bulbs by index or name
.build/debug/cync-cli on 0
.build/debug/cync-cli brightness 0 50
.build/debug/cync-cli temp 0 2700
.build/debug/cync-cli rgb 0 0 80 255 100
.build/debug/cync-cli off 0
```

### Run Protocol Self-Tests

```bash
swift run CyncSelfTest
```

## Disclaimer

This project is an independent, unofficial client that uses the reverse-engineered GE Cync cloud protocol and is not affiliated with or endorsed by GE Lighting or Savant Systems.

## License

This project is licensed under the **MIT + NO CLAUDE License (`MITNC-1.0` / `LicenseRef-MITNC-1.0`)**. See [LICENSE](LICENSE) for full terms.
