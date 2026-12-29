import AppKit

final class PermissionRowView: NSView {
    var onRowClick: (() -> Void)?

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onRowClick?()
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

final class PermissionsWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?

    private var pollTimer: Timer?
    private var axStatusBadge: NSTextField!
    private var axEnableBtn: NSButton!
    private var srStatusBadge: NSTextField!
    private var srEnableBtn: NSButton!
    private var dontShowCheck: NSButton!

    init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 390),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "Welcome to EasyBot — Permissions Setup"
        win.isReleasedWhenClosed = false
        win.center()
        super.init(window: win)
        win.delegate = self
        buildUI()
        refreshStatus()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        dontShowCheck.state = SettingsStore.shared.settings.permissionsOnboardingDismissed ? .on : .off
        refreshStatus()
        startPolling()
    }

    func windowWillClose(_ notification: Notification) {
        stopPolling()
        onClose?()
    }

    private func startPolling() {
        stopPolling()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshStatus()
        }
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let title = NSTextField(labelWithString: "Set Up EasyBot Permissions")
        title.font = .systemFont(ofSize: 18, weight: .bold)
        title.frame = NSRect(x: 24, y: 342, width: 492, height: 26)
        content.addSubview(title)

        let subtitle = NSTextField(wrappingLabelWithString: "Enable these permissions for live window previews, card close buttons, single-window Vault hiding, and typing avoidance. Click any row to open System Settings.")
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        subtitle.frame = NSRect(x: 24, y: 290, width: 492, height: 46)
        content.addSubview(subtitle)

        let (axRow, axBadge, axBtn) = makePermissionRow(
            frame: NSRect(x: 24, y: 196, width: 492, height: 84),
            title: "Accessibility",
            description: "Lists individual windows, enables the card close (×) button, hides single windows in the Vault, and lets Ghost move out of the way when you type.",
            onOpen: { VaultManager.shared.openAccessibilitySettings() }
        )
        axStatusBadge = axBadge
        axEnableBtn = axBtn
        content.addSubview(axRow)

        let (srRow, srBadge, srBtn) = makePermissionRow(
            frame: NSRect(x: 24, y: 100, width: 492, height: 84),
            title: "Screen Recording",
            description: "Shows live window preview thumbnails and window titles on the ring cards. After enabling, relaunch EasyBot so previews appear.",
            onOpen: { VaultManager.shared.openRecordingSettings() }
        )
        srStatusBadge = srBadge
        srEnableBtn = srBtn
        content.addSubview(srRow)

        dontShowCheck = NSButton(checkboxWithTitle: "Don't show again at launch", target: self, action: #selector(dontShowChanged))
        dontShowCheck.state = SettingsStore.shared.settings.permissionsOnboardingDismissed ? .on : .off
        dontShowCheck.frame = NSRect(x: 24, y: 24, width: 220, height: 22)
        content.addSubview(dontShowCheck)

        let relaunchBtn = NSButton(title: "Relaunch EasyBot", target: self, action: #selector(relaunchClicked))
        relaunchBtn.bezelStyle = .rounded
        relaunchBtn.frame = NSRect(x: 280, y: 20, width: 142, height: 30)
        content.addSubview(relaunchBtn)

        let doneBtn = NSButton(title: "Done", target: self, action: #selector(doneClicked))
        doneBtn.bezelStyle = .rounded
        doneBtn.keyEquivalent = "\r"
        doneBtn.frame = NSRect(x: 430, y: 20, width: 86, height: 30)
        content.addSubview(doneBtn)
    }

    private func makePermissionRow(frame: NSRect, title: String, description: String, onOpen: @escaping () -> Void) -> (PermissionRowView, NSTextField, NSButton) {
        let row = PermissionRowView(frame: frame)
        row.wantsLayer = true
        row.layer?.cornerRadius = 10
        row.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        row.layer?.borderWidth = 1
        row.layer?.borderColor = NSColor.separatorColor.cgColor
        row.onRowClick = onOpen

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLbl.frame = NSRect(x: 14, y: frame.height - 28, width: 150, height: 18)
        row.addSubview(titleLbl)

        let badge = NSTextField(labelWithString: "Off")
        badge.font = .systemFont(ofSize: 11, weight: .bold)
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 8
        badge.frame = NSRect(x: 170, y: frame.height - 27, width: 52, height: 17)
        row.addSubview(badge)

        let descLbl = NSTextField(wrappingLabelWithString: description)
        descLbl.font = .systemFont(ofSize: 11.5)
        descLbl.textColor = .secondaryLabelColor
        descLbl.frame = NSRect(x: 14, y: 8, width: frame.width - 142, height: 44)
        row.addSubview(descLbl)

        let btn = NSButton(title: "Enable", target: self, action: title == "Accessibility" ? #selector(openAX) : #selector(openSR))
        btn.bezelStyle = .rounded
        btn.frame = NSRect(x: frame.width - 118, y: (frame.height - 28) / 2, width: 104, height: 28)
        row.addSubview(btn)

        return (row, badge, btn)
    }

    func refreshStatus() {
        let ax = VaultManager.shared.hasAccessibility()
        let sr = CGPreflightScreenCaptureAccess()
        updateBadge(axStatusBadge, button: axEnableBtn, on: ax)
        updateBadge(srStatusBadge, button: srEnableBtn, on: sr)
    }

    private func updateBadge(_ badge: NSTextField, button: NSButton, on: Bool) {
        badge.stringValue = on ? "On" : "Off"
        badge.textColor = .white
        badge.layer?.backgroundColor = (on ? NSColor.systemGreen : NSColor.systemOrange).cgColor
        button.title = on ? "Open Settings" : "Enable"
    }

    @objc private func openAX() { VaultManager.shared.openAccessibilitySettings() }
    @objc private func openSR() { VaultManager.shared.openRecordingSettings() }

    @objc private func dontShowChanged() {
        let dismissed = (dontShowCheck.state == .on)
        SettingsStore.shared.update { $0.permissionsOnboardingDismissed = dismissed }
    }

    @objc private func relaunchClicked() {
        VaultManager.shared.relaunchApp()
    }

    @objc private func doneClicked() {
        close()
    }
}
