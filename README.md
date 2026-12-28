# GhostBot — macOS Desktop Companion

A fluid rigged chibi Ghost desktop buddy for macOS that patrols the bottom of your screen, performs smooth stop-look-turn transitions, tracks your cursor with his eyes and tiny rifle, fires full-screen unclipped bursts with impact sparks, and opens your chosen bot or Mac app on a single click with zero Accessibility permissions.

## Features (v9.0)
- **GhostBot Control Center (Settings window):** A native macOS window with three tabs, **Behavior**, **Connect Bot**, and **Characters**. Open it anytime from the menu bar icon or by right-clicking a character and choosing **Open GhostBot Settings…** (⌘,). Launching with `--open-settings` opens it on startup; normal launches stay quietly in the menu bar.
- **Behavior tab:** Live status card with quick actions (Open Bot, Fire Burst, Drop / Crash, Walk / Pause). Toggles for Patrol Walking, Avoid Typing Bar, Cursor Tracking Eyes & Aim, Random Shoot Bursts, and Drag & Crash Physics. Sliders for Character Size (0.65x–1.40x) and Walk Speed (40–130 pt/s), plus Shoot Frequency (Rare / Normal / Frequent) and Frame Rate (30 fps / 60 fps, default 60 fps for smooth motion on ProMotion displays). Every change applies immediately and is saved in UserDefaults.
- **Connect Bot tab:** Choose what a click opens: **Grok Bot — Main** (`grokbot://app/v1/agent?id=b7df32d5-c924-44e6-bb6b-ef2acac0625b`, default), a **Custom Bot / Deep Link URL** (`grokbot://…`, `claude://`, `chatgpt://`, `https://…`), or **Any Mac App** via **Choose App…**. **Test Action** tries it right away.
- **Characters tab:** Lists every character on screen. **+ Add Ghost Buddy** spawns another independent rigged Ghost; **+ Import Custom Character (PNG)** turns any transparent PNG into a cute hopping desktop buddy with patrol, typing-bar avoidance, drag/crash, and its own click target. Each row can rename, show/hide, choose its own target (Same as Connect Bot, Grok Bot — Main, Custom URL, Mac App), or remove extra characters. The list is saved and restored on relaunch.
- **Balanced standing stance (v9):** The back boot sits slightly behind and the front boot cleanly in front, both flat on the ground, instead of the old stacked boots. Relaxed standing adds a slight cute head tilt and gentle breathing.
- **Smooth joint transitions (v9):** Every displayed joint (legs, arms, torso lean, head tilt, body bob, tilt, squash) is critically damped toward its target, so switches between walking, idle, turning, aiming, shooting, and crash recovery do not snap. Positions are drawn with sub-pixel precision.
- **Fluid rigged walk:** 7 articulated parts, ground-locked feet, grounded 2D step-pivot turns, hover dead-zone, typing-bar avoidance, and a full-screen click-through shooting overlay, all kept from v8.
- **Zero-permission click:** Single-clicking a character opens its connected bot with no Accessibility prompt.

## Menu bar / right-click menu
Open GhostBot Settings… · Open Connected Bot · Fire Burst · Drop / Crash · Walk / Pause · Quit GhostBot

## Build & Run
```bash
swiftc -O -framework Cocoa -framework SwiftUI main.swift -o GhostBot.app/Contents/MacOS/GhostBot
```
Copy `Info.plist`, `part_*.png`, and `ghost_crash.png` into `GhostBot.app/Contents/Resources/` and launch with `open GhostBot.app` (add `--args --open-settings` to show the Control Center).
