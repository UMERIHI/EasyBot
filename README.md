# GhostBot — macOS Desktop Companion

A fluid 30 fps rigged chibi Ghost desktop buddy for macOS that patrols the bottom of your screen, tracks your cursor with his eyes and tiny rifle, fires occasional cartoon bursts, and opens your Grok Bot Main chat on a single click with zero Accessibility permissions.

## Features (v6.0)
- **Fluid 30 fps 2D Puppet Rig:** Built from 7 articulated transparent parts (`part_head`, `part_head_blink`, `part_torso`, `part_arm_gun`, `part_arm_back`, `part_leg_front`, `part_leg_back`) with ground-locked feet, subtle breathing and blinks, and zero frame jitter.
- **Stop-Check-Turn Patrol:** Smoothly decelerates to a clean standing pose at screen edges (plus occasional mid-patrol pauses), looks around, turns cleanly, and walks off without sliding.
- **Cursor Tracking & Aiming:** When your mouse pointer comes within 260 pt, Ghost pauses, turns toward the cursor, tracks it with expressive eyes, and aims his tiny rifle toward your pointer.
- **Random Shoot Bursts:** Periodically stops to fire a 3-round burst with muzzle flash, recoil, shell casings, tracer streaks, and barrel smoke (also available anytime via right-click -> **Fire Burst**).
- **Drag & Crash Physics:** Drag Ghost anywhere and drop him from height for gravity fall, bounce, and dizzy orbiting stars before he gets back up.
- **Zero-Permission Grok Bot Click:** Single-clicking Ghost opens Grok Bot directly via `grokbot://` with no macOS System Settings / Accessibility prompt.

## Build & Run
```bash
swiftc -O -framework Cocoa main.swift -o GhostBot.app/Contents/MacOS/GhostBot
```
Copy `Info.plist`, `part_*.png`, and `ghost_crash.png` into `GhostBot.app/Contents/Resources/` and launch with `open GhostBot.app`.
