# GhostBot

A lightweight native macOS floating desktop companion (`GhostBot.app`) featuring the cute grumpy chibi Call of Duty Ghost. He patrols along the bottom of your screen and opens Grok Bot's Main chat when clicked.

## Features
- Transparent, borderless, always-on-top floating macOS panel (no Dock icon, stays visible across Spaces)
- Full-width edge-to-edge left-right patrol along the bottom of the screen
- **4-frame human walk cycle** (contact, passing, opposite contact, opposite passing) in a three-quarter side profile, with legs swinging forward and back and a knee bend on the passing frames
- Walk animation synced to distance travelled (~7.7 fps at ~72 px/s) so his feet do not skate, plus a gentle 2.5 px bob that rises on the passing frames, a subtle 2.5° forward lean, and smooth ease-in when starting and ease-out before turning at the screen edges
- Interactive drag, toss, gravity, and crash-landing physics with a dizzy crash pose and recovery
- **Single click opens Grok Bot's Main chat** and brings Grok Bot to the foreground, with no hop and no macOS Accessibility or System Settings permission prompt
- Right-click context menu: **Open Grok Bot**, **Drop / Crash**, **Walk / Pause**, **Quit GhostBot**

## Sprites
- `ghost_idle.png` — standing
- `ghost_walk1.png` — contact, leading foot forward
- `ghost_walk2.png` — passing, standing leg planted, other knee bent and lifted
- `ghost_walk3.png` — opposite contact, other foot forward
- `ghost_walk4.png` — opposite passing
- `ghost_crash.png` — crashed, dizzy spiral eyes and stars

Each sprite is a 256×256 transparent PNG. Walk sprites are drawn facing right; the app mirrors them when Ghost walks left.

## Click behavior
A press only becomes a drag after the pointer moves at least 10 px. A clean click never lifts, hops, or drops Ghost.

A click calls:

```swift
NSWorkspace.shared.open(URL(string: "grokbot://app/v1/agent?id=b7df32d5-c924-44e6-bb6b-ef2acac0625b")!)
NSRunningApplication.runningApplications(withBundleIdentifier: "com.anysphere.sand").first?
    .activate(options: [.activateIgnoringOtherApps])
```

If Grok Bot is not running, GhostBot launches `/Applications/Grok Bot.app`. No keyboard-event simulation and no Accessibility permission are used.

## Build & Run (macOS)
```bash
mkdir -p ~/Applications/GhostBot.app/Contents/MacOS ~/Applications/GhostBot.app/Contents/Resources
swiftc -O main.swift -framework Cocoa -o ~/Applications/GhostBot.app/Contents/MacOS/GhostBot
cp Info.plist ~/Applications/GhostBot.app/Contents/Info.plist
cp ghost_idle.png ghost_walk1.png ghost_walk2.png ghost_walk3.png ghost_walk4.png ghost_crash.png ~/Applications/GhostBot.app/Contents/Resources/
codesign --force --deep --sign - ~/Applications/GhostBot.app
open ~/Applications/GhostBot.app
```
