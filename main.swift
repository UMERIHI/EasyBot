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

// MARK: - Rigged 2D Pose

enum PetState { case walking, idle, dragging, falling, crashed, recovering }

enum RigPart: String, CaseIterable {
    case head = "part_head"
    case headBlink = "part_head_blink"
    case torso = "part_torso"
    case armGun = "part_arm_gun"
    case armBack = "part_arm_back"
    case legFront = "part_leg_front"
    case legBack = "part_leg_back"
    case crash = "ghost_crash"
}

struct RigPose {
    var crashed = false
    var blinking = false
    var starPhase: CGFloat = 0

    // All angles in degrees (CCW positive when facing right, matching PIL preview math)
    var torsoLeanDeg: CGFloat = 0
    var headTiltDeg: CGFloat = 0
    var frontLegDeg: CGFloat = 0
    var backLegDeg: CGFloat = 0
    var frontArmDeg: CGFloat = 0
    var backArmDeg: CGFloat = 0

    // Offsets in canonical 512x512 rig space
    var frontLegLift: CGFloat = 0
    var backLegLift: CGFloat = 0
    var headBob: CGFloat = 0
    var hipDrop: CGFloat = 0      // positive moves hips DOWN from neutral passing height
    var idleBreathY: CGFloat = 0  // positive moves torso UP slightly during idle breathing
}

// MARK: - Pet view (30fps CoreGraphics articulated puppet renderer)

final class PetView: NSView {
    var parts: [RigPart: NSImage] = [:]
    var pose = RigPose()

    var facingLeft = true
    var bob: CGFloat = 0          // extra vertical offset in points (recovery / bounce)
    var tilt: CGFloat = 0         // whole-body radians (drag / fall)
    var squashX: CGFloat = 1
    var squashY: CGFloat = 1
    var shakeX: CGFloat = 0

    var headroom: CGFloat = 0

    var onSingleClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var menuProvider: (() -> NSMenu)?
    var onDragBegan: (() -> Void)?
    var onDragMoved: ((NSPoint) -> Void)?
    var onDragEnded: (() -> Void)?

    // Canonical 512x512 rig constants (identical to preview-rig-v5.png!)
    static let rigCanvas: CGFloat = 512.0
    static let groundY: CGFloat = 446.0
    static let legLen: CGFloat = 94.0

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .high

        let side = bounds.width
        let scale = side / PetView.rigCanvas

        ctx.saveGState()
        ctx.translateBy(x: bounds.midX + shakeX, y: bob)
        ctx.rotate(by: tilt)
        ctx.scaleBy(x: (facingLeft ? -1 : 1) * squashX, y: squashY)
        ctx.translateBy(x: -bounds.midX, y: 0)

        if pose.crashed {
            if let crashImg = parts[.crash] {
                let rect = NSRect(x: 0, y: 0, width: side, height: side)
                crashImg.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0,
                              respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            }
            drawOrbitingStars(in: ctx, side: side, phase: pose.starPhase)
            ctx.restoreGState()
            return
        }

        // Convert canonical 512-space Y-down (cx, cy) -> CoreGraphics Y-up points
        // Ground line (cy = 446) sits at y = 2pt above window bottom.
        let groundOffsetPt: CGFloat = 2.0
        func toCG(_ cx: CGFloat, _ cy: CGFloat) -> CGPoint {
            CGPoint(x: cx * scale, y: (PetView.groundY - cy) * scale + groundOffsetPt)
        }

        func drawPart(_ part: RigPart, cx: CGFloat, cy: CGFloat, angleDeg: CGFloat) {
            guard let img = parts[part] else { return }
            let pt = toCG(cx, cy)
            let w = img.size.width * scale
            let h = img.size.height * scale
            ctx.saveGState()
            ctx.translateBy(x: pt.x, y: pt.y)
            ctx.rotate(by: angleDeg * .pi / 180.0)
            let rect = NSRect(x: -w / 2, y: -h / 2, width: w, height: h)
            img.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0,
                     respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            ctx.restoreGState()
        }

        // Neutral passing hip Y = groundY - legLen = 352.0
        let hipY = (PetView.groundY - PetView.legLen) + pose.hipDrop - pose.idleBreathY
        let tx: CGFloat = 258.0
        let ty: CGFloat = hipY - 17.0

        // Rotate child pivot offsets by torsoLeanDeg (in Y-down space, CW = -torsoLeanDeg)
        let rad = -pose.torsoLeanDeg * .pi / 180.0
        let cosR = cos(rad), sinR = sin(rad)
        func childPos(_ dx: CGFloat, _ dy: CGFloat) -> (CGFloat, CGFloat) {
            (tx + dx * cosR - dy * sinR, ty + dx * sinR + dy * cosR)
        }

        // Draw order (back to front):
        // 1. Back arm
        let ba = childPos(40, -65)
        drawPart(.armBack, cx: ba.0, cy: ba.1, angleDeg: pose.backArmDeg)

        // 2. Back leg (slightly darker for crisp depth separation)
        let bl = childPos(8, 17)
        drawPart(.legBack, cx: bl.0, cy: bl.1 - pose.backLegLift, angleDeg: pose.backLegDeg)

        // 3. Front leg
        let fl = childPos(-8, 17)
        drawPart(.legFront, cx: fl.0, cy: fl.1 - pose.frontLegLift, angleDeg: pose.frontLegDeg)

        // 4. Torso
        drawPart(.torso, cx: tx, cy: ty, angleDeg: pose.torsoLeanDeg)

        // 5. Head (with secondary-motion bob + periodic blink)
        let hd = childPos(-2, -80)
        drawPart(pose.blinking ? .headBlink : .head, cx: hd.0, cy: hd.1 - pose.headBob, angleDeg: pose.headTiltDeg)

        // 6. Front arm + rifle
        let fa = childPos(-56, -67)
        drawPart(.armGun, cx: fa.0, cy: fa.1, angleDeg: pose.frontArmDeg)

        ctx.restoreGState()
    }

    private func drawOrbitingStars(in ctx: CGContext, side: CGFloat, phase: CGFloat) {
        // Head in ghost_crash.png sits around (0.64 * side, 0.44 * side) in Y-up coordinates
        let centerX = side * 0.65
        let centerY = side * 0.61
        let rx = side * 0.16
        let ry = side * 0.055

        // Subtle dizzy orbit ring
        ctx.saveGState()
        ctx.setStrokeColor(NSColor(calibratedWhite: 0.95, alpha: 0.45).cgColor)
        ctx.setLineWidth(1.2)
        ctx.setLineDash(phase: phase * 10, lengths: [6, 5])
        ctx.strokeEllipse(in: CGRect(x: centerX - rx, y: centerY - ry, width: rx * 2, height: ry * 2))
        ctx.restoreGState()

        // 3 orbiting 5-point yellow cartoon stars
        for i in 0..<3 {
            let a = phase + CGFloat(i) * (2.0 * .pi / 3.0)
            let sx = centerX + cos(a) * rx
            let sy = centerY + sin(a) * ry
            // Slight depth scale: stars in front (sin < 0) appear slightly larger
            let depthScale: CGFloat = 0.85 + 0.25 * (0.5 - 0.5 * sin(a))
            let outerR = side * 0.044 * depthScale
            let innerR = outerR * 0.46
            drawStar(in: ctx, center: CGPoint(x: sx, y: sy), outerR: outerR, innerR: innerR, spin: phase * 1.6 + CGFloat(i))
        }
    }

    private func drawStar(in ctx: CGContext, center: CGPoint, outerR: CGFloat, innerR: CGFloat, spin: CGFloat) {
        let path = CGMutablePath()
        for p in 0..<10 {
            let r = (p % 2 == 0) ? outerR : innerR
            let ang = spin + CGFloat(p) * (.pi / 5.0)
            let pt = CGPoint(x: center.x + cos(ang) * r, y: center.y + sin(ang) * r)
            if p == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.88, blue: 0.22, alpha: 1.0).cgColor)
        ctx.setStrokeColor(NSColor(calibratedRed: 0.14, green: 0.12, blue: 0.10, alpha: 0.95).cgColor)
        ctx.setLineWidth(1.3)
        ctx.drawPath(using: .fillStroke)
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
        if moved >= PetView.dragThreshold { return }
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

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var panel: NSPanel!
    var pet: PetView!
    var statusItem: NSStatusItem!
    var timer: Timer?
    var hintWindow: NSPanel?

    var size: CGFloat = 140
    var pos = NSPoint.zero
    var state: PetState = .walking
    var paused = false

    // Timing (strict 30 FPS cap)
    static let targetFPS: Double = 30.0
    let timerInterval: TimeInterval = 1.0 / AppDelegate.targetFPS
    var lastStepTime: TimeInterval = 0

    // Animation clocks & kinematics
    var stateTime: CGFloat = 0
    var walkPhase: CGFloat = 0
    var breathPhase: CGFloat = 0
    var endPause = false

    // Blink state
    var nextBlinkIn: CGFloat = 3.4
    var blinkRemaining: CGFloat = 0

    // Drag pendulum lag
    var dragLegSwing: CGFloat = 0
    var dragLegVel: CGFloat = 0

    // Physics
    var vx: CGFloat = 0
    var vy: CGFloat = 0
    var dropStartY: CGFloat = 0
    var fallSpin: CGFloat = 0
    var crashTimer: CGFloat = 0
    var impactTime: CGFloat = -1
    var slideVX: CGFloat = 0
    var recoverTime: CGFloat = 0

    // Drag tracking
    var lastDragPoint: NSPoint = .zero
    var lastDragTime: TimeInterval = 0
    var dragVX: CGFloat = 0
    var dragVY: CGFloat = 0
    var totalDragDist: CGFloat = 0
    var slipped = false
    var buttonHeld = false

    // Walk calibration (zero foot skating!)
    let walkSpeed: CGFloat = 68          // cruise speed, pt/s
    let walkAccel: CGFloat = 180         // pt/s^2 ease-in
    let walkDecel: CGFloat = 160         // pt/s^2 ease-out
    let slowZone: CGFloat = 60           // pt before an edge where he slows smoothly
    var currentSpeed: CGFloat = 0
    /// Horizontal pt per radian of walkPhase: matched to 2 * legLen * sin(29deg) / pi * (size / 512)
    var strideLength: CGFloat {
        let halfCycleRig = 2.0 * PetView.legLen * sin(29.0 * .pi / 180.0)
        return (halfCycleRig * (size / PetView.rigCanvas)) / .pi
    }
    let gravity: CGFloat = 2200

    var headroom: CGFloat { size * 0.28 }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("GhostBot v5 launched (fluid 30fps rigged 2D chibi Ghost, zero-hop click)")
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        pos = NSPoint(x: vf.maxX - size - 8, y: vf.minY)

        panel = NSPanel(contentRect: NSRect(origin: pos, size: NSSize(width: size, height: size + headroom)),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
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
        for part in RigPart.allCases {
            pet.parts[part] = loadImage(part.rawValue)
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

        lastStepTime = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: timerInterval, repeats: true) { [weak self] _ in self?.step() }
        t.tolerance = 0.002
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func loadImage(_ name: String) -> NSImage {
        if let url = Bundle.main.url(forResource: name, withExtension: "png"), let img = NSImage(contentsOf: url) {
            return img
        }
        Log.write("missing image \(name)")
        return NSImage(size: NSSize(width: 64, height: 64))
    }

    func screenFrame() -> NSRect {
        if let m = NSScreen.main { return m.visibleFrame }
        return panel?.screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    // MARK: state transitions

    func enterWalking() {
        state = .walking
        stateTime = 0
        endPause = false
        currentSpeed = 0
    }

    func enterIdle() {
        state = .idle
        stateTime = 0
        currentSpeed = 0
    }

    // MARK: drag

    func beginDrag() {
        buttonHeld = true
        slipped = false
        state = .dragging
        lastDragPoint = pos
        lastDragTime = ProcessInfo.processInfo.systemUptime
        dragVX = 0
        dragVY = 0
        totalDragDist = 0
        vx = 0
        vy = 0
    }

    func moveDrag(to p: NSPoint) {
        if slipped { return }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = CGFloat(max(now - lastDragTime, 0.001))
        let dx = p.x - lastDragPoint.x
        let dy = p.y - lastDragPoint.y
        dragVX = dragVX * 0.6 + (dx / dt) * 0.4
        dragVY = dragVY * 0.6 + (dy / dt) * 0.4
        totalDragDist += hypot(dx, dy)
        lastDragPoint = p
        lastDragTime = now
        pos = p
        let vf = screenFrame()
        pos.y = max(vf.minY, pos.y)
        panel.setFrameOrigin(pos)

        if totalDragDist > 1100 {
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
        vy = min(260, abs(impactVY) * 0.22)
        slideVX = vx * 0.5 + (pet.facingLeft ? -1 : 1) * 40
        vx = 0
    }

    // MARK: 30 FPS animation loop

    func step() {
        let now = ProcessInfo.processInfo.systemUptime
        let rawDt = CGFloat(now - lastStepTime)
        lastStepTime = now
        let dt = min(max(rawDt, 0.001), 0.05)

        let vf = screenFrame()
        let ground = vf.minY
        stateTime += dt
        breathPhase += dt

        // Periodic cute eye blink (every 3.2 - 5.5s, 115ms duration)
        if blinkRemaining > 0 {
            blinkRemaining -= dt
        } else {
            nextBlinkIn -= dt
            if nextBlinkIn <= 0 {
                blinkRemaining = 0.115
                nextBlinkIn = CGFloat.random(in: 3.2...5.5)
            }
        }

        var pose = RigPose()
        pose.blinking = blinkRemaining > 0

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

            var target = walkSpeed
            if remaining < slowZone {
                target = max(walkSpeed * 0.15, walkSpeed * remaining / slowZone)
            }
            if currentSpeed < target {
                currentSpeed = min(target, currentSpeed + walkAccel * dt)
            } else {
                currentSpeed = max(target, currentSpeed - walkDecel * dt)
            }

            let stepDist = min(currentSpeed * dt, max(0, remaining))
            pos.x += dir * stepDist
            pos.y = ground

            var reachedEnd = false
            if pet.facingLeft && pos.x <= leftEdge + 0.01 { pos.x = leftEdge; reachedEnd = true }
            if !pet.facingLeft && pos.x >= rightEdge - 0.01 { pos.x = rightEdge; reachedEnd = true }

            // Continuous walk phase proportional to horizontal distance moved (zero foot skating!)
            walkPhase += stepDist / strideLength
            if walkPhase > 2.0 * .pi { walkPhase -= 2.0 * .pi }

            let speedRatio = min(1.0, currentSpeed / walkSpeed)
            let maxLegDeg: CGFloat = 29.0 * speedRatio

            pose.frontLegDeg = sin(walkPhase) * maxLegDeg
            pose.backLegDeg = sin(walkPhase + .pi) * maxLegDeg

            // Natural foot lift during forward swing
            pose.frontLegLift = max(0, cos(walkPhase)) * 14.0 * speedRatio
            pose.backLegLift = max(0, cos(walkPhase + .pi)) * 14.0 * speedRatio

            // Ground-locked IK hip height: planted foot stays locked to ground baseline every frame!
            let frontReach = cos(pose.frontLegDeg * .pi / 180.0) * PetView.legLen - pose.frontLegLift
            let backReach = cos(pose.backLegDeg * .pi / 180.0) * PetView.legLen - pose.backLegLift
            pose.hipDrop = max(0, PetView.legLen - max(frontReach, backReach))

            // Forward lean, secondary-motion head lag, counter-swinging arms
            pose.torsoLeanDeg = -3.2 * speedRatio
            let hCos = cos(walkPhase - 0.35)
            pose.headBob = (hCos * hCos) * 4.0 * speedRatio
            pose.headTiltDeg = pose.torsoLeanDeg * 0.55 + sin(walkPhase * 2.0 - 0.4) * 2.0 * speedRatio
            pose.frontArmDeg = sin(walkPhase + .pi) * 12.0 * speedRatio
            pose.backArmDeg = sin(walkPhase) * 18.0 * speedRatio

            if reachedEnd {
                state = .idle
                stateTime = 0
                endPause = true
                currentSpeed = 0
            }

        case .idle:
            pos.y += (ground - pos.y) * min(1, dt * 8)
            // Gentle breathing bob (~1.5pt at 140pt scale -> ~5.5px in 512-space)
            let b = sin(breathPhase * 2.2)
            pose.idleBreathY = (b * 0.5 + 0.5) * 5.2
            pose.headBob = (sin(breathPhase * 2.2 - 0.4) * 0.5 + 0.5) * 2.0
            pose.frontArmDeg = b * 1.6
            pose.backArmDeg = -b * 2.0
            if endPause {
                if stateTime >= 0.85 {
                    pet.facingLeft.toggle()
                    if paused { enterIdle() } else { enterWalking() }
                }
            } else if !paused {
                enterWalking()
            }

        case .dragging:
            // Playful pendulum dangle & kick driven by horizontal drag velocity
            let dirSign: CGFloat = pet.facingLeft ? -1 : 1
            let targetSwing = max(-34, min(34, -dragVX * dirSign / 32.0))
            let springAcc = (targetSwing - dragLegSwing) * 42.0 - dragLegVel * 7.5
            dragLegVel += springAcc * dt
            dragLegSwing += dragLegVel * dt
            let kick = sin(breathPhase * 11.0) * 11.0

            pose.frontLegDeg = dragLegSwing + kick
            pose.backLegDeg = dragLegSwing - kick * 0.85
            pose.frontArmDeg = dragLegSwing * 0.5 - 10
            pose.backArmDeg = dragLegSwing * 0.65 + 14
            pose.headTiltDeg = -dragLegSwing * 0.25
            tilt = max(-0.36, min(0.36, -dragVX / 2400))
            bob = 2
            if CGFloat(ProcessInfo.processInfo.systemUptime - lastDragTime) > 0.05 {
                dragVX *= 0.82
                dragVY *= 0.82
            }

        case .falling:
            vy -= gravity * dt
            vx *= pow(0.55, dt)
            pos.x += vx * dt
            pos.y += vy * dt
            let minX = vf.minX
            let maxX = vf.maxX - size
            if pos.x < minX { pos.x = minX; vx = -vx * 0.55 }
            if pos.x > maxX { pos.x = maxX; vx = -vx * 0.55 }

            // Flailing limbs while falling
            let flail = sin(breathPhase * 16.0)
            pose.frontLegDeg = flail * 24
            pose.backLegDeg = -flail * 24
            pose.frontArmDeg = -18 + flail * 10
            pose.backArmDeg = 28 - flail * 16
            if abs(vy) > 300 || abs(vx) > 300 {
                fallSpin += dt * (vx >= 0 ? -1 : 1) * min(6.0, (abs(vy) + abs(vx)) / 350)
                tilt = max(-0.55, min(0.55, fallSpin * 0.25))
            } else {
                tilt *= 0.9
            }
            if pos.y <= ground {
                let impact = vy
                let drop = dropStartY - ground
                pos.y = ground
                tilt = 0
                if drop > 120 || abs(impact) > 480 || totalDragDist > 450 {
                    landCrash(impactVY: impact, dropHeight: drop)
                } else if impact < -250 {
                    vy = -impact * 0.25
                    pos.y = ground + 0.5
                } else {
                    landOnFeet()
                }
            }

        case .crashed:
            crashTimer += dt
            pose.crashed = true
            pose.starPhase = crashTimer * 4.2
            if impactTime >= 0 {
                impactTime += dt
                vy -= gravity * dt
                pos.y += vy * dt
                if pos.y <= ground {
                    pos.y = ground
                    if vy < -60 { vy = -vy * 0.3 } else { vy = 0 }
                }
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
                pose.crashed = true
                pose.starPhase = (2.4 + recoverTime) * 4.2
                sy = 0.94
            } else {
                let h = sin((recoverTime - 0.12) / (dur - 0.12) * .pi)
                bob = max(0, h) * size * 0.12
                sy = 1 + 0.04 * h
            }
            if u >= 1 {
                totalDragDist = 0
                if paused { enterIdle() } else { enterWalking() }
            }
        }

        pos.x = max(vf.minX - size * 0.05, min(pos.x, vf.maxX - size * 0.95))

        pet.pose = pose
        pet.bob = bob
        pet.tilt = tilt
        pet.squashX = sx
        pet.squashY = sy
        pet.shakeX = shake
        panel.setFrameOrigin(pos)
        pet.needsDisplay = true
    }

    // MARK: clicks (zero-hop preserved)

    func handleSingleClick() {
        Log.write("single click -> open Grok Bot main chat via grokbot:// (no hop), state=\(state) y=\(Int(pos.y))")
        GrokBot.openMainChat()
    }

    func dropCrash() {
        if state == .dragging { return }
        Log.write("menu Drop / Crash")
        totalDragDist = 0
        let vf = screenFrame()
        pos.y = max(pos.y, vf.minY) + 1
        startFall(vx: 0, vy: 520)
        dropStartY = pos.y + 400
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
            let img = loadImage("part_head")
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
        if paused { enterIdle() } else { enterWalking() }
    }

    @objc func menuQuit() {
        Log.write("quit")
        NSApp.terminate(nil)
    }

    func menuWillOpen(_ menu: NSMenu) {
        if let i = menu.item(withTitle: "Walk / Pause") {
            i.state = paused ? .on : .off
        }
    }
}

// MARK: - Entry point

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
