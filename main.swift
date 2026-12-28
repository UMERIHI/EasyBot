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

enum PetState { case walking, idle, checking, alert, shooting, dragging, falling, crashed, recovering }

enum CheckKind { case edge, random }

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

    // v6: rifle recoil kick (rig units backward, opposite facing)
    var gunRecoilBack: CGFloat = 0

    // v6: cursor tracking eyes (alpha 0 = normal grumpy eyes)
    var eyeTrack: CGFloat = 0
    var pupilX: CGFloat = 0       // local (unmirrored) look direction, -1...1, +x = facing direction
    var pupilY: CGFloat = 0       // +y = up

    // v6: muzzle flash intensity 0...1
    var muzzleFlash: CGFloat = 0
}

// MARK: - Shot particles (view coordinates, points, Y-up)

struct TracerFX { var x: CGFloat; var y: CGFloat; var vx: CGFloat; var vy: CGFloat; var angle: CGFloat; var length: CGFloat; var life: CGFloat; var maxLife: CGFloat }
struct ShellFX { var x: CGFloat; var y: CGFloat; var vx: CGFloat; var vy: CGFloat; var rot: CGFloat; var vr: CGFloat; var life: CGFloat }
struct SmokeFX { var x: CGFloat; var y: CGFloat; var vx: CGFloat; var vy: CGFloat; var r: CGFloat; var life: CGFloat; var maxLife: CGFloat }

struct ShotEffects {
    var tracers: [TracerFX] = []
    var shells: [ShellFX] = []
    var smoke: [SmokeFX] = []
    var isEmpty: Bool { tracers.isEmpty && shells.isEmpty && smoke.isEmpty }

    mutating func step(_ dt: CGFloat) {
        for i in tracers.indices {
            tracers[i].x += tracers[i].vx * dt
            tracers[i].y += tracers[i].vy * dt
            tracers[i].life -= dt
        }
        tracers.removeAll { $0.life <= 0 }
        for i in shells.indices {
            shells[i].vy -= 900 * dt
            shells[i].x += shells[i].vx * dt
            shells[i].y += shells[i].vy * dt
            shells[i].rot += shells[i].vr * dt
            shells[i].life -= dt
        }
        shells.removeAll { $0.life <= 0 }
        for i in smoke.indices {
            smoke[i].x += smoke[i].vx * dt
            smoke[i].y += smoke[i].vy * dt
            smoke[i].r += 5.5 * dt
            smoke[i].life -= dt
        }
        smoke.removeAll { $0.life <= 0 }
    }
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
    /// Character square side in points (window is wider/taller than this for effect padding).
    var rigSide: CGFloat = 140
    var padX: CGFloat = 0
    var effects = ShotEffects()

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
    /// Only Ghost's body square is clickable; transparent effect padding passes clicks through.
    var bodyRect: NSRect {
        NSRect(x: padX, y: 0, width: rigSide, height: rigSide + headroom)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bodyRect.contains(local) ? self : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .high

        let side = rigSide
        let scale = side / PetView.rigCanvas
        let cxMid = padX + side / 2

        ctx.saveGState()
        ctx.translateBy(x: cxMid + shakeX, y: bob)
        ctx.rotate(by: tilt)
        ctx.scaleBy(x: (facingLeft ? -1 : 1) * squashX, y: squashY)
        ctx.translateBy(x: -cxMid, y: 0)

        if pose.crashed {
            if let crashImg = parts[.crash] {
                let rect = NSRect(x: padX, y: 0, width: side, height: side)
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
            CGPoint(x: padX + cx * scale, y: (PetView.groundY - cy) * scale + groundOffsetPt)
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

        // 5b. Cursor-tracking googly eyes, drawn over the skull mask's two eye sockets
        if pose.eyeTrack > 0.01 && !pose.blinking {
            drawTrackingEyes(in: ctx, headCX: hd.0, headCY: hd.1 - pose.headBob, headTilt: pose.headTiltDeg, toCG: toCG, scale: scale)
        }

        // 6. Front arm + rifle (recoil kicks it backward, opposite the facing direction)
        let fa = childPos(-56, -67)
        let gunCX = fa.0 - pose.gunRecoilBack
        let gunCY = fa.1
        drawPart(.armGun, cx: gunCX, cy: gunCY, angleDeg: pose.frontArmDeg)

        // 7. Muzzle flash at the calibrated barrel tip
        let muz = PetView.muzzleRig(gunCX: gunCX, gunCY: gunCY, armDeg: pose.frontArmDeg)
        if pose.muzzleFlash > 0.01 {
            drawMuzzleFlash(in: ctx, at: toCG(muz.x, muz.y), dir: muz.dir, scale: scale, intensity: pose.muzzleFlash)
        }

        ctx.restoreGState()

        // 8. Shell casings, tracers and smoke live in unmirrored view coordinates
        drawShotEffects(in: ctx)
    }

    // MARK: v6 calibration (measured from part_head.png 272x406 and part_arm_gun.png 122x314)

    /// Eye sockets in part_head.png pixels (image y-down): center x, y, width, height.
    static let eyeSockets: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (105.0, 156.0, 49.0, 25.0),
        (174.5, 151.5, 40.0, 22.0),
    ]
    static let headImageCenter: (CGFloat, CGFloat) = (136.0, 203.0)
    /// Barrel tip in part_arm_gun.png pixels, and image center (pivot).
    static let muzzlePixel: (CGFloat, CGFloat) = (108.5, 308.0)
    static let gunImageCenter: (CGFloat, CGFloat) = (61.0, 157.0)
    /// Barrel axis points down, tilted 21.4 deg toward +x.
    static let barrelTiltDeg: CGFloat = 21.4

    /// Rotate a Y-down rig vector by a visual CCW angle (matches part rotation sign).
    static func rotDown(_ x: CGFloat, _ y: CGFloat, _ deg: CGFloat) -> (CGFloat, CGFloat) {
        let a = deg * .pi / 180
        return (x * cos(a) + y * sin(a), -x * sin(a) + y * cos(a))
    }

    /// Muzzle position in rig space (Y-down) and barrel direction (Y-down unit vector).
    static func muzzleRig(gunCX: CGFloat, gunCY: CGFloat, armDeg: CGFloat) -> (x: CGFloat, y: CGFloat, dir: (CGFloat, CGFloat)) {
        let ox = muzzlePixel.0 - gunImageCenter.0
        let oy = muzzlePixel.1 - gunImageCenter.1
        let r = rotDown(ox, oy, armDeg)
        let t = barrelTiltDeg * .pi / 180
        let d = rotDown(sin(t), cos(t), armDeg)
        return (gunCX + r.0, gunCY + r.1, d)
    }

    /// Arm angle that points the barrel at `pitch` degrees above horizontal (forward).
    static func armAngle(forPitch pitch: CGFloat) -> CGFloat {
        pitch + 90 - barrelTiltDeg
    }

    private func drawTrackingEyes(in ctx: CGContext, headCX: CGFloat, headCY: CGFloat, headTilt: CGFloat,
                                  toCG: (CGFloat, CGFloat) -> CGPoint, scale: CGFloat) {
        let alpha = max(0, min(1, pose.eyeTrack))
        for (ex, ey, ew, eh) in PetView.eyeSockets {
            let off = PetView.rotDown(ex - PetView.headImageCenter.0, ey - PetView.headImageCenter.1, headTilt)
            let c = toCG(headCX + off.0, headCY + off.1)
            ctx.saveGState()
            ctx.translateBy(x: c.x, y: c.y)
            ctx.rotate(by: headTilt * .pi / 180)
            let w = ew * scale, h = eh * scale
            let socket = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
            ctx.setFillColor(NSColor(calibratedRed: 0.98, green: 0.98, blue: 0.97, alpha: alpha).cgColor)
            ctx.fillEllipse(in: socket)
            ctx.setStrokeColor(NSColor(calibratedWhite: 0.08, alpha: alpha).cgColor)
            ctx.setLineWidth(max(0.8, 3.0 * scale))
            ctx.strokeEllipse(in: socket.insetBy(dx: 0.4, dy: 0.4))

            let pr = h * 0.31
            let maxX = max(0, w / 2 - pr - 1.2 * scale)
            let maxY = max(0, h / 2 - pr - 1.0 * scale)
            let px = pose.pupilX * maxX
            let py = pose.pupilY * maxY
            ctx.setFillColor(NSColor(calibratedRed: 0.36, green: 0.23, blue: 0.13, alpha: alpha).cgColor)
            ctx.fillEllipse(in: CGRect(x: px - pr, y: py - pr, width: pr * 2, height: pr * 2))
            let hr = pr * 0.32
            ctx.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.92 * alpha).cgColor)
            ctx.fillEllipse(in: CGRect(x: px - pr * 0.4 - hr, y: py + pr * 0.4 - hr, width: hr * 2, height: hr * 2))
            ctx.restoreGState()
        }
    }

    private func drawMuzzleFlash(in ctx: CGContext, at p: CGPoint, dir: (CGFloat, CGFloat), scale: CGFloat, intensity: CGFloat) {
        // dir is Y-down; convert to Y-up view direction
        let dx = dir.0, dy = -dir.1
        let px = -dy, py = dx
        let k = scale * 2.2 * (0.8 + 0.2 * intensity)
        ctx.saveGState()
        func star(len: CGFloat, wid: CGFloat, back: CGFloat, color: NSColor) {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: p.x + px * wid * 0.5, y: p.y + py * wid * 0.5))
            path.addLine(to: CGPoint(x: p.x + dx * len, y: p.y + dy * len))
            path.addLine(to: CGPoint(x: p.x - px * wid * 0.5, y: p.y - py * wid * 0.5))
            path.addLine(to: CGPoint(x: p.x - dx * back, y: p.y - dy * back))
            // side spikes for a starburst
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()
        }
        // side spikes
        for s: CGFloat in [-1, 1] {
            let spike = CGMutablePath()
            let base = CGPoint(x: p.x + dx * 3 * k, y: p.y + dy * 3 * k)
            spike.move(to: CGPoint(x: base.x + dx * 3 * k, y: base.y + dy * 3 * k))
            spike.addLine(to: CGPoint(x: base.x + px * s * 13 * k, y: base.y + py * s * 13 * k))
            spike.addLine(to: CGPoint(x: base.x - dx * 3 * k, y: base.y - dy * 3 * k))
            spike.closeSubpath()
            ctx.addPath(spike)
            ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.18, alpha: 0.95).cgColor)
            ctx.fillPath()
        }
        star(len: 24 * k, wid: 11 * k, back: 5 * k, color: NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.12, alpha: 0.95))
        star(len: 17 * k, wid: 6 * k, back: 3 * k, color: NSColor(calibratedRed: 1.0, green: 0.95, blue: 0.62, alpha: 1))
        let r = 6.5 * k
        ctx.setFillColor(NSColor(calibratedRed: 1, green: 0.99, blue: 0.88, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        ctx.restoreGState()
    }

    private func drawShotEffects(in ctx: CGContext) {
        for t in effects.tracers {
            let a = max(0, min(1, t.life / t.maxLife))
            let tail = CGPoint(x: t.x - cos(t.angle) * t.length, y: t.y - sin(t.angle) * t.length)
            let head = CGPoint(x: t.x, y: t.y)
            ctx.saveGState()
            ctx.setLineCap(.round)
            ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: 0.7, blue: 0.2, alpha: 0.55 * a).cgColor)
            ctx.setLineWidth(4.2)
            ctx.move(to: tail); ctx.addLine(to: head); ctx.strokePath()
            ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: 0.97, blue: 0.75, alpha: 0.95 * a).cgColor)
            ctx.setLineWidth(1.8)
            ctx.move(to: tail); ctx.addLine(to: head); ctx.strokePath()
            ctx.restoreGState()
        }
        for s in effects.shells {
            let a = max(0, min(1, s.life / 0.25))
            ctx.saveGState()
            ctx.translateBy(x: s.x, y: s.y)
            ctx.rotate(by: s.rot)
            let r = CGRect(x: -1.6, y: -3.4, width: 3.2, height: 6.8)
            ctx.setFillColor(NSColor(calibratedRed: 0.95, green: 0.78, blue: 0.28, alpha: a).cgColor)
            ctx.fill(r)
            ctx.setStrokeColor(NSColor(calibratedRed: 0.45, green: 0.32, blue: 0.08, alpha: a).cgColor)
            ctx.setLineWidth(0.7)
            ctx.stroke(r)
            ctx.restoreGState()
        }
        for p in effects.smoke {
            let a = max(0, min(1, p.life / p.maxLife)) * 0.55
            ctx.setFillColor(NSColor(calibratedWhite: 0.82, alpha: a).cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - p.r, y: p.y - p.r, width: p.r * 2, height: p.r * 2))
        }
    }

    private func drawOrbitingStars(in ctx: CGContext, side: CGFloat, phase: CGFloat) {
        // Head in ghost_crash.png sits around (0.64 * side, 0.44 * side) in Y-up coordinates
        let centerX = padX + side * 0.65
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
            onDragMoved?(NSPoint(x: dx, y: dy))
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
    var dragAnchor: NSPoint = .zero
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
        Log.write("GhostBot v6 launched (stop-check-turn patrol, cursor tracking eyes & aim, shoot bursts)")
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        pos = NSPoint(x: vf.maxX - size - 8, y: vf.minY)

        panel = NSPanel(contentRect: NSRect(origin: NSPoint(x: pos.x - padX, y: pos.y), size: NSSize(width: size + padX * 2, height: size + headroom + padTop)),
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

        pet = PetView(frame: NSRect(x: 0, y: 0, width: size + padX * 2, height: size + headroom + padTop))
        pet.headroom = headroom
        pet.rigSide = size
        pet.padX = padX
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


    // MARK: v6 behavior variables

    let padX: CGFloat = 120
    let padTop: CGFloat = 70

    var legSwingBlend: CGFloat = 0
    var walkClockActive = false

    // stop / check / turn
    var checkKind: CheckKind = .edge
    var checkDur: CGFloat = 1.6
    var turnedInCheck = false
    var randomPauseIn: CGFloat = 10
    var patrolClock: CGFloat = 0
    var wantRandomPause = false
    var settleTime: CGFloat = 0

    // cursor proximity
    var cursorDist: CGFloat = 9999
    var cursorDX: CGFloat = 0
    var cursorDY: CGFloat = 0
    var cursorAwayTime: CGFloat = 0
    var aimBlend: CGFloat = 0
    var aimPitch: CGFloat = 0
    var eyeBlend: CGFloat = 0
    var pupilX: CGFloat = 0
    var pupilY: CGFloat = 0

    // shooting
    var nextShotIn: CGFloat = 20
    var shotClock: CGFloat = 0
    var fireRequested = false
    var shootT: CGFloat = 0
    var shootPitch: CGFloat = 0
    var shotsFired = 0
    var shotPendingSpawn = false
    var flashLeft: CGFloat = 0
    var recoil: CGFloat = 0
    var recoilVel: CGFloat = 0
    var smokeEmitClock: CGFloat = 0
    var resumeAfterShotPaused = false

    func approach(_ v: CGFloat, _ target: CGFloat, _ dt: CGFloat, tau: CGFloat) -> CGFloat {
        v + (target - v) * (1 - exp(-dt / max(tau, 0.001)))
    }

    func placePanel() {
        panel.setFrameOrigin(NSPoint(x: pos.x - padX, y: pos.y))
    }

    var onGroundBehavior: Bool {
        switch state {
        case .walking, .idle, .checking, .alert, .shooting: return true
        default: return false
        }
    }

    func beginCheck(_ kind: CheckKind) {
        state = .checking
        stateTime = 0
        checkKind = kind
        checkDur = CGFloat.random(in: 1.2...2.2)
        turnedInCheck = false
        currentSpeed = 0
        settleTime = 0
        wantRandomPause = false
        Log.write("check start kind=\(kind) dur=\(String(format: "%.2f", checkDur)) x=\(Int(pos.x)) facingLeft=\(pet.facingLeft)")
    }

    func beginShooting() {
        state = .shooting
        stateTime = 0
        shootT = 0
        shotsFired = 0
        shootPitch = CGFloat.random(in: -25...35)
        fireRequested = false
        currentSpeed = 0
        resumeAfterShotPaused = paused
        Log.write("fire burst start pitch=\(Int(shootPitch)) facingLeft=\(pet.facingLeft)")
    }

    func resumePatrol() {
        if paused { enterIdle() } else { enterWalking() }
    }

    /// Head center in global screen coordinates.
    func headScreenPoint() -> NSPoint {
        let scale = size / PetView.rigCanvas
        // head pivot ~ cy 238 in rig space (neutral), ground line 2pt above window bottom
        let y = pos.y + (PetView.groundY - 238) * scale + 2
        return NSPoint(x: pos.x + size * 0.5, y: y)
    }

    /// Muzzle in view coordinates plus barrel direction angle (screen radians, Y-up).
    func muzzleInView(pose: RigPose) -> (p: CGPoint, angle: CGFloat) {
        let scale = size / PetView.rigCanvas
        let hipY = (PetView.groundY - PetView.legLen) + pose.hipDrop - pose.idleBreathY
        let tx: CGFloat = 258.0
        let ty: CGFloat = hipY - 17.0
        let rad = -pose.torsoLeanDeg * .pi / 180
        let dx: CGFloat = -56, dy: CGFloat = -67
        let gx = tx + dx * cos(rad) - dy * sin(rad) - pose.gunRecoilBack
        let gy = ty + dx * sin(rad) + dy * cos(rad)
        let m = PetView.muzzleRig(gunCX: gx, gunCY: gy, armDeg: pose.frontArmDeg)
        var vx = padX + m.x * scale
        let vy = (PetView.groundY - m.y) * scale + 2.0 + pet.bob
        var dirX = m.dir.0
        let dirY = -m.dir.1
        if pet.facingLeft {
            vx = padX + size - (vx - padX)
            dirX = -dirX
        }
        return (CGPoint(x: vx, y: vy), atan2(dirY, dirX))
    }

    func spawnShot(pose: RigPose) {
        let m = muzzleInView(pose: pose)
        let a = m.angle
        let fx = cos(a), fy = sin(a)
        pet.effects.tracers.append(TracerFX(x: m.p.x + fx * 70, y: m.p.y + fy * 70, vx: fx * 1500, vy: fy * 1500,
                                           angle: a, length: 64, life: 0.11, maxLife: 0.11))
        let back: CGFloat = pet.facingLeft ? 1 : -1
        for _ in 0..<1 {
            pet.effects.shells.append(ShellFX(x: m.p.x - fx * 34, y: m.p.y - fy * 34 + 6,
                                              vx: back * CGFloat.random(in: 55...95),
                                              vy: CGFloat.random(in: 150...210),
                                              rot: CGFloat.random(in: 0...6), vr: CGFloat.random(in: 14...24),
                                              life: 0.85))
        }
        flashLeft = 2.0 / 30.0 + 0.001
        recoil = 1
        recoilVel = 0
        Log.write("shot \(shotsFired) muzzle=(\(Int(m.p.x)),\(Int(m.p.y))) angle=\(Int(a * 180 / .pi))")
    }

    func updateClickThrough() {
        let m = NSEvent.mouseLocation
        let f = panel.frame
        let local = NSPoint(x: m.x - f.minX, y: m.y - f.minY)
        let over = pet.bodyRect.insetBy(dx: -2, dy: -2).contains(local)
        let held = NSEvent.pressedMouseButtons != 0
        let ignore = !(over || held || buttonHeld || state == .dragging)
        if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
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
        dragAnchor = pos
        lastDragTime = ProcessInfo.processInfo.systemUptime
        dragVX = 0
        dragVY = 0
        totalDragDist = 0
        vx = 0
        vy = 0
    }

    /// `d` is the cursor delta from the mouse-down point; pos is Ghost's character origin.
    func moveDrag(to d: NSPoint) {
        if slipped { return }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = CGFloat(max(now - lastDragTime, 0.001))
        let p = NSPoint(x: dragAnchor.x + d.x, y: dragAnchor.y + d.y)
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
        placePanel()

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

        // Cursor proximity (global mouse location needs no Accessibility permission)
        let mouse = NSEvent.mouseLocation
        let hp = headScreenPoint()
        cursorDX = mouse.x - hp.x
        cursorDY = mouse.y - hp.y
        cursorDist = hypot(cursorDX, cursorDY)

        if !pet.effects.isEmpty { pet.effects.step(dt) }

        switch state {
        case .walking, .idle, .checking, .alert, .shooting:
            pos.y += (ground - pos.y) * min(1, dt * 8)
            let dir: CGFloat = pet.facingLeft ? -1 : 1
            var remaining = pet.facingLeft ? (pos.x - leftEdge) : (rightEdge - pos.x)

            // ---- transitions into shooting / alert ----
            if fireRequested && state != .shooting {
                beginShooting()
            }

            let cursorNear = cursorDist < 260
            if state != .shooting {
                if cursorNear {
                    if state != .alert {
                        Log.write("cursor near dist=\(Int(cursorDist)) -> alert")
                        state = .alert
                        stateTime = 0
                        cursorAwayTime = 0
                    }
                } else if state == .alert {
                    if cursorDist > 300 { cursorAwayTime += dt } else { cursorAwayTime = 0 }
                    if cursorAwayTime > 0.6 {
                        Log.write("cursor left -> resume patrol")
                        cursorAwayTime = 0
                        resumePatrol()
                    }
                }
            }

            // ---- movement ----
            var moving = false
            switch state {
            case .walking:
                if paused { enterIdle(); break }
                patrolClock += dt
                if patrolClock >= randomPauseIn && remaining > 90 {
                    wantRandomPause = true
                }
                // occasional random mid-patrol pause: decelerate smoothly to a full stop
                if wantRandomPause {
                    currentSpeed = max(0, currentSpeed - 240 * dt)
                } else {
                    var target = walkSpeed
                    let brakeZone: CGFloat = 48
                    if remaining < brakeZone {
                        // decelerate to exactly 0 at the edge (no 15% crawl / glide)
                        target = walkSpeed * max(0, remaining / brakeZone)
                    }
                    if currentSpeed < target {
                        currentSpeed = min(target, currentSpeed + walkAccel * dt)
                    } else {
                        currentSpeed = max(target, currentSpeed - max(walkDecel, 220) * dt)
                    }
                }
                var stepDist = min(currentSpeed * dt, max(0, remaining))
                if currentSpeed < 0.5 { stepDist = 0 }
                pos.x += dir * stepDist
                pos.y = ground
                walkPhase += stepDist / strideLength
                if walkPhase > 2.0 * .pi { walkPhase -= 2.0 * .pi }
                moving = stepDist > 0.001

                remaining = pet.facingLeft ? (pos.x - leftEdge) : (rightEdge - pos.x)
                let atEdge = remaining <= 0.75 || (remaining < 4 && currentSpeed < 5)
                if atEdge {
                    if pet.facingLeft { pos.x = max(pos.x, leftEdge) } else { pos.x = min(pos.x, rightEdge) }
                    // if dropped outside the patrol bounds, clamp onto the edge
                    if pet.facingLeft && pos.x < leftEdge { pos.x = leftEdge }
                    if !pet.facingLeft && pos.x > rightEdge { pos.x = rightEdge }
                    beginCheck(.edge)
                } else if wantRandomPause && currentSpeed <= 0.5 {
                    currentSpeed = 0
                    beginCheck(.random)
                }

            case .checking:
                currentSpeed = 0
                pos.y = ground
                if stateTime >= checkDur {
                    Log.write("check done -> walk facingLeft=\(pet.facingLeft)")
                    patrolClock = 0
                    randomPauseIn = CGFloat.random(in: 8...15)
                    resumePatrol()
                } else if checkKind == .edge && !turnedInCheck && stateTime >= checkDur - 0.25 {
                    pet.facingLeft.toggle()
                    turnedInCheck = true
                    Log.write("edge turn -> facingLeft=\(pet.facingLeft)")
                }

            case .alert:
                // smoothly stop walking, face the cursor
                currentSpeed = max(0, currentSpeed - 260 * dt)
                let stepDist = currentSpeed * dt
                if stepDist > 0.001 {
                    let r = max(0, remaining)
                    let sd = min(stepDist, r)
                    pos.x += dir * sd
                    walkPhase += sd / strideLength
                    moving = sd > 0.001
                }
                if abs(cursorDX) > 12 {
                    let wantLeft = cursorDX < 0
                    if pet.facingLeft != wantLeft {
                        pet.facingLeft = wantLeft
                        Log.write("alert turn facingLeft=\(wantLeft)")
                    }
                }

            case .shooting:
                currentSpeed = max(0, currentSpeed - 280 * dt)
                let stepDist = currentSpeed * dt
                if stepDist > 0.001 {
                    let sd = min(stepDist, max(0, remaining))
                    pos.x += dir * sd
                    walkPhase += sd / strideLength
                    moving = sd > 0.001
                }
                shootT += dt
                // timeline: settle/raise 0.32s, 3 shots 0.16s apart, hold 0.45s, lower 0.3s
                let firstShot: CGFloat = 0.34
                if shotsFired < 3 && shootT >= firstShot + CGFloat(shotsFired) * 0.16 {
                    shotsFired += 1
                    shotPendingSpawn = true
                }
                let holdEnd = firstShot + 0.32 + 0.45
                if shootT >= holdEnd + 0.30 {
                    Log.write("fire burst done")
                    shotClock = 0
                    nextShotIn = CGFloat.random(in: 16...30)
                    if resumeAfterShotPaused || paused { enterIdle() } else { enterWalking() }
                }

            case .idle:
                currentSpeed = 0
                if !paused { enterWalking() }

            default:
                break
            }

            // keep inside patrol bounds (never clamped into a stuck loop: edges trigger a check + turn)
            if pos.x < leftEdge - 0.5 && pet.facingLeft && state == .walking { pos.x = leftEdge }
            if pos.x > rightEdge + 0.5 && !pet.facingLeft && state == .walking { pos.x = rightEdge }

            // ---- leg swing blend: legs always settle into a crisp neutral stance ----
            let blendTarget: CGFloat = (state == .walking && moving) ? max(0.0, min(1.0, currentSpeed / walkSpeed)) : 0
            legSwingBlend = approach(legSwingBlend, blendTarget, dt, tau: 0.085)
            if state != .walking && currentSpeed <= 0.5 && legSwingBlend < 0.03 { legSwingBlend = 0 }
            if legSwingBlend < 0.015 && blendTarget == 0 { legSwingBlend = 0 }
            let b = legSwingBlend

            let speedAmp = b
            let maxLegDeg: CGFloat = 29.0 * speedAmp
            pose.frontLegDeg = sin(walkPhase) * maxLegDeg
            pose.backLegDeg = sin(walkPhase + .pi) * maxLegDeg
            pose.frontLegLift = max(0, cos(walkPhase)) * 14.0 * speedAmp
            pose.backLegLift = max(0, cos(walkPhase + .pi)) * 14.0 * speedAmp
            let frontReach = cos(pose.frontLegDeg * .pi / 180.0) * PetView.legLen - pose.frontLegLift
            let backReach = cos(pose.backLegDeg * .pi / 180.0) * PetView.legLen - pose.backLegLift
            pose.hipDrop = max(0, PetView.legLen - max(frontReach, backReach))

            pose.torsoLeanDeg = -3.2 * speedAmp
            let hCos = cos(walkPhase - 0.35)
            let walkHeadBob = (hCos * hCos) * 4.0 * speedAmp
            let walkHeadTilt = pose.torsoLeanDeg * 0.55 + sin(walkPhase * 2.0 - 0.4) * 2.0 * speedAmp
            let walkFrontArm = sin(walkPhase + .pi) * 12.0 * speedAmp
            let walkBackArm = sin(walkPhase) * 18.0 * speedAmp

            // idle breathing fades in as the legs settle
            let still = 1 - b
            let br = sin(breathPhase * 2.2)
            pose.idleBreathY = (br * 0.5 + 0.5) * 5.2 * still
            pose.headBob = walkHeadBob + (sin(breathPhase * 2.2 - 0.4) * 0.5 + 0.5) * 2.0 * still
            pose.headTiltDeg = walkHeadTilt
            pose.frontArmDeg = walkFrontArm + br * 1.6 * still
            pose.backArmDeg = walkBackArm - br * 2.0 * still

            // ---- checking: cute look left / right head tilt ----
            if state == .checking {
                let u = min(1, stateTime / max(0.3, checkDur - 0.25))
                // two glances: one way, then the other
                let glance = sin(u * 2.0 * .pi)
                pose.headTiltDeg += glance * 9.0
            }

            // ---- alert: face cursor, aim rifle, tracking eyes ----
            let forwardDX = pet.facingLeft ? -cursorDX : cursorDX
            var targetPitch = atan2(cursorDY, max(abs(forwardDX), 1)) * 180 / .pi
            if forwardDX < 0 { targetPitch = cursorDY > 0 ? 45 : -35 }
            targetPitch = max(-35, min(45, targetPitch))

            var aimTarget: CGFloat = 0
            var eyeTarget: CGFloat = 0
            var pitchTarget = aimPitch
            if state == .alert {
                aimTarget = 1
                eyeTarget = 1
                pitchTarget = targetPitch
            } else if state == .shooting {
                let firstShot: CGFloat = 0.34
                let holdEnd = firstShot + 0.32 + 0.45
                if shootT < holdEnd {
                    aimTarget = 1
                } else {
                    aimTarget = 0
                }
                pitchTarget = shootPitch
                // raise starts after a brief settle
                if shootT < 0.12 { aimTarget = 0 }
            }
            aimBlend = approach(aimBlend, aimTarget, dt, tau: 0.09)
            if abs(aimBlend - aimTarget) < 0.01 { aimBlend = aimTarget }
            aimPitch = approach(aimPitch, pitchTarget, dt, tau: 0.08)
            eyeBlend = approach(eyeBlend, eyeTarget, dt, tau: 0.10)
            if eyeTarget == 0 && eyeBlend < 0.02 { eyeBlend = 0 }

            // recoil spring
            recoilVel += (-recoil * 260 - recoilVel * 16) * dt
            recoil += recoilVel * dt
            if recoil < 0 { recoil = 0; recoilVel = 0 }

            if aimBlend > 0.001 {
                let aimArm = PetView.armAngle(forPitch: aimPitch) - 12 * recoil
                pose.frontArmDeg = pose.frontArmDeg * (1 - aimBlend) + aimArm * aimBlend
                pose.gunRecoilBack = 4 * recoil * aimBlend
                let aimHead = -aimPitch * 0.14
                pose.headTiltDeg = pose.headTiltDeg * (1 - aimBlend) + aimHead * aimBlend
                // alert stance: tiny attentive lean back
                if state == .alert { pose.torsoLeanDeg += 1.5 * aimBlend }
            }

            // pupils look toward the cursor (local coords: +x = facing direction)
            let llen = max(hypot(forwardDX, cursorDY), 0.001)
            let ptx = forwardDX / llen
            let pty = cursorDY / llen
            pupilX = approach(pupilX, ptx, dt, tau: 0.07)
            pupilY = approach(pupilY, pty, dt, tau: 0.07)
            pose.eyeTrack = eyeBlend
            pose.pupilX = pupilX
            pose.pupilY = pupilY

            if flashLeft > 0 {
                pose.muzzleFlash = 1
                flashLeft -= dt
            }

            // random shot scheduling while patrolling
            if state == .walking && !paused && !wantRandomPause {
                shotClock += dt
                if shotClock >= nextShotIn && remaining > 80 && cursorDist > 320 {
                    beginShooting()
                }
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

        if shotPendingSpawn {
            shotPendingSpawn = false
            spawnShot(pose: pose)
            pose.muzzleFlash = 1
            recoil = 1
            pose.gunRecoilBack = 4 * aimBlend
            let aimArm = PetView.armAngle(forPitch: aimPitch) - 12 * recoil
            pose.frontArmDeg = pose.frontArmDeg * (1 - aimBlend) + aimArm * aimBlend
        }

        // cartoon smoke wisp from the barrel during the post-burst hold
        if state == .shooting && shotsFired >= 3 {
            let holdEnd = 0.34 + 0.32 + 0.45
            if shootT < holdEnd + 0.1 {
                smokeEmitClock += dt
                if smokeEmitClock >= 0.07 {
                    smokeEmitClock = 0
                    let m = muzzleInView(pose: pose)
                    let fx = cos(m.angle), fy = sin(m.angle)
                    pet.effects.smoke.append(SmokeFX(x: m.p.x + fx * 4, y: m.p.y + fy * 4,
                                                     vx: fx * 8 + CGFloat.random(in: -4...4), vy: 22 + CGFloat.random(in: 0...8),
                                                     r: 2.2, life: 0.7, maxLife: 0.7))
                }
            }
        }

        // leaving ground behaviors (drag / fall / crash) clears aim & tracking smoothly enough
        if !onGroundBehavior {
            aimBlend = 0
            eyeBlend = 0
            fireRequested = false
            shotPendingSpawn = false
            flashLeft = 0
        }

        pet.pose = pose
        pet.effects = pet.effects
        pet.bob = bob
        pet.tilt = tilt
        pet.squashX = sx
        pet.squashY = sy
        pet.shakeX = shake
        placePanel()
        pet.needsDisplay = true
        updateClickThrough()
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
        m.addItem(item("Fire Burst", #selector(menuFireBurst)))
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

    @objc func menuFireBurst() {
        Log.write("menu Fire Burst state=\(state)")
        switch state {
        case .dragging, .falling, .crashed, .recovering, .shooting: return
        default: fireRequested = true
        }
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
