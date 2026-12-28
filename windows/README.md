# GhostBot for Windows

Native per-pixel alpha transparent Windows desktop companion built in pure C# (.NET Framework 4.x — compiles with Windows' built-in `csc.exe`, zero third-party runtime downloads required!).

## Features
- **Fluid 30/60 fps Rigged Chibi Ghost:** Walks above the Windows taskbar (`WorkingArea`), grounded 2D step-pivot turns, idle breathing & blinks, cursor-tracking eyes & rifle aiming, random 3-round shoot bursts with full-screen click-through tracers & sparks, and drag-and-drop crash physics with orbiting stars.
- **TRUE Windows Hidden-Apps Vault (`SW_HIDE`):**
  - Pick any running apps in **Settings -> Hidden Vault**.
  - **Double-click Ghost** to hide all Vault windows off-screen **and completely off the Windows Taskbar**.
  - **Auto-hide on minimize:** Minimizing any Vault window sends it straight into Ghost and off the Taskbar.
  - **3-Drop Unlock Gesture:** Drop Ghost **3 times within 10 seconds** to pop open the floating **Vault Bar** for 20 seconds and restore any hidden window.
  - **Safety Net:** Exiting GhostBot always restores every hidden window automatically so nothing can ever be lost.
- **System Tray + Stealth Disappear Mode:** Hide Ghost completely off-screen and bring him back from the Windows system tray (the Hidden Vault stays locked until 3 drops in 10s).

## Build & Run
Make sure the `assets\` folder (containing `part_*.png` and `ghost_crash.png`) sits next to `GhostBot.exe`, then run:
```bat
build.bat
GhostBot.exe
```
