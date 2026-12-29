# EasyBot

EasyBot v2 is a lightweight macOS desktop pet and app launcher. A grumpy chibi Ghost walks around your desktop, follows your mouse, and moves out of the way while you type. Click Ghost to open a GTA V-style half-ring of apps and windows.

EasyBot was previously named GhostBot. The original version is preserved on the [`v1` branch](https://github.com/UMERIHI/EasyBot/tree/v1).

## Features

- **Code-drawn character:** Ghost is rendered from vector shapes in `characters/ghost.svg` using Rust and AppKit. The character uses no PNG or video assets.
- **Radial wheel:** Choose between **App Drawer**, for launching apps, and **Open Windows**, for switching between windows. All apps appear on the ring at once.
- **Live window previews:** Hover over an app to see previews of all its windows. Click a card to switch to that window, or click its × to close it.
- **Hidden Vault:** Add a whole app or an individual window to the vault with a right-click or Control-click on the wheel. The lock button in the center of the ring opens the vault after Touch ID or your Mac password, where you can restore hidden items.
- **Stealth mode:** Hide EasyBot itself and bring it back from the menu bar.
- **Permissions setup:** A setup screen and a Permissions section in Settings show the status of Accessibility and Screen Recording and open the corresponding System Settings pages.
- **Low resource use:** The Rust core is built as an optimized release static library and is linked into a native AppKit app. The core has no external crate dependencies.

## Usage

- Click Ghost to open the wheel in your selected mode.
- Right-click Ghost, or use the EasyBot icon in the menu bar, to switch modes, open the vault, pause patrolling, toggle stealth mode, or open Settings.
- Double-click Ghost to hide your vault items.
- Quit and relaunch EasyBot after enabling Screen Recording so window previews can appear.

## Permissions

- **Accessibility:** Lists individual windows, closes windows from their cards, hides single windows in the vault, and lets Ghost move away while you type.
- **Screen Recording:** Provides live window previews and window titles.

## Build

Requirements: a Mac with Apple's Command Line Tools (or Xcode) for the Swift compiler, and [Rust and Cargo](https://rustup.rs/). Live previews use APIs available on macOS 14 and later.

```bash
xcode-select --install   # if the Command Line Tools are not installed
git clone https://github.com/UMERIHI/EasyBot.git
cd EasyBot
./build_macos.sh
open ~/Applications/EasyBot.app
```

The script builds the Rust core, compiles the Swift app, signs it, and installs it to `~/Applications/EasyBot.app`. Quit any running copy of EasyBot before rebuilding. To install elsewhere, set `EASYBOT_APP_DIR`:

```bash
EASYBOT_APP_DIR="$HOME/Applications/EasyBot-test.app" ./build_macos.sh
```

### Code signing

The default development setup signs with a local identity named **EasyBot Local Signing**, stored in the keychain `~/.easybot-signing/easybot-signing.keychain-db`. That keychain is private and is not part of this repository. A stable identity lets macOS keep Accessibility and Screen Recording permissions across rebuilds.

- To sign builds with a stable identity, create your own code-signing certificate named **EasyBot Local Signing** and store it in a keychain at that path. If the keychain is locked, set `EASYBOT_SIGNING_PASSWORD` to its password before running the build, or unlock it yourself with `security unlock-keychain`.
- If no such identity exists, the script automatically signs the app ad hoc. You can also use your own signing identity by changing the `codesign` command in `build_macos.sh`.

## Project structure

```text
build_macos.sh       Builds, signs, and installs the app
easybot-core/        Rust core: animation and movement engine, SVG parsing, C interface
macos/               Swift/AppKit renderer, windows, radial wheel, vault, and settings
characters/ghost.svg Vector artwork for Ghost
```
