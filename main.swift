import Cocoa
import SwiftUI
import UniformTypeIdentifiers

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

    /// v7: signed horizontal scale while a smooth turn is animating (nil = use facingLeft).
    var turnScaleX: CGFloat? = nil
    /// v7: measured visual bbox midpoint of the assembled neutral rig (rig x 124...347 -> 235.5).
    /// Mirroring around this axis keeps the silhouette fixed in place: zero sideways jump on flip.
    static let visualCenterRigX: CGFloat = 238.0
    /// v10 standing stance hip offsets (rig units, +x = facing direction) for crisp separated chibi boots
    static let backLegDX: CGFloat = -20
    static let frontLegDX: CGFloat = 20
    /// v10 subtle stealth pulse glow (0..1) when hiding Vault apps on double-click
    var stealthPulse: CGFloat = 0
    /// v7: crash sprite bbox midpoint (rig x 54...487 -> 270.5).
    static let crashCenterRigX: CGFloat = 270.5

    /// View-space x of the mirror axis for the standing rig.
    var visualPivotX: CGFloat { padX + PetView.visualCenterRigX * (rigSide / PetView.rigCanvas) }

    /// v9: imported PNG character (nil = rigged chibi Ghost).
    var customImage: NSImage? = nil
    /// v9: walk cycle phase, used for the cute hop of imported PNG buddies.
    var customPhase: CGFloat = 0
    /// v9: Drag & Crash Physics toggle.
    var dragEnabled = true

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
        // v7: mirror around the character's true visual center (not the 512-canvas center)
        let pivotRig = pose.crashed ? PetView.crashCenterRigX : PetView.visualCenterRigX
        let cxMid = padX + pivotRig * scale
        let faceSign: CGFloat = turnScaleX ?? (facingLeft ? -1 : 1)

        ctx.saveGState()
        ctx.translateBy(x: cxMid + shakeX, y: bob)
        ctx.rotate(by: tilt)
        ctx.scaleBy(x: faceSign * squashX, y: squashY)
        ctx.translateBy(x: -cxMid, y: 0)

        if let custom = customImage {
            drawCustomBuddy(custom, in: ctx, side: side)
            if pose.crashed { drawOrbitingStars(in: ctx, side: side, phase: pose.starPhase) }
            ctx.restoreGState()
            return
        }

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
        // v9: balanced standing stance. Back boot sits slightly behind (-x), front boot cleanly
        // in front (+x); the old (+8, -8) stacked the boots almost on top of each other.
        let bl = childPos(PetView.backLegDX, 17)
        drawPart(.legBack, cx: bl.0, cy: bl.1 - pose.backLegLift, angleDeg: pose.backLegDeg)

        // 3. Front leg
        let fl = childPos(PetView.frontLegDX, 17)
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

        // 7b. v10 subtle stealth ring pulse on double-click vault hide
        if stealthPulse > 0.01 {
            let p = 1.0 - stealthPulse
            let ringR = side * (0.28 + p * 0.24)
            let ringC = toCG(PetView.visualCenterRigX, 275)
            ctx.saveGState()
            ctx.setStrokeColor(NSColor(calibratedRed: 0.42, green: 0.72, blue: 1.0, alpha: stealthPulse * 0.75).cgColor)
            ctx.setLineWidth(max(1.5, 3.0 * stealthPulse))
            ctx.strokeEllipse(in: CGRect(x: ringC.x - ringR, y: ringC.y - ringR, width: ringR * 2, height: ringR * 2))
            ctx.restoreGState()
        }

        ctx.restoreGState()

        // 8. v7: tracers, shells, smoke and impacts are drawn on the full-screen click-through overlay
    }

    /// v9: draws an imported transparent PNG as a cute bouncing desktop buddy.
    private func drawCustomBuddy(_ img: NSImage, in ctx: CGContext, side: CGFloat) {
        let iw = max(img.size.width, 1), ih = max(img.size.height, 1)
        let box = side * 0.92
        let k = min(box / iw, box / ih)
        let w = iw * k, h = ih * k
        let hop: CGFloat = pose.crashed ? 0 : abs(sin(customPhase)) * side * 0.045
        let breathe: CGFloat = pose.crashed ? 0 : (sin(customPhase * 0.5) * 0.5 + 0.5) * 0.015
        let rect = NSRect(x: padX + (side - w) / 2, y: 2 + hop, width: w, height: h * (1 + breathe))
        img.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0,
                 respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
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
        if !didDrag && dragEnabled && hypot(dx, dy) >= PetView.dragThreshold {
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


// MARK: - v7 full-screen click-through FX overlay (tracers, shells, smoke, impacts)

struct OverlayTracer {
    var sx: CGFloat; var sy: CGFloat
    var tx: CGFloat; var ty: CGFloat
    var age: CGFloat
    var dur: CGFloat
}

struct ImpactFX {
    var x: CGFloat; var y: CGFloat
    var age: CGFloat
    /// spark burst lasts ~0.25s, scorch mark fades out by ~2.5s
    static let sparkDur: CGFloat = 0.25
    static let markDur: CGFloat = 2.5
    var rays: [CGFloat]
}

final class FXOverlay {
    var tracers: [OverlayTracer] = []
    var impacts: [ImpactFX] = []
    var shells: [ShellFX] = []
    var smoke: [SmokeFX] = []

    var isEmpty: Bool { tracers.isEmpty && impacts.isEmpty && shells.isEmpty && smoke.isEmpty }

    func step(_ dt: CGFloat) {
        var arrived: [OverlayTracer] = []
        for i in tracers.indices {
            tracers[i].age += dt
            if tracers[i].age >= tracers[i].dur { arrived.append(tracers[i]) }
        }
        tracers.removeAll { $0.age >= $0.dur }
        for t in arrived {
            var rays: [CGFloat] = []
            for k in 0..<7 { rays.append(CGFloat(k) * (2 * .pi / 7) + CGFloat.random(in: -0.3...0.3)) }
            impacts.append(ImpactFX(x: t.tx, y: t.ty, age: 0, rays: rays))
            Log.write(String(format: "impact at screen (%.0f, %.0f)", t.tx, t.ty))
        }
        for i in impacts.indices { impacts[i].age += dt }
        impacts.removeAll { $0.age >= ImpactFX.markDur }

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

    func draw(in ctx: CGContext) {
        // impact scorch marks + spark bursts
        for im in impacts {
            let markA = max(0, min(1, (ImpactFX.markDur - im.age) / 0.9))
            ctx.saveGState()
            ctx.setFillColor(NSColor(calibratedRed: 0.10, green: 0.08, blue: 0.07, alpha: 0.62 * markA).cgColor)
            ctx.fillEllipse(in: CGRect(x: im.x - 4.2, y: im.y - 3.2, width: 8.4, height: 6.4))
            ctx.setStrokeColor(NSColor(calibratedRed: 0.35, green: 0.30, blue: 0.26, alpha: 0.55 * markA).cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokeEllipse(in: CGRect(x: im.x - 6.0, y: im.y - 4.6, width: 12.0, height: 9.2))
            ctx.restoreGState()

            if im.age < ImpactFX.sparkDur {
                let u = im.age / ImpactFX.sparkDur
                let a = 1 - u
                let inner = 3 + 16 * u
                let outer = inner + 9 * (1 - 0.4 * u)
                ctx.saveGState()
                ctx.setLineCap(.round)
                for (k, r) in im.rays.enumerated() {
                    let len = (k % 2 == 0) ? outer : inner + (outer - inner) * 0.55
                    ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: k % 2 == 0 ? 0.86 : 0.62, blue: 0.25, alpha: 0.95 * a).cgColor)
                    ctx.setLineWidth(k % 2 == 0 ? 2.2 : 1.6)
                    ctx.move(to: CGPoint(x: im.x + cos(r) * inner * 0.45, y: im.y + sin(r) * inner * 0.45))
                    ctx.addLine(to: CGPoint(x: im.x + cos(r) * len, y: im.y + sin(r) * len))
                    ctx.strokePath()
                }
                let cr = 7 * (1 - u) + 1.5
                ctx.setFillColor(NSColor(calibratedRed: 1, green: 0.98, blue: 0.85, alpha: a).cgColor)
                ctx.fillEllipse(in: CGRect(x: im.x - cr, y: im.y - cr, width: cr * 2, height: cr * 2))
                ctx.restoreGState()
            }
        }

        // glowing tracer bolts travelling from muzzle to target
        for t in tracers {
            let u = max(0, min(1, t.age / max(t.dur, 0.001)))
            let dx = t.tx - t.sx, dy = t.ty - t.sy
            let len = max(hypot(dx, dy), 0.001)
            let ux = dx / len, uy = dy / len
            let headD = len * u
            let bolt: CGFloat = min(90, len * 0.35)
            let tailD = max(0, headD - bolt)
            let head = CGPoint(x: t.sx + ux * headD, y: t.sy + uy * headD)
            let tail = CGPoint(x: t.sx + ux * tailD, y: t.sy + uy * tailD)
            ctx.saveGState()
            ctx.setLineCap(.round)
            ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: 0.66, blue: 0.16, alpha: 0.45).cgColor)
            ctx.setLineWidth(6.0)
            ctx.move(to: tail); ctx.addLine(to: head); ctx.strokePath()
            ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: 0.80, blue: 0.30, alpha: 0.85).cgColor)
            ctx.setLineWidth(3.2)
            ctx.move(to: tail); ctx.addLine(to: head); ctx.strokePath()
            ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: 0.98, blue: 0.82, alpha: 1.0).cgColor)
            ctx.setLineWidth(1.5)
            ctx.move(to: tail); ctx.addLine(to: head); ctx.strokePath()
            ctx.restoreGState()
        }

        for s in shells {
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
        for p in smoke {
            let a = max(0, min(1, p.life / p.maxLife)) * 0.55
            ctx.setFillColor(NSColor(calibratedWhite: 0.82, alpha: a).cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - p.r, y: p.y - p.r, width: p.r * 2, height: p.r * 2))
        }
    }
}

final class FXView: NSView {
    var fx = FXOverlay()
    /// Screen-space origin of this overlay window (to convert screen -> view coords).
    var origin = NSPoint.zero
    override var isFlipped: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.translateBy(x: -origin.x, y: -origin.y)
        fx.draw(in: ctx)
        ctx.restoreGState()
    }
}

// MARK: - Controller

final class GhostCharacter: NSObject {
    var panel: NSPanel!
    var pet: PetView!
    var timer: Timer?
    var hintWindow: NSPanel?

    var size: CGFloat = 140
    /// v9
    var record = CharacterRecord()
    var slot = 0
    weak var hub: AppHub?
    var hidden = false
    // v9 display smoothing state
    var displayInit = false
    var shownPose = RigPose()
    var shownBob: CGFloat = 0
    var shownTilt: CGFloat = 0
    var shownSX: CGFloat = 1
    var shownSY: CGFloat = 1
    var pos = NSPoint.zero
    var state: PetState = .walking
    var paused = false

    // Timing (strict 30 FPS cap)
    static let targetFPS: Double = 30.0
    let timerInterval: TimeInterval = 1.0 / GhostCharacter.targetFPS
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
    var walkSpeed: CGFloat = 72          // cruise speed, pt/s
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

    /// v9: builds this character's floating panel and rig. Called by the hub.
    func start(startX: CGFloat?) {
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        size = 140 * SettingsStore.shared.sizeScale
        pos = NSPoint(x: startX ?? (vf.maxX - size - 8), y: vf.minY)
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
            self?.handleDoubleClick()
        }
        pet.onDragBegan = { [weak self] in self?.beginDrag() }
        pet.onDragMoved = { [weak self] p in self?.moveDrag(to: p) }
        pet.onDragEnded = { [weak self] in self?.endDrag() }

        pet.customImage = record.kind == "custom" ? CharacterRecord.loadCustomImage(record) : nil
        pet.dragEnabled = SettingsStore.shared.dragCrash
        panel.orderFrontRegardless()
        pet.facingLeft = slot % 2 == 0
        randomPauseIn = CGFloat.random(in: 6...15)
        nextShotIn = CGFloat.random(in: 10...30)
        enterWalking()
        applySettings()
    }

    /// v9: live-applies Behavior settings to this character.
    func applySettings() {
        let st = SettingsStore.shared
        pet.dragEnabled = st.dragCrash
        let newSize = 140 * st.sizeScale
        if abs(newSize - size) > 0.5 {
            size = newSize
            let f = NSRect(x: pos.x - padX, y: pos.y, width: size + padX * 2, height: size + headroom + padTop)
            panel.setFrame(f, display: true)
            pet.frame = NSRect(origin: .zero, size: f.size)
            pet.rigSide = size
            pet.headroom = headroom
            pet.needsDisplay = true
        }
        walkSpeed = st.walkSpeed
        avoidTypingBar = st.avoidTyping
        if !avoidTypingBar && typingAvoidActive { endTypingAvoidance(reason: "settings off") }
        let wantPaused = !st.patrolWalking
        if paused != wantPaused {
            paused = wantPaused
            if onGroundBehavior && !typingAvoidActive {
                if paused { enterIdle() } else { enterWalking() }
            }
        }
        setVisible(record.visible)
    }

    func setVisible(_ v: Bool) {
        hidden = !v
        if v { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
    }

    func closeCharacter() {
        panel.orderOut(nil)
        panel.close()
    }

    var statusText: String {
        if hidden { return "Hidden" }
        if typingAvoidActive { return "Avoiding Typing Bar" }
        if paused { return "Paused" }
        switch state {
        case .walking: return "Patrolling"
        case .checking: return "Looking Around"
        case .alert: return "Watching Cursor"
        case .shooting: return "Firing"
        case .dragging: return "Being Carried"
        case .falling, .crashed, .recovering: return "Crashed"
        case .idle: return "Standing"
        }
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

    // ---------- v7: full-screen click-through FX overlay
    var fxWindow: NSWindow! { hub?.fxWindow }
    var fxView: FXView! { hub?.fxView }
    var fxShown = false

    // ---------- v7: smooth animated turn (squash-flip around the true visual center)
    /// v8: quick grounded 2D step-pivot (was a 0.28s squash-flip that looked like a sheet of paper).
    let turnDur: CGFloat = 0.18
    var turnActive = false
    var turnT: CGFloat = 0
    var turnFromLeft = true
    var turnToLeft = false
    var turnSwitched = false

    // ---------- v7: check phases (look -> turn -> settle)
    var checkPhase = 0
    let lookDur: CGFloat = 1.0
    let postTurnSettle: CGFloat = 0.2

    // ---------- v7: shooting targets (screen coordinates)
    var shotTargets: [NSPoint] = []
    var burstTarget = NSPoint.zero
    var shotTargetBehind = false

    /// Right-edge margin: the green Grok Bot desktop mascot sits at screen x ~1983...2042 pt
    /// (measured from a live screenshot, 2056 pt wide screen). Ghost's visible right edge is
    /// ~95 pt right of pos.x, so stopping at maxX - 180 keeps him ~10 pt clear of the mascot.
    let rightEdgeMargin: CGFloat = 180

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
        checkPhase = 0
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
        fireRequested = false
        currentSpeed = 0
        resumeAfterShotPaused = paused
        pickBurstTarget()
        Log.write("fire burst start target=(\(Int(burstTarget.x)),\(Int(burstTarget.y))) behind=\(shotTargetBehind) facingLeft=\(pet.facingLeft)")
    }

    /// v7: choose a random on-screen target 250...900 pt away from Ghost, above the bottom bar,
    /// on either side, plus 3 nearby impact points so the burst sprays a small pattern.
    func pickBurstTarget() {
        let vf = screenFrame()
        let scale = size / PetView.rigCanvas
        let cx = pos.x + PetView.visualCenterRigX * scale
        let muzzleY = pos.y + 34
        let margin: CGFloat = 40
        let minX = vf.minX + margin
        let maxX = vf.maxX - margin
        let minY = vf.minY + 60
        let maxY = vf.maxY - margin

        var best = NSPoint(x: cx, y: muzzleY)
        var found = false
        for _ in 0..<24 {
            let side: CGFloat = Bool.random() ? -1 : 1
            let dx = side * CGFloat.random(in: 250...900)
            let dy = CGFloat.random(in: 30...560)
            let tx = cx + dx
            let ty = muzzleY + dy
            if tx < minX || tx > maxX || ty > maxY { continue }
            best = NSPoint(x: tx, y: max(minY, ty))
            found = true
            break
        }
        if !found {
            // fallback: aim toward whichever side has more room
            let side: CGFloat = (cx - vf.minX) > (vf.maxX - cx) ? -1 : 1
            let tx = min(maxX, max(minX, cx + side * 320))
            best = NSPoint(x: tx, y: min(maxY, muzzleY + 180))
        }
        burstTarget = best
        shotTargetBehind = (best.x < cx - 4 && !pet.facingLeft) || (best.x > cx + 4 && pet.facingLeft)

        // 3 nearby target points spread perpendicular to the shot line (~ +/- 6..12 degrees)
        let vx = best.x - cx, vy = best.y - muzzleY
        let len = max(hypot(vx, vy), 1)
        let px = -vy / len, py = vx / len
        let spreadDeg = CGFloat.random(in: 6...12)
        let spread = len * tan(spreadDeg * .pi / 180)
        let order: [CGFloat] = Bool.random() ? [-1, 0.15, 1] : [1, -0.15, -1]
        shotTargets = order.map { k in
            NSPoint(x: min(vf.maxX - 12, max(vf.minX + 12, best.x + px * spread * k)),
                    y: min(vf.maxY - 12, max(vf.minY + 20, best.y + py * spread * k)))
        }
        shootPitch = 0
    }

    // ---------- v7 turn animation

    func startTurn(toLeft: Bool, reason: String) {
        if turnActive || pet.facingLeft == toLeft { return }
        turnActive = true
        turnT = 0
        turnFromLeft = pet.facingLeft
        turnToLeft = toLeft
        turnSwitched = false
        // neutral stance before pivoting: both boots side by side
        legSwingBlend = 0
        walkPhase = 0
        Log.write("turn start -> facingLeft=\(toLeft) (\(reason)) x=\(Int(pos.x))")
    }

    func smoothstep(_ t: CGFloat) -> CGFloat {
        let u = max(0, min(1, t))
        return u * u * (3 - 2 * u)
    }

    /// v8 turn pose for this frame: vertical bob (pt) plus squash factors.
    var turnBob: CGFloat = 0
    var turnSX: CGFloat = 1
    var turnSY: CGFloat = 1
    /// Smallest |horizontal scale| used during the current turn (logged; must stay >= 0.85).
    var turnMinAbsScaleX: CGFloat = 1

    /// v8: advances a grounded 2D step-pivot turn.
    /// - 0.00-0.09s: anticipation dip (scaleY 0.94, scaleX 1.05, 2 pt squat, boots planted)
    /// - 0.09s: crisp direction flip around the true visual center (rig x 235.5, no sideways jump)
    ///          with a 3 pt weight-shift step bounce (scaleY 1.04, scaleX 0.96)
    /// - 0.09-0.18s: settle back to scale (1, 1), walkPhase = 0
    /// |scaleX| never goes below 0.85, so he never flattens into a sheet of paper.
    func updateTurn(_ dt: CGFloat) {
        turnBob = 0; turnSX = 1; turnSY = 1
        pet.turnScaleX = nil   // v8: never drive the mirror through a fractional scale
        guard turnActive else { return }
        turnT += dt
        let half = turnDur / 2
        if turnT < half {
            let k = smoothstep(turnT / half)
            turnSY = 1 + (0.94 - 1) * k
            turnSX = 1 + (1.05 - 1) * k
            turnBob = -2.0 * k
        } else {
            if !turnSwitched {
                turnSwitched = true
                pet.facingLeft = turnToLeft
                Log.write("step-pivot flip facingLeft=\(pet.facingLeft) at midpoint t=\(String(format: "%.3f", turnT))s")
            }
            let k = smoothstep((turnT - half) / half)
            turnSY = 1.04 + (1.0 - 1.04) * k
            turnSX = 0.96 + (1.0 - 0.96) * k
            turnBob = 3.0 * (1 - k) * (1 - k)
        }
        turnMinAbsScaleX = min(turnMinAbsScaleX, abs(turnSX))
        if turnT >= turnDur {
            turnActive = false
            pet.facingLeft = turnToLeft
            pet.turnScaleX = nil
            turnBob = 0; turnSX = 1; turnSY = 1
            walkPhase = 0
            legSwingBlend = 0
            Log.write("turn done facingLeft=\(pet.facingLeft) (v8 2D step-pivot, min |scaleX|=\(String(format: "%.2f", turnMinAbsScaleX)))")
            turnMinAbsScaleX = 1
        }
    }


    // ---------- v8: smart typing-bar avoidance
    var avoidTypingBar = true
    var typingAvoidActive = false
    var avoidTargetX: CGFloat = 0
    var avoidNeedsMove = false
    var avoidArrived = false
    var avoidWantLeft = false
    var avoidLogClock: CGFloat = 0
    var hoverTurnCooldown: CGFloat = 0

    // fallback: bottom-bar click while a chat/browser app is frontmost
    var lastClickIdle: Double = 1e9
    var fallbackAvoidUntil: TimeInterval = 0

    /// Seconds since the last key-down, from both event sources. Reads idle time only
    /// (no key contents) and needs no Accessibility / Input Monitoring permission.
    func keyboardIdleSeconds() -> Double {
        min(CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown),
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown))
    }

    func mouseClickIdleSeconds() -> Double {
        min(CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown),
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown))
    }

    func isTypingApp(_ bid: String) -> Bool {
        if bid == "com.anysphere.sand" { return true }
        let keys = ["safari", "chrome", "firefox", "microsoft.edgemac", "brave", "arc", "thebrowser",
                    "messages", "slack", "discord", "whatsapp", "telegram", "messenger", "mail",
                    "notion", "cursor", "vscode", "code", "terminal", "iterm", "notes", "textedit"]
        let b = bid.lowercased()
        return keys.contains { b.contains($0) }
    }

    var ghostCenterX: CGFloat { pos.x + PetView.visualCenterRigX * (size / PetView.rigCanvas) }

    func updateTypingAvoidance(_ dt: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        let keyIdle = keyboardIdleSeconds()
        let clickIdle = mouseClickIdleSeconds()

        // Fallback: a fresh left click in the bottom typing-bar region (y < 160, center X)
        // while Grok Bot or a messaging/browser app is frontmost -> avoid for 10 s.
        if clickIdle < lastClickIdle - 0.001 && clickIdle < 0.25 {
            let m = NSEvent.mouseLocation
            let vf = screenFrame()
            let onGhost = pet.bodyRect.insetBy(dx: -2, dy: -2).contains(NSPoint(x: m.x - panel.frame.minX, y: m.y - panel.frame.minY))
            let bid = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
            if !onGhost && m.y - vf.minY < 160 && m.x > vf.width * 0.22 && m.x < vf.width * 0.78 && isTypingApp(bid) {
                fallbackAvoidUntil = now + 10
                Log.write("bottom-bar click at (\(Int(m.x)),\(Int(m.y))) frontmost=\(bid) -> typing avoidance for 10s")
            }
        }
        lastClickIdle = clickIdle

        guard avoidTypingBar else { return }
        let typing = keyIdle < 4.0 || now < fallbackAvoidUntil

        avoidLogClock += dt
        if avoidLogClock >= 5 {
            avoidLogClock = 0
            Log.write(String(format: "keyIdle=%.2f fallback=%.1fs avoid=%@ state=%@ x=%d center=%d",
                             keyIdle, max(0, fallbackAvoidUntil - now), typingAvoidActive ? "yes" : "no", "\(state)", Int(pos.x), Int(ghostCenterX)))
        }

        if typing && !typingAvoidActive && onGroundBehavior {
            beginTypingAvoidance(keyIdle: keyIdle)
        } else if !typing && typingAvoidActive {
            endTypingAvoidance(reason: String(format: "typing stopped keyIdle=%.2f", keyIdle))
        } else if typing && typingAvoidActive && onGroundBehavior && avoidArrived && !avoidNeedsMove {
            // e.g. dragged and dropped back into the typing-bar zone: move out again
            let vf = screenFrame()
            let cx = ghostCenterX
            if cx > vf.minX + vf.width * 0.20 && cx < vf.minX + vf.width * 0.80 && state != .checking {
                typingAvoidActive = false
                beginTypingAvoidance(keyIdle: keyIdle)
            }
        }
    }

    func beginTypingAvoidance(keyIdle: Double) {
        typingAvoidActive = true
        let vf = screenFrame()
        let w = vf.width
        let cx = ghostCenterX
        let inZone = cx > vf.minX + w * 0.20 && cx < vf.minX + w * 0.80
        fireRequested = false
        wantRandomPause = false
        if state == .shooting { shotPendingSpawn = false; flashLeft = 0 }
        turnActive = false
        pet.turnScaleX = nil
        if inZone {
            let centerOffset = PetView.visualCenterRigX * (size / PetView.rigCanvas)
            let slotOff = CGFloat(slot) * (size * 0.62)
            let leftX = vf.minX + 100 + slotOff               // safe left corner (~60-140)
            let rightX = vf.minX + w - 225 - slotOff          // safe right side (~w-260 ... w-190)
            avoidTargetX = abs(pos.x - leftX) <= abs(pos.x - rightX) ? leftX : rightX
            _ = centerOffset
            avoidNeedsMove = true
            avoidArrived = false
            avoidWantLeft = avoidTargetX < pos.x
            state = .walking
            stateTime = 0
            Log.write(String(format: "typing avoidance start keyIdle=%.2f center=%d in zone -> trot to x=%d", keyIdle, Int(cx), Int(avoidTargetX)))
        } else {
            avoidNeedsMove = false
            avoidArrived = true
            currentSpeed = 0
            state = .idle
            stateTime = 0
            Log.write(String(format: "typing avoidance start keyIdle=%.2f center=%d already in safe side -> stay put", keyIdle, Int(cx)))
        }
    }

    func endTypingAvoidance(reason: String) {
        typingAvoidActive = false
        avoidNeedsMove = false
        Log.write("typing avoidance end (\(reason)) x=\(Int(pos.x))")
        if onGroundBehavior { resumePatrol() }
    }

    /// Drives movement while avoiding. Returns true if he is stepping.
    func stepTypingAvoidance(dt: CGFloat, ground: CGFloat) -> Bool {
        pos.y = ground
        guard avoidNeedsMove && !avoidArrived else {
            currentSpeed = 0
            if state != .idle { state = .idle; stateTime = 0 }
            return false
        }
        let dx = avoidTargetX - pos.x
        if abs(dx) > 2.0 && pet.facingLeft != avoidWantLeft {
            // face the safe side with the grounded step-pivot before trotting
            currentSpeed = 0
            if !turnActive { startTurn(toLeft: avoidWantLeft, reason: "typing retreat") }
            if state != .idle { state = .idle }
            return false
        }
        if abs(dx) <= 2.0 {
            pos.x = avoidTargetX
            avoidArrived = true
            avoidNeedsMove = false
            currentSpeed = 0
            state = .idle
            stateTime = 0
            walkPhase = 0
            Log.write("typing avoidance arrived at safe side x=\(Int(pos.x)) center=\(Int(ghostCenterX)) -> wait politely")
            return false
        }
        pet.facingLeft = dx < 0
        let trot: CGFloat = 96
        let dist = abs(dx)
        var target = trot
        if dist < 40 { target = max(18, trot * dist / 40) }
        if currentSpeed < target { currentSpeed = min(target, currentSpeed + walkAccel * dt) }
        else { currentSpeed = max(target, currentSpeed - walkDecel * dt) }
        let stepDist = min(currentSpeed * dt, dist)
        pos.x += (dx < 0 ? -1 : 1) * stepDist
        walkPhase += stepDist / strideLength
        if walkPhase > 2.0 * .pi { walkPhase -= 2.0 * .pi }
        if state != .walking { state = .walking }
        return stepDist > 0.001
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
            // v7: same mirror axis as the renderer (true visual center)
            vx = 2 * pet.visualPivotX - vx
            dirX = -dirX
        }
        return (CGPoint(x: vx, y: vy), atan2(dirY, dirX))
    }

    /// Screen-space muzzle point and barrel angle for the current pose.
    func muzzleOnScreen(pose: RigPose) -> (p: CGPoint, angle: CGFloat) {
        let m = muzzleInView(pose: pose)
        let o = panel.frame.origin
        return (CGPoint(x: o.x + m.p.x, y: o.y + m.p.y), m.angle)
    }

    func spawnShot(pose: RigPose) {
        let m = muzzleOnScreen(pose: pose)
        let idx = max(0, min(shotTargets.count - 1, shotsFired - 1))
        let target = shotTargets.isEmpty ? burstTarget : shotTargets[idx]
        let dist = hypot(target.x - m.p.x, target.y - m.p.y)
        let dur = max(0.14, min(0.22, 0.12 + dist / 6000))
        fxView.fx.tracers.append(OverlayTracer(sx: m.p.x, sy: m.p.y, tx: target.x, ty: target.y, age: 0, dur: dur))
        let back: CGFloat = pet.facingLeft ? 1 : -1
        let fx = cos(m.angle), fy = sin(m.angle)
        fxView.fx.shells.append(ShellFX(x: m.p.x - fx * 34, y: m.p.y - fy * 34 + 6,
                                        vx: back * CGFloat.random(in: 55...95),
                                        vy: CGFloat.random(in: 150...210),
                                        rot: CGFloat.random(in: 0...6), vr: CGFloat.random(in: 14...24),
                                        life: 0.85))
        flashLeft = 2.0 / 30.0 + 0.001
        recoil = 1
        recoilVel = 0
        let shotAngle = atan2(target.y - m.p.y, target.x - m.p.x)
        Log.write("shot \(shotsFired) muzzleScreen=(\(Int(m.p.x)),\(Int(m.p.y))) target=(\(Int(target.x)),\(Int(target.y))) dist=\(Int(dist)) travel=\(String(format: "%.2f", dur))s aim=\(Int(shotAngle * 180 / .pi))deg pitch=\(Int(aimPitch))")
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
        let dropH = dropStartY - screenFrame().minY
        Log.write("landed on feet drop=\(Int(dropH))")
        vx = 0; vy = 0
        if dropH > 40 { hub?.recordDrop(from: self) }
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
        hub?.recordDrop(from: self)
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
        if pet.stealthPulse > 0 { pet.stealthPulse = max(0, pet.stealthPulse - dt * 2.2) }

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
        let rightEdge = vf.maxX - rightEdgeMargin

        // Cursor proximity (global mouse location needs no Accessibility permission)
        let mouse = NSEvent.mouseLocation
        let hp = headScreenPoint()
        cursorDX = mouse.x - hp.x
        cursorDY = mouse.y - hp.y
        cursorDist = hypot(cursorDX, cursorDY)

        // v8: advance the grounded step-pivot turn (applies in every state)
        updateTurn(dt)
        updateTypingAvoidance(dt)

        // v7: advance full-screen FX
        // v9: the shared FX overlay is stepped once per frame by the hub

        switch state {
        case .walking, .idle, .checking, .alert, .shooting:
            pos.y += (ground - pos.y) * min(1, dt * 8)
            let dir: CGFloat = pet.facingLeft ? -1 : 1
            var remaining = pet.facingLeft ? (pos.x - leftEdge) : (rightEdge - pos.x)

            // ---- transitions into shooting / alert ----
            if fireRequested && state != .shooting && !turnActive && !typingAvoidActive {
                beginShooting()
            }

            let cursorNear = cursorDist < 260 && !typingAvoidActive && SettingsStore.shared.cursorTracking
            if state != .shooting && !typingAvoidActive {
                if cursorNear {
                    if state != .alert {
                        Log.write("cursor near dist=\(Int(cursorDist)) -> alert")
                        state = .alert
                        stateTime = 0
                        cursorAwayTime = 0
                    }
                } else if state == .alert {
                    if !SettingsStore.shared.cursorTracking { cursorAwayTime = 10 }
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
            if typingAvoidActive {
                moving = stepTypingAvoidance(dt: dt, ground: ground)
            } else {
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
                // v7: stop (boots planted, neutral phase) -> look around ~1.0s -> smooth turn -> settle -> walk
                currentSpeed = 0
                pos.y = ground
                if checkPhase == 0 {
                    if stateTime >= lookDur && legSwingBlend == 0 {
                        walkPhase = 0
                        if checkKind == .edge {
                            Log.write("look-around done at edge x=\(Int(pos.x)) -> turning")
                            startTurn(toLeft: !pet.facingLeft, reason: "edge")
                            turnedInCheck = true
                            checkPhase = 1
                        } else {
                            Log.write("check done -> walk facingLeft=\(pet.facingLeft) walkPhase=0")
                            patrolClock = 0
                            randomPauseIn = CGFloat.random(in: 8...15)
                            resumePatrol()
                        }
                    }
                } else if checkPhase == 1 {
                    if !turnActive {
                        checkPhase = 2
                        settleTime = 0
                        walkPhase = 0
                    }
                } else {
                    settleTime += dt
                    walkPhase = 0
                    if settleTime >= postTurnSettle {
                        Log.write("check done -> walk facingLeft=\(pet.facingLeft) walkPhase=0 (settled)")
                        patrolClock = 0
                        randomPauseIn = CGFloat.random(in: 8...15)
                        resumePatrol()
                    }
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
                // v8: hover hysteresis. Inside the 45 pt dead-zone around his center he keeps
                // facing, and hover turns are at least 0.45s apart, so a cursor near his face
                // never makes him flip back and forth.
                hoverTurnCooldown = max(0, hoverTurnCooldown - dt)
                if abs(cursorDX) > 45 && !turnActive && hoverTurnCooldown <= 0 {
                    let wantLeft = cursorDX < 0
                    if pet.facingLeft != wantLeft {
                        startTurn(toLeft: wantLeft, reason: "alert cursor")
                        hoverTurnCooldown = 0.45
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
                // v7: if the target is behind, turn smoothly to face it before raising the rifle
                if shotTargetBehind && !turnActive && currentSpeed <= 1 {
                    let scale = size / PetView.rigCanvas
                    let cx = pos.x + PetView.visualCenterRigX * scale
                    startTurn(toLeft: burstTarget.x < cx, reason: "face shot target")
                    shotTargetBehind = false
                }
                let facingTarget: Bool = {
                    let scale = size / PetView.rigCanvas
                    let cx = pos.x + PetView.visualCenterRigX * scale
                    return !((burstTarget.x < cx - 4 && !pet.facingLeft) || (burstTarget.x > cx + 4 && pet.facingLeft))
                }()
                if !turnActive && facingTarget && currentSpeed <= 1 {
                    shootT += dt
                }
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
                    nextShotIn = SettingsStore.shared.nextShotDelay()
                    if resumeAfterShotPaused || paused { enterIdle() } else { enterWalking() }
                }

            case .idle:
                currentSpeed = 0
                if !paused && !typingAvoidActive { enterWalking() }

            default:
                break
            }
            }

            // keep inside patrol bounds (never clamped into a stuck loop: edges trigger a check + turn)
            if pos.x < leftEdge - 0.5 && pet.facingLeft && state == .walking { pos.x = leftEdge }
            if pos.x > rightEdge + 0.5 && !pet.facingLeft && state == .walking { pos.x = rightEdge }

            // ---- leg swing blend: legs always settle into a crisp neutral stance ----
            let blendTarget: CGFloat = (state == .walking && moving) ? max(0.0, min(1.0, currentSpeed / walkSpeed)) : 0
            legSwingBlend = approach(legSwingBlend, blendTarget, dt, tau: 0.085)
            if state != .walking && currentSpeed <= 0.5 && legSwingBlend < 0.03 { legSwingBlend = 0 }
            if legSwingBlend < 0.015 && blendTarget == 0 { legSwingBlend = 0 }
            // v7: once fully stopped with legs settled, reset to the neutral stance so the next
            // stride (especially the first one after a turn) starts with both boots side by side.
            if legSwingBlend == 0 && blendTarget == 0 && state != .walking {
                if walkPhase != 0 {
                    Log.write(String(format: "neutral stance reset walkPhase %.2f -> 0 (state %@)", walkPhase, "\(state)"))
                }
                walkPhase = 0
            }
            let b = legSwingBlend

            let speedAmp = b
            let standBlend: CGFloat = max(0, min(1, 1.0 - speedAmp * 3.0))
            let maxLegDeg: CGFloat = 29.0 * speedAmp
            // v10: gentle A-stance (-5.5 / +5.5 deg) when standing so both chibi boots are clearly separated
            pose.frontLegDeg = sin(walkPhase) * maxLegDeg + 5.5 * standBlend
            pose.backLegDeg = sin(walkPhase + .pi) * maxLegDeg - 5.5 * standBlend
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
            // v9: slight cute relaxed head tilt while standing / idle (fades out while walking)
            if state == .idle || state == .checking || typingAvoidActive {
                pose.headTiltDeg += 3.0 * still
            } else {
                pose.headTiltDeg += 1.6 * still
            }
            pose.frontArmDeg = walkFrontArm + br * 1.6 * still
            pose.backArmDeg = walkBackArm - br * 2.0 * still

            // ---- checking: visible look-around (head tilt + bob), eyes handled below ----
            if state == .checking && checkPhase == 0 {
                let u = min(1, stateTime / lookDur)
                // ease in/out so the glance starts and ends from a neutral head
                let env = sin(min(1, u) * .pi)
                let glance = sin(u * 2.0 * .pi)
                pose.headTiltDeg += glance * 15.0 * (0.35 + 0.65 * env)
                pose.headBob += abs(glance) * 3.0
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
                pitchTarget = pitchTowardShotTarget(pose: pose)
                shootPitch = pitchTarget
                // raise starts after a brief settle, and only once facing the target
                if shootT < 0.12 || turnActive { aimTarget = 0 }
                eyeTarget = aimTarget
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

            // v7: look-around glances with the eyes (local +x = facing direction): look ahead, then back
            if state == .checking && checkPhase == 0 {
                let u = min(1, stateTime / lookDur)
                let glance = sin(u * 2.0 * .pi)
                pose.eyeTrack = min(1, sin(u * .pi) * 1.6)
                pose.pupilX = glance
                pose.pupilY = -0.1
            }
            // v7: while shooting, eyes look at the current target point
            if state == .shooting && !shotTargets.isEmpty {
                let idx = max(0, min(shotTargets.count - 1, shotsFired))
                let t = shotTargets[idx]
                let hp = headScreenPoint()
                let dx = t.x - hp.x, dy = t.y - hp.y
                let l = max(hypot(dx, dy), 0.001)
                pose.pupilX = (pet.facingLeft ? -dx : dx) / l
                pose.pupilY = dy / l
            }

            if flashLeft > 0 {
                pose.muzzleFlash = 1
                flashLeft -= dt
            }

            // random shot scheduling while patrolling
            if state == .walking && !paused && !wantRandomPause && !typingAvoidActive && SettingsStore.shared.randomShoot && record.kind != "custom" {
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
                    let m = muzzleOnScreen(pose: pose)
                    let fx = cos(m.angle), fy = sin(m.angle)
                    fxView.fx.smoke.append(SmokeFX(x: m.p.x + fx * 4, y: m.p.y + fy * 4,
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

        // v9: critically-damped smoothing of every displayed joint so state changes
        // (walk <-> idle <-> turn <-> aim <-> shoot <-> recovery) never snap or pop.
        pet.customPhase = walkPhase + breathPhase * 0.6
        let targetBob = bob + turnBob
        let targetSX = sx * turnSX
        let targetSY = sy * turnSY
        if !displayInit {
            displayInit = true
            shownPose = pose
            shownBob = targetBob; shownTilt = tilt; shownSX = targetSX; shownSY = targetSY
        } else {
            let tau: CGFloat = 0.045
            func sm(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat = tau) -> CGFloat { approach(a, b, dt, tau: t) }
            shownPose.torsoLeanDeg = sm(shownPose.torsoLeanDeg, pose.torsoLeanDeg)
            shownPose.headTiltDeg = sm(shownPose.headTiltDeg, pose.headTiltDeg)
            shownPose.frontLegDeg = sm(shownPose.frontLegDeg, pose.frontLegDeg, 0.035)
            shownPose.backLegDeg = sm(shownPose.backLegDeg, pose.backLegDeg, 0.035)
            shownPose.frontArmDeg = sm(shownPose.frontArmDeg, pose.frontArmDeg)
            shownPose.backArmDeg = sm(shownPose.backArmDeg, pose.backArmDeg)
            shownPose.frontLegLift = sm(shownPose.frontLegLift, pose.frontLegLift, 0.035)
            shownPose.backLegLift = sm(shownPose.backLegLift, pose.backLegLift, 0.035)
            shownPose.hipDrop = sm(shownPose.hipDrop, pose.hipDrop, 0.035)
            shownPose.headBob = sm(shownPose.headBob, pose.headBob)
            shownPose.idleBreathY = sm(shownPose.idleBreathY, pose.idleBreathY)
            shownPose.gunRecoilBack = sm(shownPose.gunRecoilBack, pose.gunRecoilBack, 0.025)
            shownPose.eyeTrack = sm(shownPose.eyeTrack, pose.eyeTrack, 0.06)
            shownPose.pupilX = sm(shownPose.pupilX, pose.pupilX, 0.05)
            shownPose.pupilY = sm(shownPose.pupilY, pose.pupilY, 0.05)
            shownPose.muzzleFlash = pose.muzzleFlash   // flash must stay crisp (2 frames)
            shownPose.starPhase = pose.starPhase
            shownPose.blinking = pose.blinking
            shownPose.crashed = pose.crashed
            shownBob = sm(shownBob, targetBob)
            shownTilt = sm(shownTilt, tilt, 0.05)
            shownSX = sm(shownSX, targetSX, 0.04)
            shownSY = sm(shownSY, targetSY, 0.04)
        }
        pet.pose = shownPose
        pet.bob = shownBob
        pet.tilt = shownTilt
        pet.squashX = shownSX
        pet.squashY = shownSY
        pet.shakeX = shake
        placePanel()
        pet.needsDisplay = true
        updateClickThrough()

        // v9: overlay visibility handled by the hub after all characters step
    }

    /// Pitch (deg above horizontal, forward positive) from the muzzle to the current shot target.
    func pitchTowardShotTarget(pose: RigPose) -> CGFloat {
        guard !shotTargets.isEmpty else { return 0 }
        let idx = max(0, min(shotTargets.count - 1, shotsFired))
        let t = shotTargets[idx]
        let m = muzzleOnScreen(pose: pose)
        let dx = t.x - m.p.x
        let dy = t.y - m.p.y
        let fwd = pet.facingLeft ? -dx : dx
        var pitch = atan2(dy, max(fwd, 1)) * 180 / .pi
        if fwd < 0 { pitch = dy > 0 ? 60 : -30 }
        return max(-40, min(70, pitch))
    }

    // MARK: clicks (zero-hop preserved)

    func handleSingleClick() {
        Log.write("single click -> open connected bot (no hop), state=\(state) y=\(Int(pos.y)) char=\(record.name)")
        openConnectedBot()
    }

    func handleDoubleClick() {
        if !SettingsStore.shared.vaultApps.isEmpty {
            Log.write("double click -> hide vault apps (char=\(record.name))")
            pet.stealthPulse = 1.0
            hub?.hideVaultApps(triggeredBy: self)
        } else {
            Log.write("double click -> open connected bot (vault empty)")
            openConnectedBot()
        }
    }

    func openConnectedBot() {
        let t = record.resolvedTarget()
        BotLauncher.open(mode: t.mode, url: t.url, appPath: t.appPath)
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

}


// MARK: - v9 Settings store (persisted in UserDefaults)

struct CharacterRecord: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String = "Chibi Ghost #1"
    /// "ghost" (rigged chibi Ghost) or "custom" (imported PNG)
    var kind: String = "ghost"
    var imagePath: String? = nil
    var visible: Bool = true
    /// "inherit" (use Connect Bot tab), "grok", "url", or "app"
    var targetMode: String = "inherit"
    var targetURL: String = ""
    var appPath: String = ""

    func resolvedTarget() -> (mode: String, url: String, appPath: String) {
        if targetMode == "inherit" {
            let s = SettingsStore.shared
            return (s.botMode, s.customURL, s.appPath)
        }
        return (targetMode, targetURL, appPath)
    }

    static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("GhostBot/characters", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func loadCustomImage(_ r: CharacterRecord) -> NSImage? {
        guard let p = r.imagePath, let img = NSImage(contentsOfFile: p) else { return nil }
        return img
    }
}

struct VaultAppRecord: Codable, Identifiable, Equatable {
    var id: String { bundleId }
    var bundleId: String
    var name: String
    var appPath: String
}

final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    static let grokMainURL = "grokbot://app/v1/agent?id=b7df32d5-c924-44e6-bb6b-ef2acac0625b"
    private let d = UserDefaults.standard

    @Published var patrolWalking: Bool { didSet { d.set(patrolWalking, forKey: "v9.patrolWalking"); changed() } }
    @Published var avoidTyping: Bool { didSet { d.set(avoidTyping, forKey: "v9.avoidTyping"); changed() } }
    @Published var cursorTracking: Bool { didSet { d.set(cursorTracking, forKey: "v9.cursorTracking"); changed() } }
    @Published var randomShoot: Bool { didSet { d.set(randomShoot, forKey: "v9.randomShoot"); changed() } }
    @Published var dragCrash: Bool { didSet { d.set(dragCrash, forKey: "v9.dragCrash"); changed() } }
    @Published var sizeScale: Double { didSet { d.set(sizeScale, forKey: "v9.sizeScale"); changed() } }
    @Published var walkSpeed: Double { didSet { d.set(walkSpeed, forKey: "v9.walkSpeed"); changed() } }
    /// 0 = Rare, 1 = Normal, 2 = Frequent
    /// 30 or 60
    @Published var fps: Int { didSet { d.set(fps, forKey: "v9.fps"); changed() } }
    @Published var shootFrequency: Int { didSet { d.set(shootFrequency, forKey: "v9.shootFrequency"); changed() } }
    /// "grok", "url", "app"
    @Published var botMode: String { didSet { d.set(botMode, forKey: "v9.botMode"); changed() } }
    @Published var customURL: String { didSet { d.set(customURL, forKey: "v9.customURL"); changed() } }
    @Published var appPath: String { didSet { d.set(appPath, forKey: "v9.appPath"); changed() } }
    @Published var characters: [CharacterRecord] { didSet { saveCharacters(); changed() } }
    // v10: Secret Hidden-Apps Vault
    @Published var vaultApps: [VaultAppRecord] { didSet { saveVaultApps(); changed() } }
    @Published var vaultAutoHideOnMinimize: Bool { didSet { d.set(vaultAutoHideOnMinimize, forKey: "v10.vaultAutoHideOnMinimize"); changed() } }
    @Published var vaultUnlockSeconds: Double { didSet { d.set(vaultUnlockSeconds, forKey: "v10.vaultUnlockSeconds"); changed() } }

    var onChange: (() -> Void)?
    private func changed() { onChange?() }

    private init() {
        patrolWalking = d.object(forKey: "v9.patrolWalking") == nil ? true : d.bool(forKey: "v9.patrolWalking")
        avoidTyping = d.object(forKey: "v9.avoidTyping") == nil ? true : d.bool(forKey: "v9.avoidTyping")
        cursorTracking = d.object(forKey: "v9.cursorTracking") == nil ? true : d.bool(forKey: "v9.cursorTracking")
        randomShoot = d.object(forKey: "v9.randomShoot") == nil ? true : d.bool(forKey: "v9.randomShoot")
        dragCrash = d.object(forKey: "v9.dragCrash") == nil ? true : d.bool(forKey: "v9.dragCrash")
        let sc = d.double(forKey: "v9.sizeScale")
        sizeScale = sc == 0 ? 1.0 : min(1.4, max(0.65, sc))
        let ws = d.double(forKey: "v9.walkSpeed")
        walkSpeed = ws == 0 ? 72 : min(130, max(40, ws))
        fps = d.object(forKey: "v9.fps") == nil ? 60 : (d.integer(forKey: "v9.fps") == 30 ? 30 : 60)
        shootFrequency = d.object(forKey: "v9.shootFrequency") == nil ? 1 : d.integer(forKey: "v9.shootFrequency")
        botMode = d.string(forKey: "v9.botMode") ?? "grok"
        customURL = d.string(forKey: "v9.customURL") ?? ""
        appPath = d.string(forKey: "v9.appPath") ?? ""
        if let data = d.data(forKey: "v9.characters"),
           let decoded = try? JSONDecoder().decode([CharacterRecord].self, from: data),
           !decoded.isEmpty {
            characters = decoded
        } else {
            characters = [CharacterRecord()]
        }
        if let vdata = d.data(forKey: "v10.vaultApps"),
           let vdecoded = try? JSONDecoder().decode([VaultAppRecord].self, from: vdata) {
            vaultApps = vdecoded
        } else {
            vaultApps = []
        }
        vaultAutoHideOnMinimize = d.object(forKey: "v10.vaultAutoHideOnMinimize") == nil ? false : d.bool(forKey: "v10.vaultAutoHideOnMinimize")
        vaultUnlockSeconds = d.object(forKey: "v10.vaultUnlockSeconds") == nil ? 20.0 : max(10.0, min(60.0, d.double(forKey: "v10.vaultUnlockSeconds")))
    }

    private func saveCharacters() {
        if let data = try? JSONEncoder().encode(characters) {
            d.set(data, forKey: "v9.characters")
        }
    }

    private func saveVaultApps() {
        if let data = try? JSONEncoder().encode(vaultApps) {
            d.set(data, forKey: "v10.vaultApps")
        }
    }

    func isInVault(_ bundleId: String) -> Bool {
        vaultApps.contains { $0.bundleId == bundleId }
    }

    func toggleVaultApp(bundleId: String, name: String, appPath: String) {
        if let idx = vaultApps.firstIndex(where: { $0.bundleId == bundleId }) {
            vaultApps.remove(at: idx)
        } else {
            vaultApps.append(VaultAppRecord(bundleId: bundleId, name: name, appPath: appPath))
        }
    }

    func removeVaultApp(_ bundleId: String) {
        vaultApps.removeAll { $0.bundleId == bundleId }
    }

    func nextShotDelay() -> CGFloat {
        switch shootFrequency {
        case 0: return CGFloat.random(in: 34...55)
        case 2: return CGFloat.random(in: 7...13)
        default: return CGFloat.random(in: 16...30)
        }
    }
}

// MARK: - v9 Bot launcher (any deep link / URL / any Mac app)

enum BotLauncher {
    @discardableResult
    static func open(mode: String, url: String, appPath: String) -> Bool {
        switch mode {
        case "url":
            let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let u = URL(string: trimmed), u.scheme != nil else {
                Log.write("custom bot URL invalid: '\(trimmed)' -> falling back to Grok Bot Main")
                return GrokBot.openMainChat()
            }
            let ok = NSWorkspace.shared.open(u)
            Log.write("open custom bot URL \(trimmed) -> \(ok)")
            if !ok { NSSound.beep() }
            return ok
        case "app":
            guard !appPath.isEmpty, FileManager.default.fileExists(atPath: appPath) else {
                Log.write("connected app missing: '\(appPath)' -> falling back to Grok Bot Main")
                return GrokBot.openMainChat()
            }
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appPath), configuration: cfg) { _, err in
                if let err = err { Log.write("open app error \(err.localizedDescription)") }
            }
            Log.write("open connected app \(appPath)")
            return true
        default:
            return GrokBot.openMainChat()
        }
    }

    static func describe(mode: String, url: String, appPath: String) -> String {
        switch mode {
        case "url": return url.isEmpty ? "Custom URL (not set)" : url
        case "app": return appPath.isEmpty ? "Mac App (not chosen)" : FileManager.default.displayName(atPath: appPath)
        default: return "Grok Bot — Main"
        }
    }
}

// MARK: - v9 Hub: owns characters, shared FX overlay, menus, Settings window

final class AppHub: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    var characters: [GhostCharacter] = []
    var statusItem: NSStatusItem!
    var timer: Timer?
    var lastStepTime: TimeInterval = 0
    var fxWindow: NSWindow!
    var fxView: FXView!
    var fxShown = false
    var settingsWindow: NSWindow?
    let model = HubModel()
    /// Character whose right-click menu is open (actions target it).
    weak var menuTarget: GhostCharacter?

    // v10: Hidden-Apps Vault & Stealth Disappear Mode
    var stealthMode = false
    var dropTimestamps: [TimeInterval] = []
    var vaultUnlocked = false
    var vaultUnlockDeadline: TimeInterval = 0
    var vaultPanel: NSPanel?
    var vaultUnhideGrace: [String: TimeInterval] = [:]
    var lastAutoHideCheck: TimeInterval = 0

    var primary: GhostCharacter? { characters.first }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("GhostBot v10 launched (separated boots, full-body preview, Hidden-Apps Vault, Stealth mode)")
        setupFXOverlay()
        let store = SettingsStore.shared
        for rec in store.characters { spawn(record: rec) }
        if characters.isEmpty {
            store.characters = [CharacterRecord()]
            spawn(record: store.characters[0])
        }
        store.onChange = { [weak self] in self?.syncFromStore() }
        setupStatusItem()

        lastStepTime = ProcessInfo.processInfo.systemUptime
        restartTimer()

        if CommandLine.arguments.contains("--open-vault") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.model.tab = 2
                self?.showSettings()
            }
        } else if CommandLine.arguments.contains("--open-settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.showSettings() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    // Distributed / URL trigger not needed; --open-settings is supported.

    func spawn(record: CharacterRecord) {
        let c = GhostCharacter()
        c.record = record
        c.slot = characters.count
        c.hub = self
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var startX: CGFloat? = nil
        if c.slot > 0 {
            // spread buddies across the bottom, alternating sides
            let frac = [0.12, 0.55, 0.32, 0.72, 0.22, 0.45][(c.slot - 1) % 6]
            startX = vf.minX + vf.width * CGFloat(frac)
        }
        c.start(startX: startX)
        attachMenu(c)
        characters.append(c)
        Log.write("spawned character '\(record.name)' kind=\(record.kind) slot=\(c.slot)")
    }

    /// Reconciles live characters with the persisted list (add / remove / rename / visibility / image).
    func syncFromStore() {
        restartTimer()
        let list = SettingsStore.shared.characters
        let ids = Set(list.map { $0.id })
        for c in characters where !ids.contains(c.record.id) {
            c.closeCharacter()
            Log.write("removed character '\(c.record.name)'")
        }
        characters.removeAll { !ids.contains($0.record.id) }
        for rec in list {
            if let c = characters.first(where: { $0.record.id == rec.id }) {
                c.record = rec
            } else {
                spawn(record: rec)
            }
        }
        // keep primary first, then list order
        characters.sort { a, b in
            (list.firstIndex { $0.id == a.record.id } ?? 0) < (list.firstIndex { $0.id == b.record.id } ?? 0)
        }
        for (i, c) in characters.enumerated() {
            c.slot = i
            c.applySettings()
            if stealthMode { c.panel.orderOut(nil) }
        }
        model.objectWillChange.send()
    }

    func setupFXOverlay() {
        let f = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        fxWindow = NSWindow(contentRect: f, styleMask: [.borderless], backing: .buffered, defer: false)
        fxWindow.isOpaque = false
        fxWindow.backgroundColor = .clear
        fxWindow.hasShadow = false
        fxWindow.level = .statusBar
        fxWindow.ignoresMouseEvents = true
        fxWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        fxWindow.isReleasedWhenClosed = false
        fxWindow.hidesOnDeactivate = false
        fxView = FXView(frame: NSRect(origin: .zero, size: f.size))
        fxView.origin = f.origin
        fxWindow.contentView = fxView
        fxShown = false
    }

    func syncFXOverlayFrame() {
        guard let scr = NSScreen.main else { return }
        let f = scr.frame
        if fxWindow.frame != f {
            fxWindow.setFrame(f, display: false)
            fxView.frame = NSRect(origin: .zero, size: f.size)
            fxView.origin = f.origin
        }
    }

    var timerFPS = 0
    func restartTimer() {
        let f = SettingsStore.shared.fps
        if timer != nil && timerFPS == f { return }
        timer?.invalidate()
        timerFPS = f
        let t = Timer(timeInterval: 1.0 / Double(f), repeats: true) { [weak self] _ in self?.step() }
        t.tolerance = 0.001
        RunLoop.main.add(t, forMode: .common)
        timer = t
        Log.write("animation timer \(f) fps")
    }

    func step() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = CGFloat(min(max(now - lastStepTime, 0.001), 0.05))
        lastStepTime = now

        // v10: Vault countdown & optional auto-hide check
        if vaultUnlocked {
            let rem = vaultUnlockDeadline - now
            if rem <= 0 {
                lockVault()
            } else {
                let secs = Int(ceil(rem))
                if model.vaultSecondsLeft != secs { model.vaultSecondsLeft = secs }
            }
        }
        if SettingsStore.shared.vaultAutoHideOnMinimize && now - lastAutoHideCheck >= 1.0 {
            lastAutoHideCheck = now
            checkAutoHideVaultApps(now: now)
        }

        if !stealthMode {
            if !fxView.fx.isEmpty { fxView.fx.step(dt) }
            for c in characters where !c.hidden { c.step() }
            if fxView.fx.isEmpty {
                if fxShown {
                    fxView.needsDisplay = true
                    fxWindow.orderOut(nil)
                    fxShown = false
                }
            } else {
                syncFXOverlayFrame()
                if !fxShown {
                    fxWindow.orderFrontRegardless()
                    fxShown = true
                }
                fxView.needsDisplay = true
            }
        }
        model.tick += 1
    }

    // MARK: v10 Secret Hidden-Apps Vault & Stealth Mode

    func hideVaultApps(triggeredBy char: GhostCharacter?) {
        let vaultIDs = Set(SettingsStore.shared.vaultApps.map { $0.bundleId })
        guard !vaultIDs.isEmpty else { return }
        var hidNames: [String] = []
        for app in NSWorkspace.shared.runningApplications {
            if let bid = app.bundleIdentifier, vaultIDs.contains(bid) {
                app.hide()
                hidNames.append(app.localizedName ?? bid)
            }
        }
        if vaultUnlocked { lockVault() }
        model.vaultStatusNote = hidNames.isEmpty ? "No Vault apps currently running" : "Hid \(hidNames.count) app(s): \(hidNames.joined(separator: ", "))"
        Log.write("vault hide: \(model.vaultStatusNote)")
    }

    func recordDrop(from char: GhostCharacter) {
        let now = ProcessInfo.processInfo.systemUptime
        dropTimestamps = dropTimestamps.filter { now - $0 <= 10.0 }
        dropTimestamps.append(now)
        Log.write("vault drop count=\(dropTimestamps.count)/3 within 10s")
        if dropTimestamps.count >= 3 {
            dropTimestamps.removeAll()
            unlockVault(near: char)
        }
    }

    func unlockVault(near char: GhostCharacter?) {
        let now = ProcessInfo.processInfo.systemUptime
        let dur = max(10.0, min(60.0, SettingsStore.shared.vaultUnlockSeconds))
        vaultUnlocked = true
        vaultUnlockDeadline = now + dur
        model.vaultUnlocked = true
        model.vaultSecondsLeft = Int(ceil(dur))
        showVaultBar(near: char)
        Log.write("vault UNLOCKED for \(Int(dur))s")
    }

    func lockVault() {
        vaultUnlocked = false
        vaultUnlockDeadline = 0
        model.vaultUnlocked = false
        model.vaultSecondsLeft = 0
        vaultPanel?.orderOut(nil)
        Log.write("vault LOCKED")
    }

    func showVaultBar(near char: GhostCharacter?) {
        let width: CGFloat = 340
        let rows = max(1, SettingsStore.shared.vaultApps.count)
        let height: CGFloat = min(300, 68 + CGFloat(min(rows, 5)) * 44)
        if vaultPanel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: VaultBarView(model: model, hub: self))
            p.contentView = host
            vaultPanel = p
        }
        guard let p = vaultPanel else { return }
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var px: CGFloat
        var py: CGFloat
        if let c = char {
            px = c.pos.x + c.size * 0.5 - width * 0.5
            py = c.pos.y + c.size + 14
        } else {
            px = vf.midX - width * 0.5
            py = vf.minY + 160
        }
        px = max(vf.minX + 12, min(vf.maxX - width - 12, px))
        py = max(vf.minY + 12, min(vf.maxY - height - 12, py))
        p.setFrame(NSRect(x: px, y: py, width: width, height: height), display: true)
        p.orderFrontRegardless()
    }

    func unhideVaultApp(_ rec: VaultAppRecord) {
        let now = ProcessInfo.processInfo.systemUptime
        vaultUnhideGrace[rec.bundleId] = now + 5.0
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == rec.bundleId }) {
            app.unhide()
            app.activate(options: .activateIgnoringOtherApps)
            Log.write("vault unhid & activated \(rec.name) (\(rec.bundleId))")
            return
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        if !rec.appPath.isEmpty && FileManager.default.fileExists(atPath: rec.appPath) {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: rec.appPath), configuration: cfg, completionHandler: nil)
            Log.write("vault launched \(rec.name) from \(rec.appPath)")
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rec.bundleId) {
            NSWorkspace.shared.openApplication(at: url, configuration: cfg, completionHandler: nil)
            Log.write("vault launched \(rec.name) via bundleId")
        }
    }

    func checkAutoHideVaultApps(now: TimeInterval) {
        let vaultIDs = Set(SettingsStore.shared.vaultApps.map { $0.bundleId })
        guard !vaultIDs.isEmpty else { return }
        var onScreenPIDs = Set<pid_t>()
        if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            for w in list {
                let layer = (w[kCGWindowLayer as String] as? Int) ?? 0
                if layer == 0, let pid = w[kCGWindowOwnerPID as String] as? pid_t {
                    onScreenPIDs.insert(pid)
                }
            }
        }
        for app in NSWorkspace.shared.runningApplications {
            guard let bid = app.bundleIdentifier, vaultIDs.contains(bid) else { continue }
            if app.isActive || app.isHidden { continue }
            if now < (vaultUnhideGrace[bid] ?? 0) { continue }
            if !onScreenPIDs.contains(app.processIdentifier) {
                app.hide()
                Log.write("vault auto-hide (minimized/no visible window): \(app.localizedName ?? bid)")
            }
        }
    }

    func setStealthMode(_ hide: Bool) {
        stealthMode = hide
        model.stealthMode = hide
        if hide {
            lockVault()
            dropTimestamps.removeAll()
            for c in characters { c.panel.orderOut(nil) }
            fxWindow.orderOut(nil)
            fxShown = false
            statusItem?.button?.toolTip = "GhostBot (Stealth — Hidden)"
            Log.write("stealth mode ON (Ghost hidden off-screen)")
        } else {
            // User rule: reopening Ghost from menu bar keeps Hidden Vault LOCKED until 3-drop gesture!
            dropTimestamps.removeAll()
            if vaultUnlocked { lockVault() }
            for c in characters where c.record.visible { c.panel.orderFrontRegardless() }
            statusItem?.button?.toolTip = "GhostBot"
            Log.write("stealth mode OFF (Ghost restored; vault remains locked)")
        }
    }

    func addVaultAppViaPicker() {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.title = "Add App to Hidden Vault"
        p.message = "Choose a Mac app to hide inside GhostBot's Vault"
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.allowsMultipleSelection = false
        p.canChooseDirectories = false
        p.treatsFilePackagesAsDirectories = false
        guard p.runModal() == .OK, let url = p.url else { return }
        let bundle = Bundle(url: url)
        let bid = bundle?.bundleIdentifier ?? url.path
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        if !SettingsStore.shared.isInVault(bid) {
            SettingsStore.shared.vaultApps.append(VaultAppRecord(bundleId: bid, name: name, appPath: url.path))
            Log.write("added vault app \(name) (\(bid))")
        }
    }

    func runningRegularApps() -> [(bundleId: String, name: String, appPath: String, icon: NSImage, isHidden: Bool)] {
        let myBid = Bundle.main.bundleIdentifier ?? ""
        var seen = Set<String>()
        var out: [(bundleId: String, name: String, appPath: String, icon: NSImage, isHidden: Bool)] = []
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular, let bid = app.bundleIdentifier, bid != myBid, !seen.contains(bid) else { continue }
            seen.insert(bid)
            let name = app.localizedName ?? bid
            let path = app.bundleURL?.path ?? ""
            let icon = app.icon ?? NSWorkspace.shared.icon(forFile: path)
            out.append((bid, name, path, icon, app.isHidden))
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Settings window

    @objc func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 740),
                             styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "GhostBot"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            let host = NSHostingView(rootView: SettingsRootView(model: model, hub: self))
            w.contentView = host
            w.setContentSize(NSSize(width: 640, height: 740))
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.orderFrontRegardless()
        Log.write("settings window opened")
    }

    // MARK: Menus

    func buildMenu(target: GhostCharacter?) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        let settings = item("Open GhostBot Settings…", #selector(menuSettings))
        settings.keyEquivalent = ","
        m.addItem(settings)
        m.addItem(.separator())
        m.addItem(item("Open Connected Bot", #selector(menuOpenBot)))
        m.addItem(item("Fire Burst", #selector(menuFireBurst)))
        m.addItem(item("Drop / Crash", #selector(menuDropCrash)))
        m.addItem(item("Walk / Pause", #selector(menuTogglePause)))
        m.addItem(.separator())
        m.addItem(item("Hide Vault Apps", #selector(menuHideVaultApps)))
        let stealthItem = item(stealthMode ? "Show Ghost" : "Hide Ghost (Stealth)", #selector(menuToggleStealth))
        stealthItem.tag = 901
        m.addItem(stealthItem)
        m.addItem(.separator())
        m.addItem(item("Quit GhostBot", #selector(menuQuit)))
        m.items.forEach { $0.representedObject = target?.record.id }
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
        statusItem.menu = buildMenu(target: nil)
        statusItem.menu?.delegate = self
        for c in characters { attachMenu(c) }
    }

    func attachMenu(_ c: GhostCharacter) {
        c.pet.menuProvider = { [weak self, weak c] in self?.buildMenu(target: c) ?? NSMenu() }
    }

    func loadImage(_ name: String) -> NSImage {
        if let url = Bundle.main.url(forResource: name, withExtension: "png"), let img = NSImage(contentsOf: url) {
            return img
        }
        return NSImage(size: NSSize(width: 64, height: 64))
    }

    func targets(for sender: Any?) -> [GhostCharacter] {
        if let id = (sender as? NSMenuItem)?.representedObject as? String,
           let c = characters.first(where: { $0.record.id == id }) { return [c] }
        return characters
    }

    @objc func menuSettings() { showSettings() }

    @objc func menuOpenBot() {
        let t = targets(for: nil)
        (primary ?? t.first)?.openConnectedBot()
    }

    @objc func menuDropCrash(_ sender: Any?) {
        for c in targets(for: sender) where !c.hidden { c.dropCrash() }
    }

    @objc func menuFireBurst(_ sender: Any?) {
        for c in targets(for: sender) where !c.hidden && c.record.kind != "custom" {
            switch c.state {
            case .dragging, .falling, .crashed, .recovering, .shooting: continue
            default: c.fireRequested = true
            }
        }
    }

    @objc func menuTogglePause() {
        let st = SettingsStore.shared
        st.patrolWalking.toggle()
        Log.write("patrolWalking=\(st.patrolWalking)")
    }

    @objc func menuHideVaultApps() {
        hideVaultApps(triggeredBy: primary)
    }

    @objc func menuToggleStealth() {
        setStealthMode(!stealthMode)
    }

    @objc func menuQuit() {
        Log.write("quit")
        NSApp.terminate(nil)
    }

    func menuWillOpen(_ menu: NSMenu) {
        if let i = menu.item(withTitle: "Walk / Pause") {
            i.state = SettingsStore.shared.patrolWalking ? .off : .on
        }
        if let s = menu.item(withTag: 901) {
            s.title = stealthMode ? "Show Ghost" : "Hide Ghost (Stealth)"
        }
    }

    // MARK: Character actions used by the Settings UI

    func addGhostBuddy() {
        var list = SettingsStore.shared.characters
        let n = list.filter { $0.kind == "ghost" }.count + 1
        var r = CharacterRecord()
        r.name = "Chibi Ghost #\(n)"
        list.append(r)
        SettingsStore.shared.characters = list
    }

    func importCustomCharacter() {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.title = "Import Custom Character"
        p.message = "Choose a transparent PNG to use as a desktop buddy"
        p.allowedContentTypes = [.png]
        p.allowsMultipleSelection = false
        p.canChooseDirectories = false
        guard p.runModal() == .OK, let url = p.url else { return }
        var r = CharacterRecord()
        r.kind = "custom"
        r.name = url.deletingPathExtension().lastPathComponent
        let dest = CharacterRecord.supportDir.appendingPathComponent("\(r.id).png")
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            r.imagePath = dest.path
        } catch {
            Log.write("import copy failed \(error.localizedDescription); using original path")
            r.imagePath = url.path
        }
        var list = SettingsStore.shared.characters
        list.append(r)
        SettingsStore.shared.characters = list
        Log.write("imported custom character '\(r.name)' from \(url.path)")
    }

    func chooseApp(completion: (String) -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.title = "Choose App"
        p.message = "Pick the Mac app this character should open when clicked"
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.allowsMultipleSelection = false
        p.canChooseDirectories = false
        p.treatsFilePackagesAsDirectories = false
        if p.runModal() == .OK, let url = p.url { completion(url.path) }
    }
}

// MARK: - v9 SwiftUI Settings & Character Hub

final class HubModel: ObservableObject {
    @Published var tab: Int = 0
    @Published var tick: Int = 0
    @Published var testResult: String = ""
    @Published var stealthMode: Bool = false
    @Published var vaultUnlocked: Bool = false
    @Published var vaultSecondsLeft: Int = 0
    @Published var vaultStatusNote: String = ""
    @Published var vaultRefreshTick: Int = 0
}

struct SettingsRootView: View {
    @ObservedObject var model: HubModel
    @ObservedObject var store = SettingsStore.shared
    var hub: AppHub

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: hub.loadImage("ghost_preview_full"))
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("GhostBot Control Center").font(.system(size: 15, weight: .semibold))
                    Text("Desktop companions · v10.0").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: $model.tab) {
                    Text("Behavior").tag(0)
                    Text("Connect Bot").tag(1)
                    Text("Vault").tag(2)
                    Text("Characters").tag(3)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 336)
            }
            .padding(.horizontal, 18)
            .padding(.top, 30)
            .padding(.bottom, 12)
            Divider()
            Group {
                switch model.tab {
                case 1: ConnectBotTab(model: model, store: store, hub: hub)
                case 2: VaultTab(model: model, store: store, hub: hub)
                case 3: CharactersTab(model: model, store: store, hub: hub)
                default: BehaviorTab(model: model, store: store, hub: hub)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: 640, height: 740)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

struct BehaviorTab: View {
    @ObservedObject var model: HubModel
    @ObservedObject var store: SettingsStore
    var hub: AppHub

    var status: String {
        _ = model.tick
        return hub.primary?.statusText ?? "—"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Card {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(LinearGradient(colors: [Color.gray.opacity(0.28), Color.gray.opacity(0.10)], startPoint: .top, endPoint: .bottom))
                            Image(nsImage: hub.loadImage("ghost_preview_full"))
                                .resizable().interpolation(.high).scaledToFit().padding(4)
                        }
                        .frame(width: 86, height: 98)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(hub.primary?.record.name ?? "Chibi Ghost #1").font(.system(size: 16, weight: .semibold))
                            HStack(spacing: 6) {
                                Circle().fill(model.stealthMode ? Color.purple : (status == "Patrolling" ? Color.green : (status == "Avoiding Typing Bar" ? Color.orange : Color.yellow)))
                                    .frame(width: 8, height: 8)
                                Text(model.stealthMode ? "Stealth (Hidden)" : status).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                                Text("· \(hub.characters.count) companion\(hub.characters.count == 1 ? "" : "s")").font(.system(size: 12)).foregroundStyle(.tertiary)
                            }
                            HStack(spacing: 6) {
                                Button("Open Bot") { hub.primary?.openConnectedBot() }
                                Button("Fire Burst") { hub.menuFireBurst(nil) }
                                Button("Drop / Crash") { for c in hub.characters where !c.hidden { c.dropCrash() } }
                                Button(store.patrolWalking ? "Pause" : "Walk") { store.patrolWalking.toggle() }
                                Button(model.stealthMode ? "Show Ghost" : "Stealth Hide") { hub.setStealthMode(!model.stealthMode) }
                            }
                            .controlSize(.small)
                        }
                        Spacer()
                    }
                }

                Card {
                    Text("Behavior").font(.system(size: 13, weight: .semibold))
                    Toggle("Patrol Walking", isOn: $store.patrolWalking)
                    Toggle("Avoid Typing Bar", isOn: $store.avoidTyping)
                    Text("Moves aside to a corner while you type near the bottom bar.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 20).padding(.top, -6)
                    Toggle("Cursor Tracking Eyes & Aim", isOn: $store.cursorTracking)
                    Toggle("Random Shoot Bursts", isOn: $store.randomShoot)
                    Toggle("Drag & Crash Physics", isOn: $store.dragCrash)
                }
                .toggleStyle(.switch)

                Card {
                    Text("Motion & Shooting").font(.system(size: 13, weight: .semibold))
                    sliderRow("Character Size", value: $store.sizeScale, range: 0.65...1.40, label: String(format: "%.2fx", store.sizeScale))
                    sliderRow("Walk Speed", value: $store.walkSpeed, range: 40...130, label: "\(Int(store.walkSpeed)) pt/s")
                    HStack {
                        Text("Frame Rate").frame(width: 130, alignment: .leading)
                        Picker("", selection: $store.fps) {
                            Text("30 fps").tag(30)
                            Text("60 fps (smooth)").tag(60)
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                    HStack {
                        Text("Shoot Frequency").frame(width: 130, alignment: .leading)
                        Picker("", selection: $store.shootFrequency) {
                            Text("Rare").tag(0)
                            Text("Normal").tag(1)
                            Text("Frequent").tag(2)
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                }
            }
            .padding(18)
        }
    }

    func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, label: String) -> some View {
        HStack {
            Text(title).frame(width: 130, alignment: .leading)
            Slider(value: value, in: range)
            Text(label).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
        }
    }
}

struct ConnectBotTab: View {
    @ObservedObject var model: HubModel
    @ObservedObject var store: SettingsStore
    var hub: AppHub

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Card {
                    Text("When a character is clicked, open:").font(.system(size: 13, weight: .semibold))
                    Picker("", selection: $store.botMode) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Grok Bot — Main")
                            Text("grokbot:// deep link to your Main chat (default)").font(.system(size: 11)).foregroundStyle(.secondary)
                        }.tag("grok")
                        Text("Custom Bot / Deep Link URL").tag("url")
                        Text("Any Mac App").tag("app")
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()

                    if store.botMode == "url" {
                        TextField("e.g. grokbot://app/v1/agent?id=…, claude://, chatgpt://, https://…", text: $store.customURL)
                            .textFieldStyle(.roundedBorder)
                    }
                    if store.botMode == "app" {
                        HStack {
                            TextField("/Applications/…app", text: $store.appPath).textFieldStyle(.roundedBorder)
                            Button("Choose App…") { hub.chooseApp { store.appPath = $0 } }
                        }
                        if !store.appPath.isEmpty {
                            HStack(spacing: 8) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: store.appPath)).resizable().frame(width: 22, height: 22)
                                Text(FileManager.default.displayName(atPath: store.appPath)).font(.system(size: 12))
                            }
                        }
                    }
                }
                Card {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Current target").font(.system(size: 12)).foregroundStyle(.secondary)
                            Text(BotLauncher.describe(mode: store.botMode, url: store.customURL, appPath: store.appPath))
                                .font(.system(size: 13, weight: .medium)).lineLimit(2).truncationMode(.middle)
                        }
                        Spacer()
                        Button("Test Action") {
                            let ok = BotLauncher.open(mode: store.botMode, url: store.customURL, appPath: store.appPath)
                            model.testResult = ok ? "Opened ✓" : "Could not open"
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    if !model.testResult.isEmpty {
                        Text(model.testResult).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Text("Each character can override this target in the Characters tab.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .padding(18)
        }
    }
}

struct VaultTab: View {
    @ObservedObject var model: HubModel
    @ObservedObject var store: SettingsStore
    var hub: AppHub

    var body: some View {
        let _ = model.vaultRefreshTick
        let running = hub.runningRegularApps()
        let runningIDs = Set(running.map { $0.bundleId })
        let savedNotRunning = store.vaultApps.filter { !runningIDs.contains($0.bundleId) }

        ScrollView {
            VStack(spacing: 14) {
                Card {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(model.vaultUnlocked ? Color.green.opacity(0.18) : Color.indigo.opacity(0.18))
                            Image(systemName: model.vaultUnlocked ? "lock.open.fill" : "lock.shield.fill")
                                .font(.system(size: 26))
                                .foregroundStyle(model.vaultUnlocked ? .green : .indigo)
                        }
                        .frame(width: 54, height: 54)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.vaultUnlocked ? "Hidden Vault Unlocked (\(model.vaultSecondsLeft)s)" : "Hidden-Apps Vault · Locked")
                                .font(.system(size: 14, weight: .semibold))
                            Text("\(store.vaultApps.count) app\(store.vaultApps.count == 1 ? "" : "s") in Vault · Double-click Ghost to hide, drop 3× in 10s to unlock.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                            if !model.vaultStatusNote.isEmpty {
                                Text(model.vaultStatusNote).font(.system(size: 11)).foregroundStyle(.blue)
                            }
                        }
                        Spacer()
                    }
                    HStack(spacing: 8) {
                        Button("Hide Vault Apps Now") { hub.hideVaultApps(triggeredBy: hub.primary) }
                            .disabled(store.vaultApps.isEmpty)
                        if model.vaultUnlocked {
                            Button("Lock Vault Now") { hub.lockVault() }
                        }
                        Spacer()
                        Button(model.stealthMode ? "Show Ghost" : "Hide Ghost (Stealth)") {
                            hub.setStealthMode(!model.stealthMode)
                        }
                    }
                    .controlSize(.small)
                }

                Card {
                    Text("Secret Gestures & Stealth").font(.system(size: 13, weight: .semibold))
                    VStack(alignment: .leading, spacing: 5) {
                        Label("Double-click Ghost → Instantly hides all Vault apps off-screen (zero Dock thumbnails).", systemImage: "hand.tap.fill")
                        Label("Drop Ghost 3 times within 10 seconds → Opens the floating Vault Bar beside Ghost.", systemImage: "arrow.down.circle.fill")
                        Label("Hide Ghost (Stealth) → Removes Ghost off-screen. Reopen from the menu bar icon (Vault stays locked until 3-drop unlock).", systemImage: "eye.slash.fill")
                    }
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Divider().padding(.vertical, 2)
                    Toggle("Auto-Hide Vault Apps When Minimized", isOn: $store.vaultAutoHideOnMinimize)
                        .toggleStyle(.switch)
                    Text("Automatically hides a Vault app into Ghost when its windows are minimized.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, -6)
                    HStack {
                        Text("Vault Bar Unlock Duration").frame(width: 170, alignment: .leading)
                        Slider(value: $store.vaultUnlockSeconds, in: 10...60, step: 5)
                        Text("\(Int(store.vaultUnlockSeconds))s").font(.system(size: 12).monospacedDigit()).frame(width: 40, alignment: .trailing)
                    }
                }

                Card {
                    HStack {
                        Text("Apps in Hidden Vault").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button("Refresh Running") { model.vaultRefreshTick += 1 }.controlSize(.small)
                        Button("+ Add Any App…") { hub.addVaultAppViaPicker() }.controlSize(.small)
                    }
                    if running.isEmpty {
                        Text("No regular running apps detected.").font(.system(size: 12)).foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(running, id: \.bundleId) { app in
                                let inVault = store.isInVault(app.bundleId)
                                HStack(spacing: 10) {
                                    Image(nsImage: app.icon).resizable().frame(width: 22, height: 22)
                                    Text(app.name).font(.system(size: 12.5))
                                    if app.isHidden {
                                        Text("Hidden").font(.system(size: 10, weight: .medium))
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Capsule().fill(Color.indigo.opacity(0.2)))
                                            .foregroundStyle(.indigo)
                                    }
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: { inVault },
                                        set: { _ in store.toggleVaultApp(bundleId: app.bundleId, name: app.name, appPath: app.appPath) }
                                    ))
                                    .toggleStyle(.checkbox)
                                    .labelsHidden()
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }

                    if !savedNotRunning.isEmpty {
                        Divider().padding(.vertical, 4)
                        Text("Saved in Vault (Not Running)").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                        ForEach(savedNotRunning) { rec in
                            HStack(spacing: 10) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: rec.appPath)).resizable().frame(width: 20, height: 20)
                                Text(rec.name).font(.system(size: 12))
                                Spacer()
                                Button(role: .destructive) { store.removeVaultApp(rec.bundleId) } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
    }
}

struct VaultBarView: View {
    @ObservedObject var model: HubModel
    @ObservedObject var store = SettingsStore.shared
    var hub: AppHub

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "lock.open.fill").foregroundStyle(.green)
                Text("Hidden Vault").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text("\(model.vaultSecondsLeft)s")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Color.green.opacity(0.25)))
                    .foregroundStyle(.green)
                Spacer()
                Button("Lock Now") { hub.lockVault() }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }

            if store.vaultApps.isEmpty {
                HStack {
                    Text("No apps in Vault yet.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    Button("Open Vault Settings") {
                        model.tab = 2
                        hub.showSettings()
                    }
                    .controlSize(.mini)
                }
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(store.vaultApps) { rec in
                            let running = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == rec.bundleId }
                            let icon = running?.icon ?? NSWorkspace.shared.icon(forFile: rec.appPath)
                            Button {
                                hub.unhideVaultApp(rec)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(nsImage: icon).resizable().frame(width: 24, height: 24)
                                    Text(rec.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white)
                                    Spacer()
                                    Text(running == nil ? "Launch" : (running!.isHidden ? "Unhide" : "Show"))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(Capsule().fill(Color.white.opacity(0.14)))
                                        .foregroundStyle(.white.opacity(0.9))
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.11, green: 0.12, blue: 0.15).opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
    }
}

struct CharactersTab: View {
    @ObservedObject var model: HubModel
    @ObservedObject var store: SettingsStore
    var hub: AppHub

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach($store.characters) { $rec in
                        CharacterRow(rec: $rec, hub: hub, canRemove: store.characters.first?.id != rec.id, tick: model.tick)
                    }
                }
                .padding(18)
            }
            Divider()
            HStack {
                Button { hub.addGhostBuddy() } label: { Label("Add Ghost Buddy", systemImage: "plus") }
                Button { hub.importCustomCharacter() } label: { Label("Import Custom Character (PNG)", systemImage: "photo") }
                Spacer()
            }
            .padding(14)
        }
    }
}

struct CharacterRow: View {
    @Binding var rec: CharacterRecord
    var hub: AppHub
    var canRemove: Bool
    var tick: Int

    var portrait: NSImage {
        if rec.kind == "custom", let img = CharacterRecord.loadCustomImage(rec) { return img }
        return hub.loadImage("ghost_preview_full")
    }

    var liveStatus: String {
        _ = tick
        return hub.characters.first { $0.record.id == rec.id }?.statusText ?? "—"
    }

    var body: some View {
        Card {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.gray.opacity(0.15))
                    Image(nsImage: portrait).resizable().interpolation(.high).scaledToFit().padding(4)
                }
                .frame(width: 54, height: 60)
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Name", text: $rec.name).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                    Text("\(rec.kind == "custom" ? "Imported PNG" : "Rigged Chibi Ghost") · \(liveStatus)")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Visible", isOn: $rec.visible).toggleStyle(.switch).controlSize(.small)
                if canRemove {
                    Button(role: .destructive) {
                        let id = rec.id
                        SettingsStore.shared.characters.removeAll { $0.id == id }
                    } label: { Image(systemName: "trash") }
                    .help("Remove this character")
                }
            }
            HStack {
                Text("Opens").font(.system(size: 12)).foregroundStyle(.secondary)
                Picker("", selection: $rec.targetMode) {
                    Text("Same as Connect Bot").tag("inherit")
                    Text("Grok Bot — Main").tag("grok")
                    Text("Custom URL").tag("url")
                    Text("Mac App").tag("app")
                }
                .labelsHidden()
                .frame(width: 190)
                if rec.targetMode == "url" {
                    TextField("claude:// or https://…", text: $rec.targetURL).textFieldStyle(.roundedBorder)
                }
                if rec.targetMode == "app" {
                    Text(rec.appPath.isEmpty ? "No app chosen" : FileManager.default.displayName(atPath: rec.appPath))
                        .font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                    Button("Choose App…") { hub.chooseApp { rec.appPath = $0 } }.controlSize(.small)
                }
                Spacer()
            }
        }
    }
}

// MARK: - Entry point

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppHub()
app.delegate = delegate
app.run()
