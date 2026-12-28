# GhostBot

A lightweight macOS desktop companion featuring a grumpy chibi Ghost who walks smoothly along the bottom of your screen and opens Grok Bot on click.

## What's New in v5.0
- **Fluid 30 FPS Articulated 2D Rig:** Replaced static frame flipping with a Spine/Live2D-style CoreGraphics puppet rig built from one consistent high-res chibi Ghost (`part_head`, `part_head_blink`, `part_torso`, `part_arm_gun`, `part_arm_back`, `part_leg_front`, `part_leg_back`).
- **Strict 30 FPS Cap:** Timer runs at `1.0 / 30.0` seconds with clamped `dt` (`<= 0.05s`) for silky-smooth, low-CPU animation.
- **Ground-Locked Human Walk Kinematics:** Continuous distance-driven `walkPhase` (zero foot skating), 180° out-of-phase leg swing (`±29°`), natural swing foot lift, ground-locked IK hips with automatic double-frequency walk bounce, forward lean, secondary-motion head lag, counter-swinging arms, idle breathing, and periodic eye blinks.
- **Playful Drag & 30 FPS Crash Stars:** Legs dangle and kick with pendulum physics while dragged; dropping him triggers a gravity fall and crash pose with 30 FPS orbiting cartoon stars before he stands back up.
- **Zero-Permission, Zero-Hop Click:** Single-clicking opens Grok Bot's Main chat directly via `grokbot://` without hopping or requesting Accessibility permission.

## Controls
- **Left-click:** Opens Grok Bot Main chat.
- **Drag & drop:** Pick him up and toss/drop him for a crash landing.
- **Right-click / Menu bar icon:** `Open Grok Bot`, `Drop / Crash`, `Walk / Pause`, `Quit GhostBot`.

## Build on macOS
```bash
swiftc -O -framework Cocoa main.swift -o GhostBot.app/Contents/MacOS/GhostBot
```
