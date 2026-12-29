import AppKit
import QuartzCore

/// On-demand click-through shooting FX window. Created ONLY when a shot fires and deallocated after 0.30s.
final class ShotFXWindow {
    private static var activePanels: [NSPanel] = []

    static func fire(muzzle: NSPoint, angleRad: CGFloat, facing: CGFloat) {
        let w: CGFloat = 240
        let h: CGFloat = 140
        let dx = cos(angleRad) * facing
        let dy = -sin(angleRad)
        let origin = NSPoint(x: muzzle.x - w * 0.5 + dx * 70, y: muzzle.y - h * 0.5 + dy * 70)

        let panel = NSPanel(
            contentRect: NSRect(origin: origin, size: NSSize(width: w, height: h)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = NSView(frame: NSRect(origin: .zero, size: NSSize(width: w, height: h)))
        view.wantsLayer = true
        guard let root = view.layer else { return }

        let localStart = CGPoint(x: muzzle.x - origin.x, y: muzzle.y - origin.y)
        let localEnd = CGPoint(x: localStart.x + dx * 130, y: localStart.y + dy * 130)

        // Tracer line
        let tracer = CAShapeLayer()
        let tp = CGMutablePath()
        tp.move(to: localStart)
        tp.addLine(to: localEnd)
        tracer.path = tp
        tracer.strokeColor = NSColor(srgbRed: 1.0, green: 0.85, blue: 0.32, alpha: 0.95).cgColor
        tracer.lineWidth = 3.0
        tracer.lineCap = .round
        root.addSublayer(tracer)

        // Muzzle flash star
        let flash = CAShapeLayer()
        flash.path = CGPath(ellipseIn: CGRect(x: localStart.x - 10, y: localStart.y - 10, width: 20, height: 20), transform: nil)
        flash.fillColor = NSColor(srgbRed: 1.0, green: 0.95, blue: 0.65, alpha: 0.95).cgColor
        root.addSublayer(flash)

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1.0
        fade.toValue = 0.0
        fade.duration = 0.24
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        tracer.add(fade, forKey: "fade")
        flash.add(fade, forKey: "fade")

        panel.contentView = view
        panel.orderFrontRegardless()
        activePanels.append(panel)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            panel.orderOut(nil)
            panel.close()
            activePanels.removeAll { $0 === panel }
        }
    }
}
