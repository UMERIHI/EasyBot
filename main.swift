import Cocoa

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

// MARK: - Grok Bot integration (zero permission)

enum GrokBot {
    static let bundleID = "com.anysphere.sand"
    static let appPath = "/Applications/Grok Bot.app"
    /// Opens Grok Bot directly on Main's chat. No Accessibility permission required.
    static let chatURL = URL(string: "grokbot://app/v1/agent?id=b7df32d5-c924-44e6-bb6b-ef2acac0625b")!

    static func running() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    /// Brings Grok Bot to the foreground (launches it if it is not running). No Accessibility needed.
    @discardableResult
    static func activateGrokBot() -> Bool {
        if let app = running() {
            let ok = app.activate(options: [.activateIgnoringOtherApps])
            Log.write("activate running Grok Bot (ignoring other apps) -> \(ok)")
            if ok { return true }
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        let path = URL(fileURLWithPath: appPath)
        if FileManager.default.fileExists(atPath: path.path) {
            NSWorkspace.shared.openApplication(at: path, configuration: cfg, completionHandler: nil)
            Log.write("openApplication \(appPath)")
            return true
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: cfg, completionHandler: nil)
            Log.write("openApplication \(url.path)")
            return true
        }
        Log.write("Grok Bot not found")
        return false
    }

    /// Opens the Main chat through the grokbot:// deep link, then explicitly brings Grok Bot
    /// to the foreground. Falls back to launching the app. Never moves or animates Ghost.
    @discardableResult
    static func openMainChat() -> Bool {
        var opened = false
        if NSWorkspace.shared.urlForApplication(toOpen: chatURL) != nil {
            opened = NSWorkspace.shared.open(chatURL)
            Log.write("open deep link \(chatURL.absoluteString) -> \(opened)")
        } else {
            Log.write("no handler registered for grokbot:// ; falling back to app launch")
        }
        let front = activateGrokBot()
        if opened || front { return true }
        return openApp()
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
}

// MARK: - Pet view

enum PetState { case walking, idle, dragging, falling, crashed, recovering }

enum Sprite { case idle, walk1, walk2, walk3, walk4, crash }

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
    static let dragThreshold: CGFloat = 10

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
        // A click stays a click until the pointer really travels >= 10 px.
        if !didDrag && hypot(dx, dy) >= PetView.dragThreshold {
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
        if moved >= PetView.dragThreshold {
            // moved far but never got a drag event: not a click
            return
        }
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
    let walkSpeed: CGFloat = 72          // cruise speed, px/s
    let frameInterval: CGFloat = 0.13    // seconds per walk frame at cruise (~7.7 fps)
    /// Horizontal distance per walk frame at cruise; frames advance by distance so feet never skate.
    var frameDistance: CGFloat { walkSpeed * frameInterval }
    let walkAccel: CGFloat = 200         // px/s^2 ease-in
    let walkDecel: CGFloat = 170         // px/s^2 ease-out before turning
    let slowZone: CGFloat = 55           // px before an edge where he starts slowing
    var currentSpeed: CGFloat = 0
    var strideDist: CGFloat = 0
    let gravity: CGFloat = 2200

    var headroom: CGFloat { size * 0.30 }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("GhostBot v4 launched (4-frame human walk, click opens Grok Bot without hopping)")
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
        for (key, name) in [(Sprite.idle, "ghost_idle"), (.walk1, "ghost_walk1"), (.walk2, "ghost_walk2"), (.walk3, "ghost_walk3"), (.walk4, "ghost_walk4"), (.crash, "ghost_crash")] {
            pet.images[key] = loadImage(name)
        }
        panel.contentView = pet

        pet.onSingleClick = { [weak self] in self?.handleSingleClick() }
        pet.onDoubleClick = { [weak self] in
            Log.write("double click -> open Grok Bot main chat (no hop)")
            GrokBot.openMainChat()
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
        strideDist = 0
        currentSpeed = 0          // ease in from a standstill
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
            let remaining = pet.facingLeft ? (pos.x - leftEdge) : (rightEdge - pos.x)

            // ease-out as he approaches the edge, ease-in after starting
            var target = walkSpeed
            if remaining < slowZone {
                target = max(walkSpeed * 0.18, walkSpeed * remaining / slowZone)
            }
            if currentSpeed < target {
                currentSpeed = min(target, currentSpeed + walkAccel * dt)
            } else {
                currentSpeed = max(target, currentSpeed - walkDecel * dt)
            }
            let step = min(currentSpeed * dt, max(0, remaining))
            pos.x += dir * step
            pos.y = ground

            var reachedEnd = false
            if pet.facingLeft && pos.x <= leftEdge + 0.01 { pos.x = leftEdge; reachedEnd = true }
            if !pet.facingLeft && pos.x >= rightEdge - 0.01 { pos.x = rightEdge; reachedEnd = true }

            // 4-frame human cycle driven by distance travelled:
            // walk1 contact (L fwd) -> walk2 passing -> walk3 contact (R fwd) -> walk4 passing
            strideDist += step
            while strideDist >= frameDistance {
                strideDist -= frameDistance
                walkStep = (walkStep + 1) % 4
            }
            let cycle: [Sprite] = [.walk1, .walk2, .walk3, .walk4]
            pet.sprite = cycle[walkStep]

            // stride phase 0..2pi over the full 4-frame cycle; contacts at 0 and pi, passing at pi/2 and 3pi/2
            let phase = (CGFloat(walkStep) + strideDist / frameDistance) / 4 * 2 * .pi
            let speedRatio = min(1, currentSpeed / walkSpeed)
            // 0 px on contact frames, 2.5 px up on passing frames
            bob = 2.5 * (0.5 - 0.5 * cos(phase * 2)) * speedRatio
            // subtle forward lean (~2.5 degrees) in the direction of travel
            tilt = -dir * 2.5 * .pi / 180.0 * speedRatio
            if reachedEnd {
                state = .idle
                stateTime = 0
                endPause = true
                currentSpeed = 0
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
        // A clean click never hops, lifts, or moves Ghost; it only opens Grok Bot.
        hopTime = -1
        Log.write("single click -> open Grok Bot main chat via grokbot:// (no hop), state=\(state) y=\(Int(pos.y))")
        GrokBot.openMainChat()
    }

    /// Right-click action: toss Ghost upward so he falls and crash-lands.
    func dropCrash() {
        if state == .dragging { return }
        Log.write("menu Drop / Crash")
        totalDragDist = 0
        let vf = screenFrame()
        pos.y = max(pos.y, vf.minY) + 1
        startFall(vx: 0, vy: 520)
        dropStartY = pos.y + 400   // guarantee a crash landing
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
        m.addItem(item("Open Grok Bot", #selector(menuOpenGrok)))
        m.addItem(item("Drop / Crash", #selector(menuDropCrash)))
        m.addItem(item("Walk / Pause", #selector(menuTogglePause)))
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

    @objc func menuOpenGrok() { GrokBot.openMainChat() }

    @objc func menuDropCrash() { dropCrash() }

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
