import AppKit
import ApplicationServices

final class BotPanelController {
    let panel: NSPanel
    let rigView: RigView
    let quickPanel = QuickPanelController()
    private var engine: OpaquePointer?
    private var wakeTimer: DispatchSourceTimer?

    private var isDragging = false
    private var dragOffset = NSPoint.zero
    private var dragStartScreen = NSPoint.zero
    private var didMoveDuringDrag = false
    private var monitors: [Any] = []
    private var trackingPointer = false
    private var lastPointer: NSPoint?
    private var graceUntil: UInt64 = 0
    private var observer: AXObserver?
    private var observedPID: pid_t?
    private var readingFocus = false
    private var focusRequest = 0
    private var protectedArea: NSRect?
    private var lastClick: (TimeInterval, NSPoint)?
    private let focusQueue = DispatchQueue(label: "EasyBot.focus", qos: .utility)
    private(set) var isStealthHidden = false

    var onOpenSettings: (() -> Void)? {
        didSet { quickPanel.onOpenSettings = onOpenSettings }
    }
    var onOpenVault: (() -> Void)? {
        didSet { quickPanel.onOpenVault = onOpenVault }
    }
    private var lastPointerMs: UInt64 = 0
    var onQuit: (() -> Void)?
    var onStealthChanged: (() -> Void)?

    private let startTime = DispatchTime.now().uptimeNanoseconds

    init() {
        let s = SettingsStore.shared.settings
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = Self.windowSize(scale: s.scale)
        let startX = screen.maxX - size.width - 42
        let startY = screen.minY + 10

        panel = NSPanel(
            contentRect: NSRect(x: startX, y: startY, width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        rigView = RigView(frame: NSRect(origin: .zero, size: size))
        panel.contentView = rigView

        engine = eb_engine_new(Float(screen.width), Float(screen.height), Float(startX), Float(startY))
        var cfg = s.toCoreConfig()
        eb_engine_set_config(engine, &cfg)
        eb_engine_set_screen(engine, Float(screen.minX), Float(screen.minY), Float(screen.width), Float(screen.height), Float(startY))

        _ = rigView.loadSVG(path: SettingsStore.shared.resolvedCharacterPath())
        wireEvents()

        quickPanel.botPanel = panel
        quickPanel.onBotClick = { [weak self] event in
            if self?.isSecondClick(event) == true { self?.hideOnDoubleClick() }
        }
        quickPanel.onVisibility = { [weak self] open in
            guard let self else { return }
            self.graceUntil = self.nowMs()+1500
            self.pointerMoved(force: true)
            if open && self.observedPID == nil {
                DispatchQueue.main.async { [weak self] in self?.observeFocus() }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(observeFocus),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshAccess),
            name: NSApplication.didBecomeActiveNotification, object: nil)
        observeFocus()
        SettingsStore.shared.onChange = { [weak self] in self?.applySettings() }
        SettingsStore.shared.onCharacterChange = { [weak self] in self?.reloadCharacter() }

        panel.orderFrontRegardless()
        pointerMoved(force: true)
    }

    deinit {
        monitors.forEach { NSEvent.removeMonitor($0) }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        stopObserving()
        quickPanel.close()
        wakeTimer?.cancel()
        if let e = engine { eb_engine_free(e) }
    }

    static func windowSize(scale: Double) -> NSSize {
        let sc = CGFloat(max(0.4, min(2.0, scale)))
        return NSSize(width: (160 * sc).rounded(), height: (192 * sc).rounded())
    }

    private func nowMs() -> UInt64 {
        (DispatchTime.now().uptimeNanoseconds - startTime) / 1_000_000
    }

    private func wireEvents() {
        rigView.onMouseDownEvent = { [weak self] _ in
            guard let self = self else { return }
            let screenPt = NSEvent.mouseLocation
            self.graceUntil = self.nowMs()+1500
            self.pointerMoved(force: true, interacting: true)
            self.isDragging = true
            self.didMoveDuringDrag = false
            self.dragStartScreen = screenPt
            self.dragOffset = NSPoint(x: screenPt.x - self.panel.frame.origin.x,
                                      y: screenPt.y - self.panel.frame.origin.y)
        }

        rigView.onMouseDraggedEvent = { [weak self] _ in
            guard let self = self, self.isDragging else { return }
            let pt = NSEvent.mouseLocation
            if !self.didMoveDuringDrag {
                let dx = pt.x - self.dragStartScreen.x
                let dy = pt.y - self.dragStartScreen.y
                if hypot(dx, dy) > 4 {
                    self.didMoveDuringDrag = true
                    self.lastClick = nil
                    self.quickPanel.close()
                    eb_engine_drag_start(self.engine, Float(self.dragStartScreen.x-self.dragOffset.x), Float(self.dragStartScreen.y-self.dragOffset.y), self.nowMs())
                }
            }
            if self.didMoveDuringDrag {
                let nx = pt.x - self.dragOffset.x
                let ny = pt.y - self.dragOffset.y
                eb_engine_drag_move(self.engine, Float(nx), Float(ny), self.nowMs())
                self.tickNow()
            }
        }

        rigView.onMouseUpEvent = { [weak self] ev in
            guard let self, self.isDragging else { return }
            let wasDrag = self.didMoveDuringDrag
            self.isDragging = false
            self.didMoveDuringDrag = false

            self.graceUntil = self.nowMs()+1500
            if wasDrag {
                // Ground and patrol bounds belong to the display where the drop ends.
                if let screen = self.panel.screen?.visibleFrame {
                    eb_engine_set_screen(self.engine, Float(screen.minX), Float(screen.minY),
                                         Float(screen.width), Float(screen.height), Float(screen.minY+10))
                }
                eb_engine_drag_end(self.engine, self.nowMs())
                self.pointerMoved(force: true)
                return
            }

            let pt = NSEvent.mouseLocation
            if self.isSecondClick(ev) {
                self.hideOnDoubleClick()
            } else {
                self.lastClick = (ev.timestamp, pt)
                self.quickPanel.toggle(anchoredTo: self.panel.frame)
            }
        }

        rigView.onRightMouseDownEvent = { [weak self] ev in
            self?.quickPanel.close()
            self?.showContextMenu(event: ev)
            if let self { self.graceUntil = self.nowMs()+1500 }
        }

        rigView.onMouseMovedEvent = { [weak self] _, _ in self?.pointerMoved() }
        if let token = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] _ in
            self?.pointerMoved()
        }) { monitors.append(token) }
        if let token = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] event in
            self?.pointerMoved()
            return event
        }) { monitors.append(token) }
    }

    private func isSecondClick(_ event: NSEvent) -> Bool {
        guard let (time, first) = lastClick else { return false }
        let p = NSEvent.mouseLocation
        return event.clickCount == 2 || (event.timestamp-time <= NSEvent.doubleClickInterval &&
            hypot(first.x-p.x, first.y-p.y) < 8)
    }

    private func hideOnDoubleClick() {
        lastClick = nil
        quickPanel.close()
        VaultManager.shared.hideVaultItems()
    }

    private func pointerMoved(force: Bool = false, interacting: Bool = false) {
        guard !isDragging, !isStealthHidden else { return }
        let now = nowMs()
        if !force && now &- lastPointerMs < 14 { return }
        let p = NSEvent.mouseLocation
        let f = panel.frame
        let old = lastPointer
        if !force, let old, hypot(old.x - p.x, old.y - p.y) < 1.5 { return }
        lastPointer = p
        lastPointerMs = now
        let distance = hypot(f.midX - p.x, f.midY - p.y)
        let hold = quickPanel.isOpen || interacting
        if !force, !hold, distance > 420, !trackingPointer { return }
        trackingPointer = hold || distance <= 420
        eb_engine_notify_mouse(engine, Float(p.x), Float(p.y), hold, now)
        tickNow()
    }

    private func dodge(_ area: NSRect) {
        guard !isDragging, !quickPanel.isOpen, !isStealthHidden, nowMs() >= graceUntil,
              let screen = panel.screen?.visibleFrame else { return }
        let f = panel.frame
        var obstacles = [area]
        if let protectedArea { obstacles.append(protectedArea) }
        if let p = lastPointer {
            obstacles.append(NSRect(x: p.x-70, y: p.y-70, width: 140, height: 140))
        }
        let choices = obstacles.flatMap { [$0.minX-f.width-12, $0.maxX+12] }.filter { x in
            let destination = NSRect(x: x, y: screen.minY+10, width: f.width, height: f.height)
            return screen.contains(destination) && !obstacles.contains(where: { $0.intersects(destination) })
        }
        if let x = choices.min(by: { abs($0-f.minX) < abs($1-f.minX) }) {
            eb_engine_dodge(engine, Float(x), nowMs())
        }
    }

    @objc func refreshAccess() {
        quickPanel.refreshAccess()
        observeFocus()
    }

    private func stopObserving() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        observedPID = nil
    }

    @objc private func observeFocus() {
        focusRequest += 1
        protectedArea = nil
        guard AXIsProcessTrusted(), let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { stopObserving(); return }
        if pid != observedPID {
            stopObserving()
            var source: AXObserver?
            let callback: AXObserverCallback = { _, _, _, context in
                guard let context else { return }
                Unmanaged<BotPanelController>.fromOpaque(context).takeUnretainedValue().readFocus()
            }
            if AXObserverCreate(pid, callback, &source) == .success, let source {
                observer = source
                observedPID = pid
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.2)
                let context = Unmanaged.passUnretained(self).toOpaque()
                for name in [kAXFocusedUIElementChangedNotification, kAXSelectedTextChangedNotification] {
                    AXObserverAddNotification(source, app, name as CFString, context)
                }
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(source), .commonModes)
            }
        }
        readFocus()
    }

    private func readFocus() {
        guard let pid = observedPID,
              let top = NSScreen.screens.first?.frame.maxY else { return }
        focusRequest += 1
        guard !readingFocus else { return }
        readingFocus = true
        let request = focusRequest
        focusQueue.async { [weak self] in
            let rect = Self.textBounds(pid).map {
                NSRect(x: $0.minX, y: top-$0.maxY, width: max(2, $0.width), height: max(2, $0.height))
                    .insetBy(dx: -14, dy: -10)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.readingFocus = false
                guard self.focusRequest == request else { self.readFocus(); return }
                self.protectedArea = rect
                if let rect, rect.intersects(self.panel.frame) {
                    self.dodge(rect)
                    self.tickNow()
                }
            }
        }
    }

    private static func textBounds(_ pid: pid_t) -> CGRect? {
        func attribute(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(e, key as CFString, &value)
            return value
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let raw = attribute(app, kAXFocusedUIElementAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let field = raw as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.25)
        let range = attribute(field, kAXSelectedTextRangeAttribute)
        var bounds: CFTypeRef?
        var rect = CGRect.zero
        if let range, AXUIElementCopyParameterizedAttributeValue(field,
            kAXBoundsForRangeParameterizedAttribute as CFString, range, &bounds) == .success,
           let bounds, CFGetTypeID(bounds) == AXValueGetTypeID(),
           AXValueGetValue(bounds as! AXValue, .cgRect, &rect), rect.height > 0 { return rect }
        guard let role = attribute(field, kAXRoleAttribute) as? String,
              [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
              let pos = attribute(field, kAXPositionAttribute), let size = attribute(field, kAXSizeAttribute),
              CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(pos as! AXValue, .cgPoint, &rect.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &rect.size) else { return nil }
        return rect
    }

    func openQuickPanel(mode: ClickActionMode? = nil) {
        if let m = mode {
            quickPanel.open(mode: m, anchoredTo: panel.frame)
        } else {
            quickPanel.toggle(anchoredTo: panel.frame)
        }
    }

    func applySettings() {
        let s = SettingsStore.shared.settings
        var cfg = s.toCoreConfig()
        eb_engine_set_config(engine, &cfg)

        quickPanel.cacheIcons()
        let newSize = Self.windowSize(scale: s.scale)
        if panel.frame.size != newSize {
            var f = panel.frame
            f.size = newSize
            panel.setFrame(f, display: false)
            rigView.frame = NSRect(origin: .zero, size: newSize)
            if quickPanel.isOpen { quickPanel.layout(around: f) }
        }
        tickNow()
    }

    func reloadCharacter() {
        _ = rigView.loadSVG(path: SettingsStore.shared.resolvedCharacterPath())
        tickNow()
    }

    func triggerTestShot() {
        let f = panel.frame
        let targetX = Float(f.midX + 180)
        let targetY = Float(f.midY + 25)
        guard !quickPanel.isOpen else { return }
        eb_engine_trigger_shoot(engine, targetX, targetY, nowMs())
        tickNow()
    }

    func setStealthHidden(_ hidden: Bool) {
        isStealthHidden = hidden
        if hidden {
            quickPanel.close()
            wakeTimer?.cancel()
            wakeTimer = nil
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
            pointerMoved(force: true)
        }
        onStealthChanged?()
    }

    private func showContextMenu(event: NSEvent) {
        let s = SettingsStore.shared.settings
        let menu = NSMenu()
        menu.addItem(withTitle: "Open App Drawer", action: #selector(menuOpenDrawer), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Windows & Window Hiding", action: #selector(menuOpenWindows), keyEquivalent: "").target = self
        menu.addItem(.separator())

        let m1 = NSMenuItem(title: "Default Click: Mode 1 (App Drawer)", action: #selector(menuSetMode1), keyEquivalent: "")
        m1.state = s.clickMode == .appDrawer ? .on : .off
        m1.target = self
        menu.addItem(m1)

        let m2 = NSMenuItem(title: "Default Click: Mode 2 (Open Windows)", action: #selector(menuSetMode2), keyEquivalent: "")
        m2.state = s.clickMode == .openWindows ? .on : .off
        m2.target = self
        menu.addItem(m2)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Fire Tactical Shot", action: #selector(menuFireShot), keyEquivalent: "").target = self
        let patrolTitle = s.patrolEnabled ? "Pause Patrol" : "Start Patrol"
        menu.addItem(withTitle: patrolTitle, action: #selector(menuTogglePatrol), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Hide Vault Now (Apps & Windows)", action: #selector(menuHideVault), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Hide EasyBot (Stealth)", action: #selector(menuStealth), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Quit EasyBot", action: #selector(menuQuit), keyEquivalent: "q").target = self
        NSMenu.popUpContextMenu(menu, with: event, for: rigView)
    }

    @objc private func menuOpenDrawer() { openQuickPanel(mode: .appDrawer) }
    @objc private func menuOpenWindows() { openQuickPanel(mode: .openWindows) }
    @objc private func menuSetMode1() { SettingsStore.shared.update { $0.clickMode = .appDrawer } }
    @objc private func menuSetMode2() { SettingsStore.shared.update { $0.clickMode = .openWindows } }
    @objc private func menuFireShot() { triggerTestShot() }
    @objc private func menuTogglePatrol() {
        SettingsStore.shared.update { $0.patrolEnabled.toggle() }
    }
    @objc private func menuHideVault() { VaultManager.shared.hideVaultItems() }
    @objc private func menuStealth() { setStealthHidden(true) }
    @objc private func menuSettings() { onOpenSettings?() }
    @objc private func menuQuit() { onQuit?() }

    private func tickNow() {
        guard !isStealthHidden, let eng = engine else { return }
        var frame = EbFrameOut()
        eb_engine_tick(eng, nowMs(), &frame)

        if frame.pos_changed {
            panel.setFrameOrigin(NSPoint(x: CGFloat(frame.x), y: CGFloat(frame.y)))
            if quickPanel.isOpen { quickPanel.layout(around: panel.frame) }
            if !isDragging, !quickPanel.isOpen, let p = lastPointer {
                trackingPointer = hypot(panel.frame.midX-p.x, panel.frame.midY-p.y) <= 420
                eb_engine_notify_mouse(engine, Float(p.x), Float(p.y), false, nowMs())
                if frame.state == EB_STATE_WALK, let area = protectedArea, area.intersects(panel.frame) { dodge(area) }
            }
        }
        if frame.needs_redraw {
            rigView.applyFrame(frame)
        }
        if frame.shot_fired {
            let facing: CGFloat = frame.yaw >= 0 ? 1 : -1
            ShotFXWindow.fire(
                muzzle: NSPoint(x: CGFloat(frame.muzzle_x), y: CGFloat(frame.muzzle_y)),
                angleRad: CGFloat(frame.aim_angle),
                facing: facing
            )
        }

        scheduleNextWake(ms: Int(frame.next_wake_ms))
    }

    private func scheduleNextWake(ms: Int) {
        wakeTimer?.cancel()
        wakeTimer = nil
        guard ms > 0 else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        let clamped = max(16, ms)
        // Generous leeway during idle sleep allows macOS CPU timer coalescing (0.0% idle CPU)
        let leewayMs = clamped >= 1000 ? 100 : 4
        timer.schedule(deadline: .now() + .milliseconds(clamped), leeway: .milliseconds(leewayMs))
        timer.setEventHandler { [weak self] in
            self?.tickNow()
        }
        wakeTimer = timer
        timer.resume()
    }
}
