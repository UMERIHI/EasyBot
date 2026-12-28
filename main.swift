import Cocoa
import ApplicationServices

// MARK: - Logging

enum Log {
    static let path = "/tmp/ghostbot.log"
    static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()
    static func write(_ msg: String) {
        let line = "[\(fmt.string(from: Date()))] \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile()
            h.write(data)
            try? h.close()
        } else {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}

// MARK: - Grok Bot integration

enum GrokBot {
    static let bundleID = "com.anysphere.sand"
    static let appPath = "/Applications/Grok Bot.app"

    static func running() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    static var isFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID
    }

    @discardableResult
    static func openApp() -> Bool {
        if let app = running() {
            let ok = app.activate(options: [.activateAllWindows])
            Log.write("activate running Grok Bot -> \(ok)")
            if ok { return true }
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: cfg, completionHandler: nil)
            Log.write("openApplication \(url.path)")
            return true
        }
        let url = URL(fileURLWithPath: appPath)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.openApplication(at: url, configuration: cfg, completionHandler: nil)
            Log.write("openApplication \(appPath)")
            return true
        }
        Log.write("Grok Bot not found")
        NSSound.beep()
        return false
    }

    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    /// Posts ⌥Space (key code 49) to open Grok Bot's Point & Chat overlay.
    static func postPointAndChat() {
        let src = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: 49, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: 49, keyDown: false) else {
            Log.write("failed to create CGEvent")
            return
        }
        down.flags = .maskAlternate
        up.flags = .maskAlternate
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        Log.write("posted ⌥Space")
    }

    static func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    static func openAccessibilitySettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        ]
        for s in urls {
            if let u = URL(string: s), NSWorkspace.shared.open(u) { return }
        }
    }
}

// MARK: - Pet view

enum PetState { case walking, idle, dragging, falling, crashed, recovering }

enum Sprite { case idle, walk1, walk2, crash }

final class PetView: NSView {
    var images: [Sprite: NSImage] = [:]
    var sprite: Sprite = .idle

    var facingLeft = true
    var bob: CGFloat = 0          // vertical offset in points
    var tilt: CGFloat = 0         // radians
    var squashX: CGFloat = 1
    var squashY: CGFloat = 1
    var shakeX: CGFloat = 0

    /// Extra height above the character square, reserved for hops.
    var headroom: CGFloat = 0

    var onSingleClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var menuProvider: (() -> NSMenu)?
    var onDragBegan: (() -> Void)?
    var onDragMoved: ((NSPoint) -> Void)?
    var onDragEnded: (() -> Void)?

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        // Always claim hits inside our bounds so transparent margins still grab Ghost.
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        guard let img = images[sprite] ?? images[.idle] else { return }
        let side = bounds.width
        let drawSide = side
        let x0: CGFloat = 0
        // sprite canvas has its feet at y = 310/320, i.e. 10/320 above the canvas bottom
        let baseY: CGFloat = 0

        ctx.saveGState()
        ctx.translateBy(x: bounds.midX + shakeX, y: baseY + bob)
        ctx.rotate(by: tilt)
        ctx.scaleBy(x: (facingLeft ? -1 : 1) * squashX, y: squashY)
        ctx.translateBy(x: -bounds.midX, y: 0)
        let rect = NSRect(x: x0, y: 0, width: drawSide, height: drawSide)
        img.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0,
                 respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        ctx.restoreGState()
    }

    // MARK: mouse

    private var downPoint: NSPoint = .zero
    private var downOrigin: NSPoint = .zero
    private var didDrag = false
    private var pendingClick: DispatchWorkItem?
    private var maxMove: CGFloat = 0

    override func mouseDown(with event: NSEvent) {
        downPoint = NSEvent.mouseLocation
        downOrigin = window?.frame.origin ?? .zero
        didDrag = false
        maxMove = 0
        Log.write("mouseDown clickCount=\(event.clickCount) at \(downPoint)")
        if event.clickCount == 2 {
            pendingClick?.cancel()
            pendingClick = nil
            onDoubleClick?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = NSEvent.mouseLocation
        let dx = p.x - downPoint.x, dy = p.y - downPoint.y
        maxMove = max(maxMove, hypot(dx, dy))
        if !didDrag && hypot(dx, dy) >= 6 {
            didDrag = true
            pendingClick?.cancel()
            pendingClick = nil
            Log.write("drag began")
            onDragBegan?()
        }
        if didDrag {
            onDragMoved?(NSPoint(x: downOrigin.x + dx, y: downOrigin.y + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = NSEvent.mouseLocation
        let moved = max(maxMove, hypot(p.x - downPoint.x, p.y - downPoint.y))
        Log.write("mouseUp clickCount=\(event.clickCount) moved=\(Int(moved)) didDrag=\(didDrag)")
        if didDrag {
            didDrag = false
            onDragEnded?()
            return
        }
        if event.clickCount >= 2 { return }
        if moved >= 6 { return }
        // wait briefly to see whether this becomes a double click
        let work = DispatchWorkItem { [weak self] in
            self?.pendingClick = nil
            Log.write("single click fired")
            self?.onSingleClick?()
        }
        pendingClick = work
        DispatchQueue.main.asyncAfter(deadline: .now() + min(NSEvent.doubleClickInterval, 0.28), execute: work)
    }

    override func rightMouseDown(with event: NSEvent) {
        Log.write("rightMouseDown")
        if let m = menuProvider?() {
            NSMenu.popUpContextMenu(m, with: event, for: self)
        }
    }
}

// MARK: - Controller

final class AppDelegate: NSObject, NSApplicationDelegate {
    var panel: NSPanel!
    var pet: PetView!
    var statusItem: NSStatusItem!
    var timer: Timer?
    var hintWindow: NSPanel?

    var size: CGFloat = 140
    var pos = NSPoint.zero            // window origin
    var state: PetState = .walking
    var paused = false

    var stateTime: CGFloat = 0
    var frameClock: CGFloat = 0
    var walkStep = 0
    var walkPhase: CGFloat = 0
    var breathPhase: CGFloat = 0
    var hopTime: CGFloat = -1
    var hopCount = 1
    var endPause = false

    // physics
    var vx: CGFloat = 0
    var vy: CGFloat = 0
    var dropStartY: CGFloat = 0
    var fallSpin: CGFloat = 0
    var crashTimer: CGFloat = 0
    var impactTime: CGFloat = -1
    var slideVX: CGFloat = 0
    var recoverTime: CGFloat = 0

    // drag tracking
    var lastDragPoint: NSPoint = .zero
    var lastDragTime: TimeInterval = 0
    var dragVX: CGFloat = 0
    var dragVY: CGFloat = 0
    var totalDragDist: CGFloat = 0
    var slipped = false
    var buttonHeld = false

    let tick: CGFloat = 1.0 / 60.0
    let walkSpeed: CGFloat = 68
    let stepInterval: CGFloat = 0.14
    let gravity: CGFloat = 2200

    var headroom: CGFloat { size * 0.30 }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("GhostBot v2 launched; accessibility=\(GrokBot.accessibilityGranted)")
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        pos = NSPoint(x: vf.maxX - size - 8, y: vf.minY)

        panel = NSPanel(contentRect: NSRect(origin: pos, size: NSSize(width: size, height: size + headroom)),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Above Grok Bot's overlay (window layer ~4). .statusBar is layer 25.
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.ignoresMouseEvents = false
        panel.acceptsMouseMovedEvents = true

        pet = PetView(frame: NSRect(x: 0, y: 0, width: size, height: size + headroom))
        pet.headroom = headroom
        pet.autoresizingMask = [.width, .height]
        for (key, name) in [(Sprite.idle, "ghost_idle"), (.walk1, "ghost_walk1"), (.walk2, "ghost_walk2"), (.crash, "ghost_crash")] {
            pet.images[key] = loadImage(name)
        }
        panel.contentView = pet

        pet.onSingleClick = { [weak self] in self?.handleSingleClick() }
        pet.onDoubleClick = { [weak self] in
            Log.write("double click -> open Grok Bot")
            self?.startHop(count: 2)
            GrokBot.openApp()
        }
        pet.menuProvider = { [weak self] in self?.buildMenu() ?? NSMenu() }
        pet.onDragBegan = { [weak self] in self?.beginDrag() }
        pet.onDragMoved = { [weak self] p in self?.moveDrag(to: p) }
        pet.onDragEnded = { [weak self] in self?.endDrag() }

        panel.orderFrontRegardless()
        setupStatusItem()
        pet.facingLeft = true
        enterWalking()

        let t = Timer(timeInterval: TimeInterval(tick), repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func loadImage(_ name: String) -> NSImage {
        if let url = Bundle.main.url(forResource: name, withExtension: "png"), let img = NSImage(contentsOf: url) {
            return img
        }
        Log.write("missing image \(name)")
        return NSImage(size: NSSize(width: 320, height: 320))
    }

    func screenFrame() -> NSRect {
        // Patrol the main screen, as requested; fall back to the panel's screen.
        if let m = NSScreen.main { return m.visibleFrame }
        return panel?.screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    // MARK: state transitions

    func enterWalking() {
        state = .walking
        stateTime = 0
        endPause = false
        frameClock = 0
        walkStep = 0
    }

    func enterIdle() {
        state = .idle
        stateTime = 0
        pet.sprite = .idle
    }

    // MARK: drag

    func beginDrag() {
        buttonHeld = true
        slipped = false
        state = .dragging
        hopTime = -1
        lastDragPoint = pos
        lastDragTime = ProcessInfo.processInfo.systemUptime
        dragVX = 0
        dragVY = 0
        totalDragDist = 0
        vx = 0
        vy = 0
    }

    func moveDrag(to p: NSPoint) {
        if slipped { return }   // he broke free; ignore the rest of this grab
        let now = ProcessInfo.processInfo.systemUptime
        let dt = CGFloat(max(now - lastDragTime, 0.001))
        let dx = p.x - lastDragPoint.x
        let dy = p.y - lastDragPoint.y
        let instVX = dx / dt
        let instVY = dy / dt
        dragVX = dragVX * 0.6 + instVX * 0.4
        dragVY = dragVY * 0.6 + instVY * 0.4
        totalDragDist += hypot(dx, dy)
        lastDragPoint = p
        lastDragTime = now
        pos = p
        let vf = screenFrame()
        pos.y = max(vf.minY, pos.y)
        panel.setFrameOrigin(pos)

        if totalDragDist > 1100 {
            // dragged / shaken too much: slips out of the grab and falls
            slipped = true
            Log.write("slipped free after drag distance \(Int(totalDragDist))")
            startFall(vx: dragVX * 0.5, vy: min(dragVY, 0))
        }
    }

    func endDrag() {
        buttonHeld = false
        if slipped {
            slipped = false
            return
        }
        // if the mouse stopped before release, the toss velocity should be ~0
        let sinceMove = CGFloat(ProcessInfo.processInfo.systemUptime - lastDragTime)
        if sinceMove > 0.08 { dragVX *= 0.2; dragVY *= 0.2 }
        let vf = screenFrame()
        if pos.y > vf.minY + 6 {
            startFall(vx: dragVX, vy: dragVY)
        } else {
            pos.y = vf.minY
            if totalDragDist > 450 {
                landCrash(impactVY: -200, dropHeight: 0)
            } else {
                landOnFeet()
            }
        }
    }

    func startFall(vx fx: CGFloat, vy fy: CGFloat) {
        state = .falling
        vx = max(-1400, min(1400, fx))
        vy = max(-600, min(900, fy))
        dropStartY = pos.y
        fallSpin = 0
        pet.sprite = .idle
        hopTime = -1
        Log.write("falling from y=\(Int(pos.y)) vx=\(Int(vx)) vy=\(Int(vy)) drag=\(Int(totalDragDist))")
    }

    func landOnFeet() {
        Log.write("landed on feet")
        vx = 0; vy = 0
        if paused { enterIdle() } else { enterWalking() }
    }

    func landCrash(impactVY: CGFloat, dropHeight: CGFloat) {
        Log.write("CRASH impact vy=\(Int(impactVY)) drop=\(Int(dropHeight)) drag=\(Int(totalDragDist))")
        state = .crashed
        crashTimer = 0
        impactTime = 0
        pet.sprite = .crash
        // rebound + slide
        vy = min(260, abs(impactVY) * 0.22)
        slideVX = vx * 0.5 + (pet.facingLeft ? -1 : 1) * 40
        vx = 0
    }

    // MARK: animation loop

    func step() {
        let dt = tick
        let vf = screenFrame()
        let ground = vf.minY
        stateTime += dt
        breathPhase += dt

        var bob: CGFloat = 0
        var tilt: CGFloat = 0
        var sx: CGFloat = 1
        var sy: CGFloat = 1
        var shake: CGFloat = 0

        let leftEdge = vf.minX + 8
        let rightEdge = vf.maxX - size - 8

        switch state {
        case .walking:
            if paused { enterIdle(); break }
            let dir: CGFloat = pet.facingLeft ? -1 : 1
            pos.x += dir * walkSpeed * dt
            var reachedEnd = false
            if pet.facingLeft && pos.x <= leftEdge { pos.x = leftEdge; reachedEnd = true }
            if !pet.facingLeft && pos.x >= rightEdge { pos.x = rightEdge; reachedEnd = true }
            pos.y = ground

            // 4-step cycle: idle -> walk1 -> walk2 -> walk1
            frameClock += dt
            if frameClock >= stepInterval {
                frameClock -= stepInterval
                walkStep = (walkStep + 1) % 4
            }
            switch walkStep {
            case 0: pet.sprite = .idle
            case 2: pet.sprite = .walk2
            default: pet.sprite = .walk1
            }
            walkPhase += dt * (2 * .pi / (stepInterval * 2))   // one bob per two steps
            bob = abs(sin(walkPhase)) * 3.0
            tilt = -dir * 2.0 * .pi / 180.0 + sin(walkPhase) * 0.012 * dir
            if reachedEnd {
                state = .idle
                stateTime = 0
                endPause = true
                pet.sprite = .idle
            }

        case .idle:
            pos.y += (ground - pos.y) * min(1, dt * 8)
            pet.sprite = .idle
            sy = 1 + 0.015 * sin(breathPhase * 2.2)
            bob = 0.6 * (1 + sin(breathPhase * 2.2))
            if endPause {
                if stateTime >= 0.9 {
                    pet.facingLeft.toggle()
                    if paused { enterIdle() } else { enterWalking() }
                }
            } else if !paused {
                enterWalking()
            }

        case .dragging:
            pet.sprite = .idle
            // dangling tilt follows horizontal velocity
            let target = max(-0.42, min(0.42, -dragVX / 2200))
            tilt = target
            bob = 2
            sy = 1.02
            // decay measured velocity when the pointer pauses
            if CGFloat(ProcessInfo.processInfo.systemUptime - lastDragTime) > 0.05 {
                dragVX *= 0.85
                dragVY *= 0.85
            }

        case .falling:
            vy -= gravity * dt
            vx *= pow(0.55, dt)          // slight air damping
            pos.x += vx * dt
            pos.y += vy * dt
            let minX = vf.minX
            let maxX = vf.maxX - size
            if pos.x < minX { pos.x = minX; vx = -vx * 0.55 }
            if pos.x > maxX { pos.x = maxX; vx = -vx * 0.55 }
            pet.sprite = .idle
            if abs(vy) > 300 || abs(vx) > 300 {
                fallSpin += dt * (vx >= 0 ? -1 : 1) * min(6.0, (abs(vy) + abs(vx)) / 350)
                tilt = max(-0.6, min(0.6, fallSpin * 0.25))
            } else {
                tilt *= 0.9
            }
            sy = 1.03
            if pos.y <= ground {
                let impact = vy
                let drop = dropStartY - ground
                pos.y = ground
                tilt = 0
                if drop > 120 || abs(impact) > 480 || totalDragDist > 450 {
                    landCrash(impactVY: impact, dropHeight: drop)
                } else if impact < -250 {
                    vy = -impact * 0.25   // tiny hop, still falling
                    pos.y = ground + 0.5
                } else {
                    landOnFeet()
                }
            }

        case .crashed:
            crashTimer += dt
            pet.sprite = .crash
            // impact bounce / thud
            if impactTime >= 0 {
                impactTime += dt
                vy -= gravity * dt
                pos.y += vy * dt
                if pos.y <= ground {
                    pos.y = ground
                    if vy < -60 { vy = -vy * 0.3 } else { vy = 0 }
                }
                // horizontal slide with friction
                pos.x += slideVX * dt
                slideVX *= pow(0.02, dt)
                let minX = vf.minX
                let maxX = vf.maxX - size
                pos.x = max(minX, min(pos.x, maxX))
                let thud = max(0, 1 - impactTime / 0.35)
                sy = 1 - 0.10 * thud * abs(cos(impactTime * 22))
                sx = 1 + 0.06 * thud
                if impactTime > 0.6 { impactTime = -1; sy = 1; sx = 1 }
            } else {
                pos.y = ground
            }
            // dizzy breathing / shake while knocked down
            shake = sin(crashTimer * 18) * 1.2 * max(0, 1 - crashTimer / 2.4)
            bob = 0.5 * (1 + sin(crashTimer * 3.0))
            if crashTimer >= 2.4 {
                state = .recovering
                recoverTime = 0
                Log.write("recovering from crash")
            }

        case .recovering:
            recoverTime += dt
            pos.y = ground
            let dur: CGFloat = 0.45
            let u = min(1, recoverTime / dur)
            if recoverTime < 0.12 {
                pet.sprite = .crash
                sy = 0.94
            } else {
                pet.sprite = .idle
                let h = sin((recoverTime - 0.12) / (dur - 0.12) * .pi)
                bob = max(0, h) * size * 0.14
                sy = 1 + 0.04 * h
            }
            if u >= 1 {
                totalDragDist = 0
                if paused { enterIdle() } else { enterWalking() }
            }
        }

        // overlay hop animation (click feedback)
        if hopTime >= 0 && (state == .walking || state == .idle) {
            hopTime += dt
            let hopDur: CGFloat = 0.36
            let total = hopDur * CGFloat(hopCount)
            if hopTime >= total {
                hopTime = -1
            } else {
                let local = (hopTime.truncatingRemainder(dividingBy: hopDur)) / hopDur
                let h = sin(local * .pi)
                bob += h * size * 0.16
                sy *= 1 + 0.05 * h
                if local < 0.15 { sy *= 0.94 }
                pet.sprite = .idle
            }
        } else if hopTime >= 0 {
            hopTime = -1
        }

        // keep on screen horizontally
        pos.x = max(vf.minX - size * 0.05, min(pos.x, vf.maxX - size * 0.95))

        pet.bob = bob
        pet.tilt = tilt
        pet.squashX = sx
        pet.squashY = sy
        pet.shakeX = shake
        panel.setFrameOrigin(pos)
        pet.needsDisplay = true
    }

    func startHop(count: Int) {
        if state == .crashed || state == .recovering || state == .falling { return }
        hopCount = count
        hopTime = 0
    }

    // MARK: clicks

    func handleSingleClick() {
        startHop(count: 1)
        pet.needsDisplay = true
        let trusted = GrokBot.accessibilityGranted
        Log.write("single click action; accessibility=\(trusted) grokFrontmost=\(GrokBot.isFrontmost)")
        if trusted {
            GrokBot.postPointAndChat()
        } else {
            let wasFront = GrokBot.isFrontmost
            GrokBot.openApp()
            if wasFront {
                GrokBot.requestAccessibility()
                showHint("Ghost clicked! Allow GhostBot in Accessibility to use ⌥Space Point & Chat.")
            } else {
                showHint("Ghost clicked — opened Grok Bot")
            }
        }
    }

    func showHint(_ text: String) {
        hintWindow?.orderOut(nil)
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.sizeToFit()
        let pad: CGFloat = 10
        let w = label.frame.width + pad * 2
        let h = label.frame.height + pad
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary]
        let bg = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.9).cgColor
        bg.layer?.cornerRadius = 8
        label.frame.origin = NSPoint(x: pad, y: pad / 2)
        bg.addSubview(label)
        p.contentView = bg
        let vf = screenFrame()
        var x = pos.x + size / 2 - w / 2
        x = max(vf.minX + 4, min(x, vf.maxX - w - 4))
        p.setFrameOrigin(NSPoint(x: x, y: pos.y + size + 6))
        p.orderFrontRegardless()
        hintWindow = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self, weak p] in
            p?.orderOut(nil)
            if self?.hintWindow === p { self?.hintWindow = nil }
        }
    }

    // MARK: menus

    func buildMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        m.addItem(item("Point & Chat (⌥Space)", #selector(menuPointAndChat)))
        m.addItem(item("Open Grok Bot", #selector(menuOpenGrok)))
        m.addItem(.separator())
        m.addItem(item(paused ? "Resume Walking" : "Pause Walking", #selector(menuTogglePause)))
        let sizeItem = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (title, value) in [("Small", CGFloat(105)), ("Medium", CGFloat(140)), ("Large", CGFloat(180))] {
            let it = item(title, #selector(menuSize(_:)))
            it.representedObject = value
            it.state = abs(size - value) < 0.5 ? .on : .off
            sub.addItem(it)
        }
        sizeItem.submenu = sub
        m.addItem(sizeItem)
        m.addItem(.separator())
        let ax = item(GrokBot.accessibilityGranted ? "Accessibility: Granted ✓" : "Allow Accessibility for ⌥Space…",
                      #selector(menuAccessibility))
        ax.isEnabled = !GrokBot.accessibilityGranted
        m.addItem(ax)
        m.addItem(.separator())
        m.addItem(item("Quit GhostBot", #selector(menuQuit)))
        return m
    }

    func item(_ title: String, _ sel: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.target = self
        return i
    }

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = statusItem.button {
            let img = loadImage("ghost_idle")
            let icon = NSImage(size: NSSize(width: 18, height: 18))
            icon.lockFocus()
            img.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18), from: .zero, operation: .sourceOver, fraction: 1)
            icon.unlockFocus()
            icon.isTemplate = false
            b.image = icon
            b.toolTip = "GhostBot"
        }
        statusItem.menu = buildMenu()
        statusItem.menu?.delegate = self
    }

    @objc func menuPointAndChat() {
        startHop(count: 1)
        if GrokBot.accessibilityGranted {
            GrokBot.postPointAndChat()
        } else {
            GrokBot.requestAccessibility()
            GrokBot.openApp()
        }
    }

    @objc func menuOpenGrok() { GrokBot.openApp() }

    @objc func menuTogglePause() {
        paused.toggle()
        Log.write("paused=\(paused)")
        if paused && state == .walking { enterIdle(); endPause = false }
        if !paused && state == .idle && !endPause { enterWalking() }
    }

    @objc func menuSize(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? CGFloat else { return }
        let bottom = pos.y
        let centerX = pos.x + size / 2
        size = v
        pos = NSPoint(x: centerX - size / 2, y: bottom)
        panel.setFrame(NSRect(origin: pos, size: NSSize(width: size, height: size + headroom)), display: true)
        pet.headroom = headroom
        pet.needsDisplay = true
    }

    @objc func menuAccessibility() {
        GrokBot.requestAccessibility()
        GrokBot.openAccessibilitySettings()
    }

    @objc func menuQuit() { NSApp.terminate(nil) }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        menu.removeAllItems()
        let fresh = buildMenu()
        for it in fresh.items {
            fresh.removeItem(it)
            menu.addItem(it)
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
