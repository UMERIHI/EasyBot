# GhostBot v10 — Articulated Chibi Ghost Desktop Companion (macOS)

A native macOS desktop companion featuring an articulated 7-part chibi Ghost who patrols your bottom screen edge, avoids your typing bar, tracks your cursor, fires full-screen bursts, hides secret Vault apps, and connects to any bot or Mac app.

## What's New in v10
- **Crisp separated chibi boots:** Slimmed and ink-outlined leg/boot sprites (`part_leg_front.png`, `part_leg_back.png`) with widened hip separation and a gentle standing A-stance so both boots stand clearly apart on the ground.
- **Full-body Settings preview:** Control Center header card and Characters rows now display Ghost's full standing body (`ghost_preview_full.png`).
- **Secret Hidden-Apps Vault (Vault tab):**
  - Pick any running or installed Mac apps to store inside Ghost's Hidden Vault.
  - **Double-click Ghost** to immediately hide all Vault apps off-screen with zero minimized Dock thumbnails.
  - Optional **Auto-Hide on Minimize** automatically hides Vault apps into Ghost when their windows are minimized.
  - **3-Drop Unlock Gesture:** Drag & drop Ghost **3 times within 10 seconds** to unlock the floating **Vault Bar** beside Ghost for a configurable duration (`10–60s`) with a live countdown and **Lock Now** button. Clicking any app immediately unhides and activates it.
- **Stealth / Disappear Mode:** Hide Ghost completely off-screen from the menu bar, right-click menu, or Settings window. Bring him back anytime from the macOS menu bar icon (**Show Ghost**) — reopening keeps the Hidden Vault locked until you perform the 3-drop unlock gesture.

## Core Features
- **GhostBot Control Center (`⌘,`):** 4-tab native SwiftUI Settings window (**Behavior**, **Connect Bot**, **Vault**, **Characters**).
- **Fluid 60 / 30 fps rigged puppet:** Ground-locked walk cycle, grounded 2D step-pivot turns, cursor-tracking eyes & rifle aiming, typing-bar avoidance, drag & crash physics, and full-screen click-through shooting overlay.
- **Zero-permission click:** Single-clicking opens your connected bot or Mac app with no Accessibility prompt.

## Build & Run
```bash
swiftc -O -framework Cocoa -framework SwiftUI main.swift -o GhostBot.app/Contents/MacOS/GhostBot
```
Copy `Info.plist`, `part_*.png`, `ghost_crash.png`, and `ghost_preview_full.png` into `GhostBot.app/Contents/Resources/` and launch with `open GhostBot.app` (add `--args --open-settings` or `--args --open-vault` to open the Control Center).
