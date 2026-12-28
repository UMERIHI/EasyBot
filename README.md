# GhostBot — macOS Desktop Companion

A fluid 30 fps rigged chibi Ghost desktop buddy for macOS that patrols the bottom of your screen, performs smooth stop-look-turn transitions, tracks your cursor with his eyes and tiny rifle, fires full-screen unclipped bursts with impact sparks, and opens your Grok Bot Main chat on a single click with zero Accessibility permissions.

## Features (v8.0)
- **Fluid 30 fps 2D Puppet Rig:** Built from 7 articulated transparent parts (`part_head`, `part_head_blink`, `part_torso`, `part_arm_gun`, `part_arm_back`, `part_leg_front`, `part_leg_back`) with ground-locked feet, subtle breathing and blinks, and zero frame jitter.
- **Smooth Stop-Look-Turn Patrol:** Decelerates to a neutral planted stance (`walkPhase` reset to 0), glances around for ~1s, plays a quick 0.18s grounded 2D step-pivot around his true visual center (anticipation dip, crisp flip at the midpoint, settle; horizontal scale never below 0.85, so no paper-thin flip; zero sideways jump, zero crossed boots), and keeps right-edge clearance from the bottom-right desktop mascot.
- **Cursor Tracking & Aiming:** When your mouse pointer comes within 260 pt, Ghost pauses, turns smoothly toward the cursor, tracks it with expressive eyes, and aims his tiny rifle toward your pointer. A 45 pt dead-zone around his center plus a 0.45s cooldown between hover turns stops him flipping back and forth when the cursor is near his face.
- **Full-Screen Random Target Shooting:** Periodically (or via right-click -> **Fire Burst**) picks a random on-screen target 250–900 pt away, turns toward it if behind him, and fires a 3-round burst spread 6–12° with unclipped tracers, shell casings, barrel smoke, and fading cartoon impact sparks/scorch marks on a 100% click-through overlay.
- **Drag & Crash Physics:** Drag Ghost anywhere and drop him from height for gravity fall, bounce, and dizzy orbiting stars before he gets back up.
- **Zero-Permission Grok Bot Click:** Single-clicking Ghost opens Grok Bot directly via `grokbot://` with no macOS System Settings / Accessibility prompt.

## Typing-Bar Avoidance (v8)
- Enabled by default; toggle it with right-click -> **Avoid Typing Bar** (checkmark).
- Ghost polls keyboard idle time with `CGEventSource.secondsSinceLastEventType` (combined session + HID). This reads only how long ago a key was pressed, never which key, and needs no Accessibility or Input Monitoring permission.
- If a key was pressed within the last 4 seconds and Ghost is in the center bottom typing-bar zone (20%–80% of screen width), he trots to the nearest safe side (left corner ~60–140 pt, or right side ~screenWidth-260 to screenWidth-190, clear of the desktop mascot) and waits there in his standing idle pose: breathing and blinking, no random shooting, no crossing the typing bar.
- If he is already on a safe side, he stays put. After 4 seconds without typing he resumes patrolling.
- Fallback: a click in the bottom typing-bar region (y < 160, center of the screen) while Grok Bot or a messaging/browser app is frontmost also makes him step aside for 10 seconds.

## Build & Run
```bash
swiftc -O -framework Cocoa main.swift -o GhostBot.app/Contents/MacOS/GhostBot
```
Copy `Info.plist`, `part_*.png`, and `ghost_crash.png` into `GhostBot.app/Contents/Resources/` and launch with `open GhostBot.app`.
