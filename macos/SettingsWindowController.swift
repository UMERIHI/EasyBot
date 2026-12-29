import AppKit
import UniformTypeIdentifiers

final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSTabViewDelegate {
    var onClose: (() -> Void)?
    var onTestShoot: (() -> Void)?
    var onToggleStealth: (() -> Void)?
    var onShowPermissionsSetup: (() -> Void)?

    private var tabView: NSTabView!
    private var previewRig: RigView!
    private var modeSegment: NSSegmentedControl!
    private var pinnedStack: NSStackView!
    private var scaleSlider: NSSlider!
    private var scaleValueLabel: NSTextField!
    private var patrolCheck: NSButton!
    private var shootCheck: NSButton!
    private var avoidBarCheck: NSButton!
    private var fpsSegment: NSSegmentedControl!

    private var vaultStack: NSStackView!
    private var scan = 0
    private var vaultAuthCheck: NSButton!
    private var permPollTimer: Timer?
    private var permAXBadge: NSTextField!
    private var permAXBtn: NSButton!
    private var permAXDisableBtn: NSButton!
    private var permSRBadge: NSTextField!
    private var permSRBtn: NSButton!
    private var permSRDisableBtn: NSButton!
    private var permNoteLabel: NSTextField!
    private var charStack: NSStackView!

    private var liveCandidates: [String: LiveWindowInfo] = [:]
    private var displayedVaultCandidates: [VaultItem] = []

    init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 650, height: 550),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "EasyBot v2 — Control Center"
        win.isReleasedWhenClosed = false
        win.center()
        super.init(window: win)
        win.delegate = self
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) {
        stopPermPolling()
        onClose?()
    }

    func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        if (tabViewItem?.identifier as? String) == "permissions" {
            refreshPermissionsTab()
            startPermPolling()
        } else {
            stopPermPolling()
        }
    }

    private func startPermPolling() {
        stopPermPolling()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshPermissionsTab()
        }
        RunLoop.main.add(t, forMode: .common)
        permPollTimer = t
    }

    private func stopPermPolling() {
        permPollTimer?.invalidate()
        permPollTimer = nil
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        content.wantsLayer = true

        tabView = NSTabView(frame: content.bounds.insetBy(dx: 12, dy: 12))
        tabView.autoresizingMask = [.width, .height]
        tabView.delegate = self

        let generalItem = NSTabViewItem(identifier: "general")
        generalItem.label = "Modes & Motion"
        generalItem.view = buildGeneralTab()
        tabView.addTabViewItem(generalItem)

        let vaultItem = NSTabViewItem(identifier: "vault")
        vaultItem.label = "Unified Vault"
        vaultItem.view = buildVaultTab()
        tabView.addTabViewItem(vaultItem)

        let charsItem = NSTabViewItem(identifier: "chars")
        charsItem.label = "Characters (SVG)"
        charsItem.view = buildCharactersTab()
        tabView.addTabViewItem(charsItem)

        let permItem = NSTabViewItem(identifier: "permissions")
        permItem.label = "Permissions"
        permItem.view = buildPermissionsTab()
        tabView.addTabViewItem(permItem)

        content.addSubview(tabView)
    }

    private func buildGeneralTab() -> NSView {
        let s = SettingsStore.shared.settings
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 610, height: 485))

        // Left: Full-body shaded Ghost SVG preview card
        let card = NSView(frame: NSRect(x: 16, y: 230, width: 170, height: 240))
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.14, alpha: 1.0).cgColor
        card.layer?.cornerRadius = 14
        card.layer?.borderWidth = 1
        card.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.12).cgColor
        v.addSubview(card)

        previewRig = RigView(frame: NSRect(x: 10, y: 30, width: 150, height: 196))
        _ = previewRig.loadSVG(path: SettingsStore.shared.resolvedCharacterPath())
        card.addSubview(previewRig)

        let caption = NSTextField(labelWithString: "100% Pure SVG · 0% Idle CPU")
        caption.font = .systemFont(ofSize: 10, weight: .medium)
        caption.textColor = NSColor(calibratedWhite: 0.72, alpha: 1.0)
        caption.alignment = .center
        caption.frame = NSRect(x: 4, y: 8, width: 162, height: 16)
        card.addSubview(caption)

        let testShotBtn = NSButton(title: "Test Shoot", target: self, action: #selector(testShotClicked))
        testShotBtn.bezelStyle = .rounded
        testShotBtn.frame = NSRect(x: 16, y: 192, width: 170, height: 28)
        v.addSubview(testShotBtn)

        let stealthBtn = NSButton(title: "Hide EasyBot (Stealth)", target: self, action: #selector(stealthClicked))
        stealthBtn.bezelStyle = .rounded
        stealthBtn.frame = NSRect(x: 16, y: 158, width: 170, height: 28)
        v.addSubview(stealthBtn)

        // Right column: Mode Switcher + Pinned Apps + Motion Controls
        let rx: CGFloat = 204
        let rw: CGFloat = 390

        let modeLbl = NSTextField(labelWithString: "Click Action Mode (extensible for future modes)")
        modeLbl.font = .systemFont(ofSize: 12, weight: .semibold)
        modeLbl.frame = NSRect(x: rx, y: 452, width: rw, height: 18)
        v.addSubview(modeLbl)

        modeSegment = NSSegmentedControl(labels: ["Mode 1: App Drawer", "Mode 2: Open Windows"], trackingMode: .selectOne, target: self, action: #selector(modeChanged))
        modeSegment.selectedSegment = s.clickMode == .appDrawer ? 0 : 1
        modeSegment.frame = NSRect(x: rx, y: 422, width: rw, height: 26)
        v.addSubview(modeSegment)

        let pinHeader = NSTextField(labelWithString: "App Drawer Pinned Apps (Mode 1)")
        pinHeader.font = .systemFont(ofSize: 12, weight: .semibold)
        pinHeader.frame = NSRect(x: rx, y: 392, width: 250, height: 18)
        v.addSubview(pinHeader)

        let addPinBtn = NSButton(title: "+ Pin App…", target: self, action: #selector(pinAppClicked))
        addPinBtn.bezelStyle = .rounded
        addPinBtn.controlSize = .small
        addPinBtn.frame = NSRect(x: rx + rw - 92, y: 389, width: 92, height: 22)
        v.addSubview(addPinBtn)

        let pinScroll = NSScrollView(frame: NSRect(x: rx, y: 240, width: rw, height: 144))
        pinScroll.hasVerticalScroller = true
        pinScroll.borderType = .bezelBorder
        pinnedStack = NSStackView()
        pinnedStack.orientation = .vertical
        pinnedStack.alignment = .leading
        pinnedStack.spacing = 4
        pinnedStack.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        pinnedStack.translatesAutoresizingMaskIntoConstraints = false
        pinScroll.documentView = pinnedStack
        v.addSubview(pinScroll)
        reloadPinnedList()

        // Motion controls below
        let scaleLbl = NSTextField(labelWithString: "Bot Size")
        scaleLbl.font = .systemFont(ofSize: 12, weight: .semibold)
        scaleLbl.frame = NSRect(x: rx, y: 204, width: 90, height: 18)
        v.addSubview(scaleLbl)

        scaleValueLabel = NSTextField(labelWithString: String(format: "%.0f%%", s.scale * 100))
        scaleValueLabel.alignment = .right
        scaleValueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        scaleValueLabel.frame = NSRect(x: rx + rw - 54, y: 204, width: 54, height: 18)
        v.addSubview(scaleValueLabel)

        scaleSlider = NSSlider(value: s.scale, minValue: 0.55, maxValue: 1.65, target: self, action: #selector(scaleChanged))
        scaleSlider.frame = NSRect(x: rx, y: 180, width: rw, height: 20)
        v.addSubview(scaleSlider)

        patrolCheck = NSButton(checkboxWithTitle: "Autonomous desktop patrol (sleeps at 0% CPU when idle)", target: self, action: #selector(togglesChanged))
        patrolCheck.state = s.patrolEnabled ? .on : .off
        patrolCheck.frame = NSRect(x: rx, y: 148, width: rw, height: 20)
        v.addSubview(patrolCheck)

        shootCheck = NSButton(checkboxWithTitle: "Enable tactical shoot bursts", target: self, action: #selector(togglesChanged))
        shootCheck.state = s.shootBurstsEnabled ? .on : .off
        shootCheck.frame = NSRect(x: rx, y: 122, width: rw, height: 20)
        v.addSubview(shootCheck)

        avoidBarCheck = NSButton(checkboxWithTitle: "Avoid bottom-center typing bar zone", target: self, action: #selector(togglesChanged))
        avoidBarCheck.state = s.avoidTypingBar ? .on : .off
        avoidBarCheck.frame = NSRect(x: rx, y: 96, width: rw, height: 20)
        v.addSubview(avoidBarCheck)

        let fpsLbl = NSTextField(labelWithString: "Active Motion FPS:")
        fpsLbl.font = .systemFont(ofSize: 12, weight: .semibold)
        fpsLbl.frame = NSRect(x: rx, y: 60, width: 130, height: 18)
        v.addSubview(fpsLbl)

        fpsSegment = NSSegmentedControl(labels: ["30 FPS (Lightest)", "60 FPS (Ultra)"], trackingMode: .selectOne, target: self, action: #selector(fpsChanged))
        fpsSegment.selectedSegment = s.fps >= 50 ? 1 : 0
        fpsSegment.frame = NSRect(x: rx + 132, y: 55, width: 230, height: 24)
        v.addSubview(fpsSegment)

        return v
    }

    private func reloadPinnedList() {
        pinnedStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let pins = SettingsStore.shared.settings.pinnedApps
        for (idx, p) in pins.enumerated() {
            let row = NSView(frame: NSRect(x: 0, y: 0, width: 356, height: 24))
            row.translatesAutoresizingMaskIntoConstraints = false
            row.widthAnchor.constraint(equalToConstant: 356).isActive = true
            row.heightAnchor.constraint(equalToConstant: 24).isActive = true

            let iv = NSImageView(frame: NSRect(x: 2, y: 3, width: 18, height: 18))
            iv.image = NSWorkspace.shared.icon(forFile: p.appPath)
            row.addSubview(iv)

            let lbl = NSTextField(labelWithString: p.name)
            lbl.font = .systemFont(ofSize: 12)
            lbl.frame = NSRect(x: 26, y: 3, width: 250, height: 18)
            row.addSubview(lbl)

            let rm = NSButton(title: "Remove", target: self, action: #selector(removePinClicked(_:)))
            rm.tag = idx
            rm.bezelStyle = .rounded
            rm.controlSize = .mini
            rm.frame = NSRect(x: 288, y: 3, width: 62, height: 18)
            row.addSubview(rm)

            pinnedStack.addArrangedSubview(row)
        }
    }

    private func buildVaultTab() -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 610, height: 485))

        let desc = NSTextField(wrappingLabelWithString: "Unified Hidden Vault (works in BOTH Mode 1 & Mode 2): check any whole app OR specific open window below. Double-click EasyBot to hide them silently; click the Lock button on the ring hub to authenticate and open your Vault.")
        desc.font = .systemFont(ofSize: 11.5)
        desc.textColor = .secondaryLabelColor
        desc.frame = NSRect(x: 16, y: 434, width: 578, height: 38)
        v.addSubview(desc)

        vaultAuthCheck = NSButton(checkboxWithTitle: "Require Touch ID / password to open vault", target: self, action: #selector(vaultAuthChanged))
        vaultAuthCheck.state = SettingsStore.shared.settings.vaultRequireAuth ? .on : .off
        vaultAuthCheck.frame = NSRect(x: 16, y: 404, width: 340, height: 22)
        v.addSubview(vaultAuthCheck)

        let scroll = NSScrollView(frame: NSRect(x: 16, y: 56, width: 578, height: 340))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        vaultStack = NSStackView()
        vaultStack.orientation = .vertical
        vaultStack.alignment = .leading
        vaultStack.spacing = 5
        vaultStack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        vaultStack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = vaultStack
        v.addSubview(scroll)
        refreshVaultClicked()

        let addBtn = NSButton(title: "+ Add Any App…", target: self, action: #selector(addAnyVaultApp))
        addBtn.bezelStyle = .rounded
        addBtn.frame = NSRect(x: 16, y: 18, width: 140, height: 28)
        v.addSubview(addBtn)

        let refreshBtn = NSButton(title: "Refresh Open Windows", target: self, action: #selector(refreshVaultClicked))
        refreshBtn.bezelStyle = .rounded
        refreshBtn.frame = NSRect(x: 166, y: 18, width: 164, height: 28)
        v.addSubview(refreshBtn)

        let hideNowBtn = NSButton(title: "Hide Vault Now", target: self, action: #selector(hideVaultNowClicked))
        hideNowBtn.bezelStyle = .rounded
        hideNowBtn.frame = NSRect(x: 340, y: 18, width: 124, height: 28)
        v.addSubview(hideNowBtn)

        let unlockBtn = NSButton(title: "Unlock Vault", target: self, action: #selector(unlockVaultClicked))
        unlockBtn.bezelStyle = .rounded
        unlockBtn.frame = NSRect(x: 472, y: 18, width: 122, height: 28)
        v.addSubview(unlockBtn)

        return v
    }

    private func reloadVaultList() {
        scan += 1
        let request = scan
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let groups = VaultManager.shared.listOpenAppsAndWindows()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.scan == request else { return }
                self.displayVault(groups)
            }
        }
    }

    private func displayVault(_ groups: [LiveAppGroup]) {
        vaultStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        displayedVaultCandidates = []
        liveCandidates.removeAll()

        let existing = SettingsStore.shared.settings.vaultItems
        let existingIds = Set(existing.map { $0.id })
        var seen = Set<String>()

        // 1. Existing Vault items first (apps + specific windows)
        for item in existing {
            seen.insert(item.id)
            displayedVaultCandidates.append(item)
        }

        // 2. Live running apps + their individual windows
        for g in groups {
            let appItem = VaultItem.app(name: g.appName, bundleId: g.bundleId)
            if !seen.contains(appItem.id) {
                seen.insert(appItem.id)
                displayedVaultCandidates.append(appItem)
            }
            for w in g.windows {
                let winItem = VaultManager.shared.candidate(w, siblings: g.windows)
                liveCandidates[winItem.id] = w
                if !seen.contains(winItem.id) {
                    seen.insert(winItem.id)
                    displayedVaultCandidates.append(winItem)
                }
            }
        }

        for (idx, item) in displayedVaultCandidates.enumerated() {
            let prefix = item.kind == .window ? "    ↳ [Window] \(item.windowTitle ?? "Window")  —  \(item.appName)" : "[App] \(item.appName)"
            let cb = NSButton(checkboxWithTitle: prefix, target: self, action: #selector(vaultItemToggled(_:)))
            cb.tag = idx
            cb.state = existingIds.contains(item.id) ? .on : .off
            cb.font = item.kind == .window ? .systemFont(ofSize: 11.5) : .systemFont(ofSize: 12, weight: .semibold)
            vaultStack.addArrangedSubview(cb)
        }
    }

    private func buildCharactersTab() -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 610, height: 485))

        let desc = NSTextField(wrappingLabelWithString: "100% pure code-based rigged .svg characters (zero PNGs/video). Import any custom SVG with named bone groups (head, eyes, torso, pelvis, leg_back, leg_front, arm_back, arm_front) and linear/radial gradients.")
        desc.font = .systemFont(ofSize: 12)
        desc.textColor = .secondaryLabelColor
        desc.frame = NSRect(x: 16, y: 428, width: 578, height: 42)
        v.addSubview(desc)

        let scroll = NSScrollView(frame: NSRect(x: 16, y: 74, width: 578, height: 342))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        charStack = NSStackView()
        charStack.orientation = .vertical
        charStack.alignment = .leading
        charStack.spacing = 8
        charStack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        charStack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = charStack
        v.addSubview(scroll)
        reloadCharactersList()

        let importBtn = NSButton(title: "+ Import Rigged .svg Character…", target: self, action: #selector(importSVGClicked))
        importBtn.bezelStyle = .rounded
        importBtn.frame = NSRect(x: 16, y: 26, width: 240, height: 30)
        v.addSubview(importBtn)

        return v
    }

    private func reloadCharactersList() {
        charStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let activePath = SettingsStore.shared.resolvedCharacterPath()
        let chars = SettingsStore.shared.allCharacters()

        for (idx, c) in chars.enumerated() {
            let row = NSView(frame: NSRect(x: 0, y: 0, width: 540, height: 76))
            row.translatesAutoresizingMaskIntoConstraints = false
            row.widthAnchor.constraint(equalToConstant: 540).isActive = true
            row.heightAnchor.constraint(equalToConstant: 76).isActive = true
            row.wantsLayer = true
            let isSelected = (c.path == activePath)
            row.layer?.backgroundColor = (isSelected ? NSColor.controlAccentColor.withAlphaComponent(0.18) : NSColor(calibratedWhite: 0.5, alpha: 0.08)).cgColor
            row.layer?.cornerRadius = 10

            let thumb = RigView(frame: NSRect(x: 8, y: 6, width: 54, height: 64))
            _ = thumb.loadSVG(path: c.path)
            row.addSubview(thumb)

            let nameLbl = NSTextField(labelWithString: c.name)
            nameLbl.font = .systemFont(ofSize: 13, weight: .semibold)
            nameLbl.frame = NSRect(x: 72, y: 42, width: 320, height: 18)
            row.addSubview(nameLbl)

            let subLbl = NSTextField(labelWithString: c.isBundled ? "Built-in flagship 3/4 shaded SVG rig" : c.path)
            subLbl.font = .systemFont(ofSize: 11)
            subLbl.textColor = .secondaryLabelColor
            subLbl.lineBreakMode = .byTruncatingMiddle
            subLbl.frame = NSRect(x: 72, y: 20, width: 320, height: 16)
            row.addSubview(subLbl)

            let btn = NSButton(title: isSelected ? "Active" : "Select", target: self, action: #selector(selectCharClicked(_:)))
            btn.tag = idx
            btn.isEnabled = !isSelected
            btn.bezelStyle = .rounded
            btn.frame = NSRect(x: 440, y: 24, width: 84, height: 28)
            row.addSubview(btn)

            charStack.addArrangedSubview(row)
        }
    }

    // MARK: - Actions

    @objc private func modeChanged() {
        let mode: ClickActionMode = modeSegment.selectedSegment == 0 ? .appDrawer : .openWindows
        SettingsStore.shared.update { $0.clickMode = mode }
    }

    @objc private func pinAppClicked() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            let bundle = Bundle(url: url)
            let bid = bundle?.bundleIdentifier ?? url.lastPathComponent
            let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            SettingsStore.shared.update { s in
                if !s.pinnedApps.contains(where: { $0.bundleId == bid }) {
                    s.pinnedApps.append(PinnedAppEntry(name: name, bundleId: bid, appPath: url.path))
                }
            }
            reloadPinnedList()
        }
    }

    @objc private func removePinClicked(_ sender: NSButton) {
        SettingsStore.shared.update { s in
            if sender.tag >= 0 && sender.tag < s.pinnedApps.count {
                s.pinnedApps.remove(at: sender.tag)
            }
        }
        reloadPinnedList()
    }

    @objc private func scaleChanged() {
        let val = scaleSlider.doubleValue
        scaleValueLabel.stringValue = String(format: "%.0f%%", val * 100)
        SettingsStore.shared.update { $0.scale = val }
    }

    @objc private func togglesChanged() {
        SettingsStore.shared.update {
            $0.patrolEnabled = (patrolCheck.state == .on)
            $0.shootBurstsEnabled = (shootCheck.state == .on)
            $0.avoidTypingBar = (avoidBarCheck.state == .on)
        }
    }

    @objc private func fpsChanged() {
        let fps = fpsSegment.selectedSegment == 1 ? 60 : 30
        SettingsStore.shared.update { $0.fps = fps }
    }

    @objc private func testShotClicked() { onTestShoot?() }
    @objc private func stealthClicked() { onToggleStealth?() }

    @objc private func grantRecording() { VaultManager.shared.openRecordingSettings() }

    @objc private func grantAXClicked() {
        VaultManager.shared.openAccessibilitySettings()
    }

    @objc private func vaultItemToggled(_ sender: NSButton) {
        guard sender.tag >= 0 && sender.tag < displayedVaultCandidates.count else { return }
        let item = displayedVaultCandidates[sender.tag]
        let member = SettingsStore.shared.settings.vaultItems.contains { $0.id == item.id }
        if member != (sender.state == .on) {
            VaultManager.shared.toggle(item, window: liveCandidates[item.id])
        }
    }

    @objc private func addAnyVaultApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url,
           let bundle = Bundle(url: url), let bid = bundle.bundleIdentifier {
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            let item = VaultItem.app(name: name, bundleId: bid)
            SettingsStore.shared.update { s in
                if !s.vaultItems.contains(where: { $0.id == item.id }) {
                    s.vaultItems.append(item)
                }
            }
            reloadVaultList()
        }
    }

    private func buildPermissionsTab() -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 610, height: 485))

        let hdr = NSTextField(labelWithString: "macOS Permissions")
        hdr.font = .systemFont(ofSize: 15, weight: .bold)
        hdr.frame = NSRect(x: 18, y: 446, width: 300, height: 22)
        v.addSubview(hdr)

        let sub = NSTextField(wrappingLabelWithString: "See what EasyBot can access, click any row to open its System Settings pane, or reset a permission directly from here.")
        sub.font = .systemFont(ofSize: 11.5)
        sub.textColor = .secondaryLabelColor
        sub.frame = NSRect(x: 18, y: 412, width: 574, height: 30)
        v.addSubview(sub)

        let (axRow, axBadge, axOpen, axDis) = makeSettingsPermRow(
            frame: NSRect(x: 18, y: 300, width: 574, height: 98),
            title: "Accessibility",
            description: "Lists individual windows, enables the card close (×) button, hides single windows in the Vault, and lets Ghost move out of the way when you type.",
            openAction: #selector(grantAXClicked),
            disableAction: #selector(disableAXClicked)
        )
        permAXBadge = axBadge
        permAXBtn = axOpen
        permAXDisableBtn = axDis
        v.addSubview(axRow)

        let (srRow, srBadge, srOpen, srDis) = makeSettingsPermRow(
            frame: NSRect(x: 18, y: 188, width: 574, height: 98),
            title: "Screen Recording",
            description: "Shows live window preview thumbnails and window titles on the ring cards.",
            openAction: #selector(grantRecording),
            disableAction: #selector(disableSRClicked)
        )
        permSRBadge = srBadge
        permSRBtn = srOpen
        permSRDisableBtn = srDis
        v.addSubview(srRow)

        permNoteLabel = NSTextField(wrappingLabelWithString: "Note: After enabling or disabling a permission, you may need to relaunch EasyBot for macOS to apply the change.")
        permNoteLabel.font = .systemFont(ofSize: 11.5)
        permNoteLabel.textColor = .secondaryLabelColor
        permNoteLabel.frame = NSRect(x: 18, y: 132, width: 574, height: 38)
        v.addSubview(permNoteLabel)

        let relaunchBtn = NSButton(title: "Relaunch EasyBot", target: self, action: #selector(relaunchFromSettings))
        relaunchBtn.bezelStyle = .rounded
        relaunchBtn.frame = NSRect(x: 18, y: 84, width: 150, height: 30)
        v.addSubview(relaunchBtn)

        let showSetupBtn = NSButton(title: "Show Setup Again", target: self, action: #selector(showSetupAgainClicked))
        showSetupBtn.bezelStyle = .rounded
        showSetupBtn.frame = NSRect(x: 180, y: 84, width: 150, height: 30)
        v.addSubview(showSetupBtn)

        refreshPermissionsTab()
        return v
    }

    private func makeSettingsPermRow(frame: NSRect, title: String, description: String, openAction: Selector, disableAction: Selector) -> (PermissionRowView, NSTextField, NSButton, NSButton) {
        let row = PermissionRowView(frame: frame)
        row.wantsLayer = true
        row.layer?.cornerRadius = 10
        row.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        row.layer?.borderWidth = 1
        row.layer?.borderColor = NSColor.separatorColor.cgColor
        row.onRowClick = { [weak self] in
            self?.perform(openAction)
        }

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLbl.frame = NSRect(x: 14, y: frame.height - 28, width: 160, height: 18)
        row.addSubview(titleLbl)

        let badge = NSTextField(labelWithString: "Off")
        badge.font = .systemFont(ofSize: 11, weight: .bold)
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 8
        badge.frame = NSRect(x: 176, y: frame.height - 27, width: 52, height: 17)
        row.addSubview(badge)

        let descLbl = NSTextField(wrappingLabelWithString: description)
        descLbl.font = .systemFont(ofSize: 11.5)
        descLbl.textColor = .secondaryLabelColor
        descLbl.frame = NSRect(x: 14, y: 12, width: frame.width - 210, height: 48)
        row.addSubview(descLbl)

        let openBtn = NSButton(title: "Enable", target: self, action: openAction)
        openBtn.bezelStyle = .rounded
        openBtn.frame = NSRect(x: frame.width - 186, y: frame.height - 44, width: 172, height: 26)
        row.addSubview(openBtn)

        let disBtn = NSButton(title: "Disable (Reset)", target: self, action: disableAction)
        disBtn.bezelStyle = .rounded
        disBtn.controlSize = .small
        disBtn.frame = NSRect(x: frame.width - 186, y: 14, width: 172, height: 24)
        row.addSubview(disBtn)

        return (row, badge, openBtn, disBtn)
    }

    func refreshPermissionsTab() {
        guard permAXBadge != nil, permSRBadge != nil else { return }
        let ax = VaultManager.shared.hasAccessibility()
        let sr = CGPreflightScreenCaptureAccess()
        permAXBadge.stringValue = ax ? "On" : "Off"
        permAXBadge.textColor = .white
        permAXBadge.layer?.backgroundColor = (ax ? NSColor.systemGreen : NSColor.systemOrange).cgColor
        permAXBtn.title = ax ? "Open Settings" : "Enable"
        permAXDisableBtn.isEnabled = ax

        permSRBadge.stringValue = sr ? "On" : "Off"
        permSRBadge.textColor = .white
        permSRBadge.layer?.backgroundColor = (sr ? NSColor.systemGreen : NSColor.systemOrange).cgColor
        permSRBtn.title = sr ? "Open Settings" : "Enable"
        permSRDisableBtn.isEnabled = sr
    }

    @objc private func disableAXClicked() {
        VaultManager.shared.resetPermission("Accessibility") { [weak self] _ in
            self?.permNoteLabel?.stringValue = "Accessibility was reset. Relaunch EasyBot for the change to take full effect."
            self?.refreshPermissionsTab()
        }
    }

    @objc private func disableSRClicked() {
        VaultManager.shared.resetPermission("ScreenCapture") { [weak self] _ in
            self?.permNoteLabel?.stringValue = "Screen Recording was reset. Relaunch EasyBot for the change to take full effect."
            self?.refreshPermissionsTab()
        }
    }

    @objc private func relaunchFromSettings() {
        VaultManager.shared.relaunchApp()
    }

    @objc private func showSetupAgainClicked() {
        SettingsStore.shared.update { $0.permissionsOnboardingDismissed = false }
        onShowPermissionsSetup?()
    }

    @objc private func vaultAuthChanged() {
        let req = (vaultAuthCheck.state == .on)
        SettingsStore.shared.update { $0.vaultRequireAuth = req }
    }

    @objc func refreshVaultClicked() {
        refreshPermissionsTab()
        reloadVaultList()
    }

    @objc private func hideVaultNowClicked() { VaultManager.shared.hideVaultItems() }
    @objc private func unlockVaultClicked() { VaultManager.shared.restoreAllVaultItems() }

    @objc private func importSVGClicked() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.svg]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent("EasyBot/Characters", isDirectory: true)
            try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
            let dest = supportDir.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: dest)
            if (try? FileManager.default.copyItem(at: url, to: dest)) != nil {
                let name = url.deletingPathExtension().lastPathComponent
                SettingsStore.shared.update({ s in
                    s.customCharacters.removeAll { $0.path == dest.path }
                    s.customCharacters.append(CharacterEntry(name: name, path: dest.path, isBundled: false))
                    s.activeCharacterPath = dest.path
                }, characterChanged: true)
                _ = previewRig.loadSVG(path: dest.path)
                reloadCharactersList()
            }
        }
    }

    @objc private func selectCharClicked(_ sender: NSButton) {
        let chars = SettingsStore.shared.allCharacters()
        guard sender.tag >= 0 && sender.tag < chars.count else { return }
        let chosen = chars[sender.tag]
        SettingsStore.shared.update({ s in
            s.activeCharacterPath = chosen.isBundled ? "" : chosen.path
        }, characterChanged: true)
        _ = previewRig.loadSVG(path: chosen.path)
        reloadCharactersList()
    }
}
