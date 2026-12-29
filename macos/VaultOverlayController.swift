import AppKit

final class VaultOverlayController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    private var stack: NSStackView!
    private var countLabel: NSTextField!
    private var items: [VaultItem] = []

    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 340),
            styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Hidden Vault"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.center()
        super.init(window: panel)
        panel.delegate = self
        buildUI()
        reload()
    }

    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let header = NSTextField(labelWithString: "Hidden Vault")
        header.font = .systemFont(ofSize: 16, weight: .bold)
        header.frame = NSRect(x: 18, y: 302, width: 200, height: 22)
        content.addSubview(header)

        countLabel = NSTextField(labelWithString: "")
        countLabel.font = .systemFont(ofSize: 11.5)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        countLabel.frame = NSRect(x: 220, y: 304, width: 182, height: 18)
        content.addSubview(countLabel)

        let scroll = NSScrollView(frame: NSRect(x: 16, y: 58, width: 388, height: 234))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = stack
        content.addSubview(scroll)

        let unhideAllBtn = NSButton(title: "Unhide All", target: self, action: #selector(unhideAllClicked))
        unhideAllBtn.bezelStyle = .rounded
        unhideAllBtn.frame = NSRect(x: 16, y: 16, width: 108, height: 28)
        content.addSubview(unhideAllBtn)

        let hideAllBtn = NSButton(title: "Hide All", target: self, action: #selector(hideAllClicked))
        hideAllBtn.bezelStyle = .rounded
        hideAllBtn.frame = NSRect(x: 132, y: 16, width: 96, height: 28)
        content.addSubview(hideAllBtn)

        let manageBtn = NSButton(title: "Manage in Settings…", target: self, action: #selector(manageClicked))
        manageBtn.bezelStyle = .rounded
        manageBtn.frame = NSRect(x: 256, y: 16, width: 148, height: 28)
        content.addSubview(manageBtn)
    }

    func reload() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        items = SettingsStore.shared.settings.vaultItems
        let hiddenCount = items.filter { VaultManager.shared.isItemCurrentlyHidden($0) }.count
        countLabel.stringValue = items.isEmpty ? "Empty" : "\(hiddenCount) of \(items.count) hidden"

        if items.isEmpty {
            let empty = NSTextField(wrappingLabelWithString: "No apps or windows in your Hidden Vault yet.\n\nRight-click any app or window card on the ring to add it, or configure items in Settings → Unified Vault.")
            empty.font = .systemFont(ofSize: 12)
            empty.textColor = .secondaryLabelColor
            empty.translatesAutoresizingMaskIntoConstraints = false
            empty.widthAnchor.constraint(equalToConstant: 350).isActive = true
            stack.addArrangedSubview(empty)
            return
        }

        for (idx, item) in items.enumerated() {
            let isHidden = VaultManager.shared.isItemCurrentlyHidden(item)
            let row = NSView(frame: NSRect(x: 0, y: 0, width: 356, height: 42))
            row.translatesAutoresizingMaskIntoConstraints = false
            row.widthAnchor.constraint(equalToConstant: 356).isActive = true
            row.heightAnchor.constraint(equalToConstant: 42).isActive = true
            row.wantsLayer = true
            row.layer?.cornerRadius = 8
            row.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 1).cgColor

            let iv = NSImageView(frame: NSRect(x: 8, y: 8, width: 26, height: 26))
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleId) {
                iv.image = NSWorkspace.shared.icon(forFile: appURL.path)
            } else {
                iv.image = NSImage(systemSymbolName: "app.fill", accessibilityDescription: nil)
            }
            row.addSubview(iv)

            let primary = item.kind == .app ? item.appName : (item.windowTitle ?? item.appName)
            let titleLbl = NSTextField(labelWithString: primary)
            titleLbl.font = .systemFont(ofSize: 12, weight: .semibold)
            titleLbl.lineBreakMode = .byTruncatingTail
            titleLbl.frame = NSRect(x: 42, y: 20, width: 218, height: 16)
            row.addSubview(titleLbl)

            let sub = (item.kind == .app ? "Whole App" : "\(item.appName) Window") + (isHidden ? " · Hidden" : " · Visible")
            let subLbl = NSTextField(labelWithString: sub)
            subLbl.font = .systemFont(ofSize: 10.5)
            subLbl.textColor = isHidden ? .systemOrange : .systemGreen
            subLbl.frame = NSRect(x: 42, y: 5, width: 218, height: 14)
            row.addSubview(subLbl)

            let btn = NSButton(title: isHidden ? "Unhide" : "Hide", target: self, action: #selector(toggleSingleItem(_:)))
            btn.tag = idx
            btn.bezelStyle = .rounded
            btn.controlSize = .small
            btn.frame = NSRect(x: 270, y: 9, width: 78, height: 24)
            row.addSubview(btn)

            stack.addArrangedSubview(row)
        }
    }

    @objc private func toggleSingleItem(_ sender: NSButton) {
        guard sender.tag >= 0 && sender.tag < items.count else { return }
        let item = items[sender.tag]
        if VaultManager.shared.isItemCurrentlyHidden(item) {
            VaultManager.shared.restoreVaultItem(item)
        } else {
            VaultManager.shared.hideVaultItem(item)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.reload()
        }
    }

    @objc private func unhideAllClicked() {
        VaultManager.shared.restoreAllVaultItems()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.reload()
        }
    }

    @objc private func hideAllClicked() {
        VaultManager.shared.hideVaultItems()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.reload()
        }
    }

    @objc private func manageClicked() {
        close()
        onOpenSettings?()
    }
}
