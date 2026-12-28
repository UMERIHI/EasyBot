# GhostBot

A lightweight native macOS floating desktop companion (`GhostBot.app`) featuring a walking Call of Duty Ghost character that patrols along the bottom of your screen and opens Grok Bot when clicked.

## Features
- Transparent, borderless, always-on-top floating macOS panel (no Dock icon, stays visible across Spaces)
- Full-width edge-to-edge patrol along the bottom of the screen with a 4-step walking animation
- Interactive drag, toss, gravity, and crash-landing physics
- Single click triggers Grok Bot (Point & Chat `⌥Space` when Accessibility is enabled, or opens Grok Bot directly)
- Right-click and menu bar controls for size, pause/resume, Point & Chat, and Accessibility setup

## Build & Run (macOS)
```bash
mkdir -p ~/Applications/GhostBot.app/Contents/MacOS ~/Applications/GhostBot.app/Contents/Resources
swiftc -O main.swift -framework Cocoa -framework ApplicationServices -o ~/Applications/GhostBot.app/Contents/MacOS/GhostBot
cp Info.plist ~/Applications/GhostBot.app/Contents/Info.plist
cp ghost_idle.png ghost_walk1.png ghost_walk2.png ghost_crash.png ~/Applications/GhostBot.app/Contents/Resources/
codesign --force --deep --sign - ~/Applications/GhostBot.app
open ~/Applications/GhostBot.app
```
