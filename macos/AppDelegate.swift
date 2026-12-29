import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var botController: BotPanelController?
    private var settingsController: SettingsWindowController?
    private var permissionsController: PermissionsWindowController?
    private var vaultOverlay: VaultOverlayController?
    private var stealthMenuItem: NSMenuItem?
    private var patrolMenuItem: NSMenuItem?
    private var mode1Item: NSMenuItem?
    private var mode2Item: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let bot = BotPanelController()
        bot.onOpenSettings = { [weak self] in self?.openSettings() }
        bot.onOpenVault = { [weak self] in self?.openVaultWithAuth() }
        bot.onQuit = { NSApp.terminate(nil) }
        bot.onStealthChanged = { [weak self] in self?.refreshMenuState() }
        botController = bot

        setupStatusBar()
        refreshMenuState()

        let args = ProcessInfo.processInfo.arguments
        if args.contains("--open-drawer") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.botController?.openQuickPanel(mode: .appDrawer)
            }
        } else if args.contains("--open-windows") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.botController?.openQuickPanel(mode: .openWindows)
            }
        } else if args.contains("--open-settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.openSettings()
            }
        } else if args.contains("--open-permissions") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.openPermissionsSetup()
            }
        } else if args.contains("--open-vault") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.openVaultWithAuth()
            }
        } else if !SettingsStore.shared.settings.permissionsOnboardingDismissed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.openPermissionsSetup()
            }
        }
    }

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = item.button {
            btn.image = NSImage(systemSymbolName: "figure.walk.circle.fill", accessibilityDescription: "EasyBot")
            if btn.image == nil {
                btn.title = "EB"
            }
        }

        let menu = NSMenu()
        menu.addItem(withTitle: "Open App Drawer", action: #selector(openDrawer), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Windows Panel", action: #selector(openWindowsPanel), keyEquivalent: "").target = self
        menu.addItem(.separator())

        let m1 = NSMenuItem(title: "Mode 1: App Drawer", action: #selector(selectMode1), keyEquivalent: "")
        m1.target = self
        menu.addItem(m1)
        mode1Item = m1

        let m2 = NSMenuItem(title: "Mode 2: Open Windows", action: #selector(selectMode2), keyEquivalent: "")
        m2.target = self
        menu.addItem(m2)
        mode2Item = m2

        menu.addItem(.separator())

        let patrol = NSMenuItem(title: "Pause Patrol", action: #selector(togglePatrol), keyEquivalent: "")
        patrol.target = self
        menu.addItem(patrol)
        patrolMenuItem = patrol

        let stealth = NSMenuItem(title: "Hide EasyBot (Stealth)", action: #selector(toggleStealth), keyEquivalent: "")
        stealth.target = self
        menu.addItem(stealth)
        stealthMenuItem = stealth

        menu.addItem(.separator())
        menu.addItem(withTitle: "Open Hidden Vault…", action: #selector(openVaultMenu), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Hide Vault Now (Apps & Windows)", action: #selector(hideVault), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Permissions Setup…", action: #selector(openPermissionsSetup), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit EasyBot", action: #selector(quitApp), keyEquivalent: "q").target = self

        item.menu = menu
        statusItem = item
    }

    private func refreshMenuState() {
        let hidden = botController?.isStealthHidden ?? false
        stealthMenuItem?.title = hidden ? "Show EasyBot" : "Hide EasyBot (Stealth)"
        let s = SettingsStore.shared.settings
        patrolMenuItem?.title = s.patrolEnabled ? "Pause Patrol" : "Start Patrol"
        mode1Item?.state = s.clickMode == .appDrawer ? .on : .off
        mode2Item?.state = s.clickMode == .openWindows ? .on : .off
    }

    @objc private func openDrawer() { botController?.openQuickPanel(mode: .appDrawer) }
    @objc private func openWindowsPanel() { botController?.openQuickPanel(mode: .openWindows) }
    @objc private func selectMode1() {
        SettingsStore.shared.update { $0.clickMode = .appDrawer }
        refreshMenuState()
    }
    @objc private func selectMode2() {
        SettingsStore.shared.update { $0.clickMode = .openWindows }
        refreshMenuState()
    }
    @objc private func togglePatrol() {
        SettingsStore.shared.update { $0.patrolEnabled.toggle() }
        refreshMenuState()
    }
    @objc private func toggleStealth() {
        let hidden = botController?.isStealthHidden ?? false
        botController?.setStealthHidden(!hidden)
    }
    @objc private func hideVault() { VaultManager.shared.hideVaultItems() }
    @objc private func openVaultMenu() { openVaultWithAuth() }

    func openVaultWithAuth() {
        botController?.quickPanel.close()
        VaultManager.shared.authenticateVault { [weak self] success in
            guard let self, success else { return }
            self.showVaultOverlay()
        }
    }

    private func showVaultOverlay() {
        if let vc = vaultOverlay {
            vc.reload()
            NSApp.activate(ignoringOtherApps: true)
            vc.showWindow(nil)
            vc.window?.makeKeyAndOrderFront(nil)
            return
        }
        let vc = VaultOverlayController()
        vc.onClose = { [weak self] in self?.vaultOverlay = nil }
        vc.onOpenSettings = { [weak self] in self?.openSettings() }
        vaultOverlay = vc
        NSApp.activate(ignoringOtherApps: true)
        vc.showWindow(nil)
        vc.window?.makeKeyAndOrderFront(nil)
    }

    @objc func openPermissionsSetup() {
        botController?.quickPanel.close()
        if let pc = permissionsController {
            pc.refreshStatus()
            NSApp.activate(ignoringOtherApps: true)
            pc.showWindow(nil)
            pc.window?.makeKeyAndOrderFront(nil)
            return
        }
        let pc = PermissionsWindowController()
        pc.onClose = { [weak self] in self?.permissionsController = nil }
        permissionsController = pc
        NSApp.activate(ignoringOtherApps: true)
        pc.showWindow(nil)
        pc.window?.makeKeyAndOrderFront(nil)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        settingsController?.refreshVaultClicked()
        permissionsController?.refreshStatus()
    }

    @objc func openSettings() {
        botController?.refreshAccess()
        botController?.quickPanel.close()
        if let sc = settingsController {
            sc.refreshVaultClicked()
            NSApp.activate(ignoringOtherApps: true)
            sc.showWindow(nil)
            sc.window?.makeKeyAndOrderFront(nil)
            return
        }
        let sc = SettingsWindowController()
        sc.onClose = { [weak self] in
            self?.settingsController = nil
        }
        sc.onTestShoot = { [weak self] in self?.botController?.triggerTestShot() }
        sc.onToggleStealth = { [weak self] in self?.toggleStealth() }
        sc.onShowPermissionsSetup = { [weak self] in self?.openPermissionsSetup() }
        settingsController = sc
        NSApp.activate(ignoringOtherApps: true)
        sc.showWindow(nil)
        sc.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
