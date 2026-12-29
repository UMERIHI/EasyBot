import AppKit
import ScreenCaptureKit
import UniformTypeIdentifiers

private final class RingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private struct WheelApp {
    let item: VaultItem
    let icon: NSImage
    let running: Bool
    let path: String?
    let windows: [LiveWindowInfo]
}

private final class WheelView: NSView {
    enum Target: Equatable {
        case hub, settings, vault, pin, outside
        case app(Int), window(Int, Int), closeWindow(Int, Int)
    }
    var action: ((Target, NSEvent) -> Void)?
    var apps: [WheelApp] = [] {
        didSet { cardCache = nil }
    }
    var drawer = true
    var vaultCount = 0
    var vaultLocked = false
    private var parentIndex: Int?
    private var target = Target.hub
    var direction: CGFloat = 1
    var inner: CGFloat = 196
    var granted = false
    var bandCount: Int {
        let n = apps.count
        if n <= 12 { return 1 }
        if n <= 28 { return 2 }
        if n <= 48 { return 3 }
        return min(6, 4 + (n - 49) / 24)
    }
    private let bandStride: CGFloat = 86
    var outer: CGFloat { inner + 82 + CGFloat(bandCount - 1) * bandStride }
    var extraSpace: CGFloat = 0
    var radius: CGFloat { outer + 292 + extraSpace }
    var leftAngle = CGFloat.pi
    var rightAngle: CGFloat = 0
    var recording = false
    var safeRect = NSRect.zero
    private var previews: [CGWindowID: (image: NSImage, time: TimeInterval)] = [:]
    private var captureTask: Task<Void, Never>?

    private let cardW: CGFloat = 216
    private let cardH: CGFloat = 152

    func clearPreviews() {
        captureTask?.cancel()
        captureTask = nil
        previews.removeAll()
        cardCache = nil
        needsDisplay = true
    }

    private func loadPreviews() {
        captureTask?.cancel()
        guard #available(macOS 14, *), recording, let i = parentIndex, i < apps.count else { return }
        let now = ProcessInfo.processInfo.systemUptime
        previews = previews.filter { now - $0.value.time < 4 }
        let cards = fanCards(i)
        let displayWidth = cards.first?.box.width ?? cardW
        let backing = max(1, window?.backingScaleFactor ?? 2)
        // Keep full-size cards at their existing Retina resolution; smaller cards need fewer pixels.
        let captureRatio = displayWidth >= cardW ? 1 : min(1, displayWidth / cardW * backing / 2)
        let captureWidth = max(1, 408 * captureRatio)
        let captureHeight = max(1, 236 * captureRatio)
        let ids = cards.compactMap { slot -> (CGWindowID, pid_t)? in
            guard case .window(_, let j) = slot.target, j < apps[i].windows.count else { return nil }
            let info = apps[i].windows[j]
            guard let id = info.windowID, previews[id] == nil else { return nil }
            return (id, info.pid)
        }
        guard !ids.isEmpty else { return }
        captureTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled, let content = try? await SCShareableContent.excludingDesktopWindows(
                true, onScreenWindowsOnly: false) else { return }
            for (id, pid) in ids {
                if Task.isCancelled { return }
                guard let window = content.windows.first(where: {
                    $0.windowID == id && $0.owningApplication?.processID == pid
                }), window.frame.width > 0, window.frame.height > 0 else { continue }
                let filter = SCContentFilter(desktopIndependentWindow: window)
                let config = SCStreamConfiguration()
                let scale = min(captureWidth / window.frame.width, captureHeight / window.frame.height)
                config.width = max(1, Int(window.frame.width * scale))
                config.height = max(1, Int(window.frame.height * scale))
                config.showsCursor = false
                config.ignoreShadowsSingleWindow = true
                guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter,
                    configuration: config), !Task.isCancelled else { continue }
                self?.previews[id] = (NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)), ProcessInfo.processInfo.systemUptime)
                self?.needsDisplay = true
            }
        }
    }

    private var center: NSPoint { NSPoint(x: bounds.midX, y: direction > 0 ? 0 : bounds.height) }
    var hubOffset: CGFloat = 0
    var fanLeft = CGFloat.pi
    var fanRight: CGFloat = 0
    private var hub: NSRect {
        NSRect(x: center.x + hubOffset - 88, y: center.y + direction * (inner - 60) - 34, width: 176, height: 68)
    }
    private let accent = NSColor(calibratedRed: 0.42, green: 0.91, blue: 1, alpha: 1)
    private struct AppGeometry {
        let angle: CGFloat
        let step: CGFloat
        let lo: CGFloat
        let hi: CGFloat
        let band: Int
    }

    private func geometry(_ i: Int) -> AppGeometry {
        let bands = bandCount
        let n = apps.count
        var remaining = n
        var start = 0
        func mid(_ b: Int) -> CGFloat { inner + CGFloat(b) * bandStride + 41 }
        for b in 0..<bands {
            var weight: CGFloat = 0
            for k in b..<bands { weight += mid(k) }
            let count = b == bands - 1 ? remaining : Int((CGFloat(remaining) * mid(b) / weight).rounded())
            if i < start + count || b == bands - 1 {
                let lo = inner + CGFloat(b) * bandStride
                let step = (leftAngle - rightAngle) / CGFloat(max(1, count))
                return AppGeometry(angle: leftAngle - (CGFloat(i - start) + 0.5) * step,
                                   step: step, lo: lo, hi: lo + 82, band: b)
            }
            start += count
            remaining -= count
        }
        return AppGeometry(angle: .pi / 2, step: .pi, lo: inner, hi: inner + 82, band: 0)
    }
    private func angle(_ i: Int) -> CGFloat { direction * geometry(i).angle }
    private func point(_ a: CGFloat, _ r: CGFloat) -> NSPoint {
        NSPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
    }

    private func appIndex(at angle: CGFloat, radius r: CGFloat) -> Int {
        let band = r < inner ? 0 : min(bandCount - 1, max(0, Int((r - inner) / bandStride)))
        var nearest = -1
        var distance = CGFloat.greatestFiniteMagnitude
        for i in apps.indices {
            let g = geometry(i)
            guard g.band == band else { continue }
            let d = abs(g.angle - angle)
            if d <= g.step / 2 + 0.000001 { return i }
            if d < distance { distance = d; nearest = i }
        }
        return nearest
    }

    private var controls: [(Target, String)] {
        var buttons: [(Target, String)] = [
            (.settings, "gearshape.fill"),
            (.vault, vaultLocked ? "lock.fill" : "lock.open.fill"),
        ]
        if drawer { buttons.append((.pin, "plus")) }
        return buttons
    }

    private func buttonCenter(_ i: Int) -> NSPoint {
        NSPoint(x: hub.midX + (CGFloat(i) - CGFloat(controls.count - 1) / 2) * 34, y: hub.minY + 16)
    }

    private struct CardSlot {
        let target: Target
        let box: NSRect
    }

    private func closeRect(for box: NSRect) -> NSRect {
        NSRect(x: box.maxX - 27, y: box.maxY - 27, width: 21, height: 21)
    }

    private var cardCache: (app: Int, slots: [CardSlot])?
    var panelExpansion: ((CGFloat) -> Void)?

    private func separate(_ a: NSRect, _ b: NSRect, _ gap: CGFloat) -> Bool {
        a.maxX + gap <= b.minX || b.maxX + gap <= a.minX ||
        a.maxY + gap <= b.minY || b.maxY + gap <= a.minY
    }

    private func packCards(_ n: Int, anchor: CGFloat, width w: CGFloat, height h: CGFloat) -> [NSRect] {
        let vis = safeRect.isEmpty ? bounds.insetBy(dx: 8, dy: 8) : safeRect
        // Work in local coordinates where positive y points away from Ghost.
        let minX = vis.minX - center.x
        let minY = direction > 0 ? vis.minY - center.y : center.y - vis.maxY
        let maxX = minX + vis.width - w
        let maxY = minY + vis.height - h
        guard n > 0, maxX >= minX, maxY >= minY else { return [] }
        let ring = outer + 10
        var candidates: [(rect: NSRect, cost: CGFloat)] = []

        func distance(_ r: NSRect) -> CGFloat {
            hypot(max(r.minX, min(0, r.maxX)), max(r.minY, min(0, r.maxY)))
        }
        func add(_ x: CGFloat, _ y: CGFloat) {
            guard x >= minX - 0.01, x <= maxX + 0.01, y >= minY - 0.01, y <= maxY + 0.01 else { return }
            let r = NSRect(x: x, y: y, width: w, height: h)
            let d = distance(r)
            guard d >= ring else { return }
            let cx = r.midX, cy = r.midY
            let a = atan2(max(0, cy), cx)
            // Keep cards near the hovered app while filling each arc before moving outward.
            let cost = (d - ring) * 0.85 + abs(a - anchor) * 155
            candidates.append((r, cost))
        }

        // Concentric arcs, each card sitting as close as possible to the app ring.
        let reach = hypot(max(abs(minX), abs(minX + vis.width)), max(abs(minY), abs(minY + vis.height))) + hypot(w, h)
        for k in 0...48 {
            let a = CGFloat(k) * .pi / 48
            let ca = cos(a), sa = sin(a)
            var lo = outer
            var hi = outer + hypot(w, h) + 10
            for _ in 0..<10 {
                let m = (lo + hi) / 2
                if distance(NSRect(x: m * ca - w / 2, y: m * sa - h / 2, width: w, height: h)) >= ring {
                    hi = m
                } else { lo = m }
            }
            let rowStep = max((abs(ca) * (w + 8) + abs(sa) * (h + 8)) * 0.86, min(w, h) * 0.8)
            var r = hi
            while r <= reach {
                add(r * ca - w / 2, r * sa - h / 2)
                r += rowStep
            }
        }
        candidates.sort { $0.cost < $1.cost }

        var placed: [NSRect] = []
        func take(_ r: NSRect) {
            if placed.allSatisfy({ separate(r, $0, 8) }) { placed.append(r) }
        }
        for c in candidates {
            take(c.rect)
            if placed.count == n { break }
        }

        // Aligned rows fill any remaining space, including screen edges and corners.
        if placed.count < n {
            candidates.removeAll(keepingCapacity: true)
            let cols = max(1, Int(ceil((maxX - minX) / max(20, (w + 8) / 2))))
            let rows = max(1, Int(ceil((maxY - minY) / max(20, (h + 8) / 2))))
            for ix in 0...cols {
                for iy in 0...rows {
                    add(minX + (maxX - minX) * CGFloat(ix) / CGFloat(cols),
                        minY + (maxY - minY) * CGFloat(iy) / CGFloat(rows))
                }
            }
            candidates.sort { $0.cost < $1.cost }
            for c in candidates {
                take(c.rect)
                if placed.count == n { break }
            }
        }

        // Present windows from left to right along the fan.
        placed.sort {
            let a = atan2($0.midY, $0.midX), b = atan2($1.midY, $1.midX)
            return a != b ? a > b : $0.midY < $1.midY
        }
        return placed.map { r in
            NSRect(x: center.x + r.minX,
                   y: direction > 0 ? center.y + r.minY : center.y - r.maxY,
                   width: r.width, height: r.height)
        }
    }

    private func cardHeight(_ width: CGFloat) -> CGFloat {
        if width == cardW { return cardH }
        if width == 150 { return 106 }
        return (width * cardH / cardW).rounded()
    }

    private func computeCards(_ i: Int, allowExpansion: Bool) -> [CardSlot] {
        let n = apps[i].windows.count
        guard n > 0 else { return [] }
        let anchor = geometry(i).angle
        var slots: [NSRect] = []
        let preferred: [CGFloat] = [216, 204, 192, 180, 170, 160, 150]

        func attempt(_ widths: [CGFloat]) -> Bool {
            for w in widths {
                let result = packCards(n, anchor: anchor, width: w, height: cardHeight(w))
                if result.count == n { slots = result; return true }
            }
            return false
        }

        var fitted = attempt([216])
        if !fitted { fitted = attempt(Array(preferred.dropFirst())) }
        if !fitted && allowExpansion, let expand = panelExpansion {
            for extra: CGFloat in [140, 280, 420, 600, 800, 1100, 1500] where extra > extraSpace {
                let old = extraSpace
                expand(extra)
                if extraSpace <= old { break }
                let minimum = packCards(n, anchor: anchor, width: 150, height: 106)
                if minimum.count == n {
                    slots = minimum
                    fitted = true
                    if attempt(Array(preferred.dropLast())) == false {
                        slots = minimum
                    }
                    break
                }
            }
        }
        if !fitted {
            var w: CGFloat = 138
            while w >= 30 {
                if attempt([w]) { fitted = true; break }
                w -= 12
            }
        }
        // Extremely large numbers: continue reducing rather than hiding any windows.
        if !fitted {
            var w: CGFloat = 28
            while w >= 4 {
                if attempt([w]) { break }
                w /= 2
            }
        }
        return slots.enumerated().map { j, box in CardSlot(target: .window(i, j), box: box) }
    }

    private func fanCards(_ i: Int) -> [CardSlot] {
        guard i >= 0, i < apps.count else { return [] }
        if let cache = cardCache, cache.app == i { return cache.slots }
        let slots = computeCards(i, allowExpansion: true)
        cardCache = (i, slots)
        return slots
    }

    func invalidateLayout() { cardCache = nil }
    func releaseCardLayout() { cardCache = nil; extraSpace = 0 }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited,
            .activeAlways, .inVisibleRect], owner: self))
    }
    override var needsPanelToBecomeKey: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) { track(event) }
    override func mouseEntered(with event: NSEvent) { track(event) }
    override func mouseExited(with event: NSEvent) { reset() }
    override func mouseDown(with event: NSEvent) { track(event); action?(target, event) }
    override func rightMouseDown(with event: NSEvent) { mouseDown(with: event) }
    override func otherMouseDown(with event: NSEvent) { action?(.outside, event) }

    func reset() {
        captureTask?.cancel()
        parentIndex = nil
        target = .hub
        toolTip = nil
        needsDisplay = true
    }

    func restoringParent(_ body: () -> Void) {
        let previous = parentIndex
        let previousTarget = target
        body()
        parentIndex = previous
        target = previousTarget
    }

    func refreshHover() {
        guard let window else { return }
        track(convert(window.mouseLocationOutsideOfEventStream, from: nil), click: false)
    }

    func keepParentAndReloadPreviews() {
        if let i = parentIndex, i < apps.count {
            if apps[i].windows.isEmpty {
                parentIndex = nil
                target = .hub
            } else {
                loadPreviews()
            }
        } else {
            parentIndex = nil
            target = .hub
        }
        needsDisplay = true
    }

    private func track(_ event: NSEvent) {
        track(convert(event.locationInWindow, from: nil), click: event.type == .leftMouseDown || event.type == .rightMouseDown)
    }

    private func track(_ p: NSPoint, click: Bool) {
        let dx = p.x - center.x, dy = p.y - center.y
        let r = hypot(dx, dy), a = atan2(dy, dx)
        let previous = parentIndex
        var hit = Target.outside
        guard bounds.contains(p) else { reset(); return }

        if hub.contains(p) {
            parentIndex = nil
            hit = .hub
            for i in controls.indices {
                let b = buttonCenter(i)
                if hypot(p.x - b.x, p.y - b.y) <= 15 { hit = controls[i].0 }
            }
        } else if dy * direction >= 0 && !apps.isEmpty {
            if let i = parentIndex, i < apps.count,
               let slot = fanCards(i).first(where: { $0.box.contains(p) }) {
                if case .window(let ai, let wi) = slot.target, closeRect(for: slot.box).contains(p) {
                    hit = .closeWindow(ai, wi)
                } else {
                    hit = slot.target
                }
            } else if abs(a) >= rightAngle && abs(a) <= leftAngle && r <= outer && (r >= inner || (!click && r > 24)) {
                let i = appIndex(at: abs(a), radius: r)
                if i >= 0 {
                    parentIndex = i
                    hit = .app(i)
                } else {
                    parentIndex = nil
                }
            } else if !click && r > outer && r <= radius + 40 && parentIndex != nil {
                return
            } else {
                parentIndex = nil
            }
        } else {
            parentIndex = nil
        }

        // Update tooltip for disabled close button or vault button
        switch hit {
        case .closeWindow:
            toolTip = granted ? "Close this window" : "Enable Accessibility in Settings to close windows"
        case .vault:
            toolTip = "Open Hidden Vault"
        case .settings:
            toolTip = "EasyBot Settings"
        case .app(let i) where i < apps.count:
            toolTip = apps.count > 8 ? apps[i].item.appName : nil
        default:
            toolTip = nil
        }

        if previous != parentIndex { cardCache = nil; loadPreviews() }
        if target != hit || previous != parentIndex {
            target = hit
            needsDisplay = true
        }
    }

    private func wedge(_ a: CGFloat, _ width: CGFloat, _ inner: CGFloat, _ outer: CGFloat, _ active: Bool) {
        let half = (width / 2 - min(0.007, width * 0.04)) * 180 / .pi
        let mid = a * 180 / .pi
        let path = NSBezierPath()
        path.appendArc(withCenter: center, radius: outer, startAngle: mid - half, endAngle: mid + half)
        let rim = path.copy() as! NSBezierPath
        path.appendArc(withCenter: center, radius: inner, startAngle: mid + half, endAngle: mid - half, clockwise: true)
        path.close()
        (active ? NSColor(calibratedRed: 0.08, green: 0.39, blue: 0.49, alpha: 0.94)
                : NSColor(calibratedWhite: 0.08, alpha: 0.84)).setFill()
        path.fill()
        NSColor.black.withAlphaComponent(0.72).setStroke()
        path.stroke()
        (active ? accent : NSColor.white.withAlphaComponent(0.26)).setStroke()
        rim.lineWidth = active ? 3 : 0.8
        rim.stroke()
    }

    private func label(_ value: String, _ p: NSPoint, _ width: CGFloat, _ size: CGFloat, _ color: NSColor = .white) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let rect = NSRect(x: p.x - width / 2, y: p.y - size * 0.65, width: width, height: size * 1.35)
        (value as NSString).draw(in: rect, withAttributes: [.paragraphStyle: style,
            .font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: color])
    }

    private func disc(_ p: NSPoint, _ radius: CGFloat, _ color: NSColor) {
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        if apps.isEmpty {
            wedge(direction * (leftAngle + rightAngle) / 2, leftAngle - rightAngle, inner, outer, false)
            label(drawer ? "Pin an app with +" : "No open windows", point(direction * .pi / 2, inner + 42), 180, 12)
        }
        for (i, app) in apps.enumerated() {
            let g = geometry(i)
            let a = direction * g.angle
            wedge(a, g.step, g.lo, g.hi, parentIndex == i)
            let mid = (g.lo + g.hi) / 2
            let p = point(a, mid)
            let arcWidth = mid * g.step
            let compact = arcWidth >= 88 ? 1 : max(0.64, sqrt(max(0, arcWidth) / 88))
            let iconSize = (30 * compact).rounded()
            let labelWidth = min(58, max(34, arcWidth - 6))
            let fontSize = max(8.5, 10 * max(0.85, compact))
            let iconY = p.y + (compact == 1 ? 6 : 4)
            let iconRect = NSRect(x: p.x - iconSize / 2, y: iconY - iconSize / 2, width: iconSize, height: iconSize)
            app.icon.draw(in: iconRect)
            var labelPoint = NSPoint(x: p.x, y: iconRect.minY - fontSize * 0.75 - 1)
            var fittedWidth = labelWidth
            if compact < 1 {
                // Find the horizontal space inside this wedge, then truncate with an ellipsis.
                func inside(_ x: CGFloat, _ y: CGFloat) -> Bool {
                    let dx = x - center.x, dy = (y - center.y) * direction
                    let rad = hypot(dx, dy)
                    return rad >= g.lo + 2 && rad <= g.hi - 2 &&
                        abs(atan2(dy, dx) - g.angle) <= g.step / 2 - 0.006
                }
                func extent(_ sign: CGFloat) -> CGFloat {
                    var d: CGFloat = 0
                    while d < 40 {
                        let x = labelPoint.x + sign * (d + 2)
                        if !inside(x, labelPoint.y) ||
                           !inside(x, labelPoint.y - fontSize * 0.35) ||
                           !inside(x, labelPoint.y + fontSize * 0.35) { break }
                        d += 2
                    }
                    return d
                }
                let l = extent(-1), r = extent(1)
                if l + r >= 20 {
                    let natural = ceil((app.item.appName as NSString).size(withAttributes:
                        [.font: NSFont.systemFont(ofSize: fontSize, weight: .semibold)]).width) + 4
                    fittedWidth = min(l + r, max(20, natural))
                    let minCenter = p.x - l + fittedWidth / 2
                    let maxCenter = p.x + r - fittedWidth / 2
                    labelPoint.x = min(maxCenter, max(minCenter, p.x))
                }
            }
            label(app.item.appName, labelPoint, fittedWidth, fontSize)
            if app.running { disc(NSPoint(x: p.x - iconSize / 2 + 1, y: iconY - iconSize / 2 + 4), 3 * max(0.8, compact), .systemGreen) }
            if !app.windows.isEmpty {
                let badgeRadius = max(6.5, 8 * compact)
                let b = NSPoint(x: p.x + iconSize / 2, y: iconRect.maxY - 5 * compact)
                disc(b, badgeRadius, .systemIndigo)
                label(String(app.windows.count), b, badgeRadius * 2, max(8, 9 * compact))
            }
        }
        var title = drawer ? "App Drawer" : "Open Windows"
        var detail = apps.isEmpty ? (drawer ? "Pin with +" : "No windows") : "Click to switch"
        if target == .vault {
            title = "Hidden Vault"
            detail = vaultCount == 0 ? "Empty · Click to open" : "\(vaultCount) item\(vaultCount == 1 ? "" : "s") · Click to unlock"
        } else if target == .settings {
            title = "Settings"
            detail = "Modes, Vault & Permissions"
        }
        if let i = parentIndex, i < apps.count {
            let app = apps[i], count = app.windows.count
            title = app.item.appName
            detail = count == 0 ? "Launch" : "\(count) window" + (count == 1 ? "" : "s")
            for slot in fanCards(i) {
                let box = slot.box
                let path = NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12)
                NSColor(white: 0.10, alpha: 0.97).setFill()
                path.fill()
                let isCardHovered: Bool
                switch (slot.target, target) {
                case (.window(let a1, let w1), .window(let a2, let w2)) where a1 == a2 && w1 == w2:
                    isCardHovered = true
                case (.window(let a1, let w1), .closeWindow(let a2, let w2)) where a1 == a2 && w1 == w2:
                    isCardHovered = true
                default:
                    isCardHovered = false
                }
                (isCardHovered ? accent : NSColor(white: 0.34, alpha: 0.9)).setStroke()
                path.lineWidth = isCardHovered ? 2.2 : 1.2
                path.stroke()

                guard case let .window(_, j) = slot.target, j < app.windows.count else {
                    continue
                }
                let info = app.windows[j]
                let fade: CGFloat = info.dimmed ? 0.45 : 1
                if isCardHovered {
                    if case .closeWindow = target {
                        title = granted ? "Close Window" : "Accessibility Required"
                        detail = granted ? info.title : "Enable Accessibility to close"
                    } else {
                        title = info.title
                        detail = app.item.appName
                    }
                }

                // Preview area inside the bigger card
                let previewArea = NSRect(x: box.minX + 8, y: box.minY + 28, width: box.width - 16, height: box.height - 36)
                let previewBg = NSBezierPath(roundedRect: previewArea, xRadius: 7, yRadius: 7)
                NSColor(white: 0.05, alpha: 0.95).setFill()
                previewBg.fill()

                if let id = info.windowID, let image = previews[id]?.image {
                    let k = min(previewArea.width / image.size.width, previewArea.height / image.size.height)
                    let w = image.size.width * k, h = image.size.height * k
                    let dest = NSRect(x: previewArea.midX - w / 2, y: previewArea.midY - h / 2, width: w, height: h)
                    NSGraphicsContext.saveGraphicsState()
                    previewBg.addClip()
                    image.draw(in: dest, from: .zero, operation: .sourceOver, fraction: fade)
                    NSGraphicsContext.restoreGraphicsState()
                    app.icon.draw(in: NSRect(x: box.minX + 10, y: box.minY + 30, width: 24, height: 24), from: .zero, operation: .sourceOver, fraction: fade)
                } else {
                    app.icon.draw(in: NSRect(x: previewArea.midX - 24, y: previewArea.midY - 24, width: 48, height: 48), from: .zero, operation: .sourceOver, fraction: fade)
                }

                // Card title bar
                label(info.title, NSPoint(x: box.midX, y: box.minY + 14), box.width - 18, 11.5)

                // Close (x) button on hover (top-right corner)
                if isCardHovered {
                    let cr = closeRect(for: box)
                    let isCloseHover: Bool
                    if case .closeWindow(let ai, let wi) = target, ai == i, wi == j {
                        isCloseHover = true
                    } else {
                        isCloseHover = false
                    }
                    let bgColor: NSColor
                    if !granted {
                        bgColor = NSColor(white: 0.25, alpha: 0.55)
                    } else if isCloseHover {
                        bgColor = NSColor.systemRed
                    } else {
                        bgColor = NSColor(white: 0.14, alpha: 0.88)
                    }
                    bgColor.setFill()
                    NSBezierPath(ovalIn: cr).fill()
                    NSColor.white.withAlphaComponent(granted ? 0.5 : 0.2).setStroke()
                    let ring = NSBezierPath(ovalIn: cr)
                    ring.lineWidth = 1
                    ring.stroke()
                    label("×", NSPoint(x: cr.midX, y: cr.midY + 0.5), cr.width, 13,
                          granted ? .white : NSColor.white.withAlphaComponent(0.35))
                }
            }
        }

        // Hub
        NSColor(white: 0.06, alpha: 0.96).setFill()
        NSBezierPath(roundedRect: hub, xRadius: 18, yRadius: 18).fill()
        label(title, NSPoint(x: hub.midX, y: hub.maxY - 12), 160, 12)
        label((drawer ? "1 ⇄  " : "2 ⇄  ") + detail, NSPoint(x: hub.midX, y: hub.maxY - 27), 160, 10, accent)

        for (i, button) in controls.enumerated() {
            let b = buttonCenter(i)
            let isHover = (target == button.0)
            let fill: NSColor
            if isHover {
                fill = accent
            } else if button.0 == .vault && vaultLocked {
                fill = NSColor.systemOrange
            } else {
                fill = NSColor(white: 0.28, alpha: 1)
            }
            disc(b, 13, fill)
            let icon = NSImage(systemSymbolName: button.1, accessibilityDescription: nil)
            let iconRect = NSRect(x: b.x - 7, y: b.y - 7, width: 14, height: 14)
            icon?.draw(in: iconRect)

            if button.0 == .vault && vaultCount > 0 {
                let badgePt = NSPoint(x: b.x + 10, y: b.y + 9)
                disc(badgePt, 7, vaultLocked ? .systemRed : .systemIndigo)
                label(String(vaultCount), badgePt, 14, 8.5)
            }
        }
    }
}

final class QuickPanelController {
    private let panel = RingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
    private let wheel = WheelView(frame: .zero)
    private var cached: [LiveAppGroup] = []
    private var icons: [String: NSImage] = [:]
    private var generation = 0
    private var loading = false
    weak var botPanel: NSPanel?
    var onBotClick: ((NSEvent) -> Void)?
    private(set) var isOpen = false
    private var monitors: [Any] = []
    private var mode = ClickActionMode.appDrawer
    private var anchor = NSRect.zero
    private let vault = VaultManager.shared
    private let store = SettingsStore.shared
    var onOpenSettings: (() -> Void)?
    var onOpenVault: (() -> Void)?
    var onVisibility: ((Bool) -> Void)?

    func toggle(anchoredTo rect: NSRect) {
        if isOpen { close() }
        else { open(mode: store.settings.clickMode, anchoredTo: rect) }
    }

    func close() {
        guard isOpen else { return }
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        isOpen = false
        generation += 1
        wheel.releaseCardLayout()
        wheel.clearPreviews()
        panel.orderOut(nil)
        cached = []
        wheel.apps = []
        icons = icons.filter { key, _ in store.settings.pinnedApps.contains { $0.appPath == key } }
        panel.contentView = nil
        panel.setFrame(NSRect(x: 0, y: 0, width: 1, height: 1), display: false)
        onVisibility?(false)
    }

    init() {
        let p = panel
        p.isReleasedWhenClosed = false
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.acceptsMouseMovedEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = wheel
        wheel.appearance = NSAppearance(named: .darkAqua)
        wheel.action = { [weak self, weak wheel] target, event in
            guard let wheel else { return }
            self?.handle(target, event, wheel)
        }
        cacheIcons()
        wheel.panelExpansion = { [weak self, weak wheel] extra in
            guard let self, let wheel else { return }
            self.expandPanel(extra, wheel: wheel)
        }
    }

    func cacheIcons() {
        for pin in store.settings.pinnedApps where icons[pin.appPath] == nil {
            icons[pin.appPath] = NSWorkspace.shared.icon(forFile: pin.appPath)
        }
    }

    func layout(around rect: NSRect) {
        wheel.extraSpace = 0
        anchor = rect
        let c = NSPoint(x: rect.midX, y: rect.midY)
        guard let screen = (NSScreen.screens.first { $0.frame.contains(c) } ?? NSScreen.main)?.visibleFrame else { return }
        let above = screen.maxY - c.y, below = c.y - screen.minY
        let half = rect.height / 2
        let left = c.x - screen.minX, right = screen.maxX - c.x
        let vertical = max(above, below)
        let fit = min(vertical / 565, (vertical - half) / 465)
        let scale = max(0.62, min(1, fit, max(left, right) / 565))
        wheel.hubOffset = max(90 - left / scale, min(0, right / scale - 90))
        let corner = 90 + abs(wheel.hubOffset)
        wheel.inner = max(184, half / scale + 98, hypot(rect.width / 2, half) / scale + 5,
                          (corner * corner + 24 * 24) / 48)
        layoutScale = scale
        layoutScreen = screen
        laidOutBands = wheel.bandCount
        applyFrame()
    }

    private var layoutScale: CGFloat = 1
    private var layoutScreen = NSRect.zero
    private var laidOutBands = 1
    private var preserveLayoutHover = false

    private func expandPanel(_ extra: CGFloat, wheel: WheelView) {
        let c = NSPoint(x: anchor.midX, y: anchor.midY)
        let screen = layoutScreen
        let vertical = wheel.direction > 0 ? screen.maxY - c.y : c.y - screen.minY
        let horizontal = max(c.x - screen.minX, screen.maxX - c.x)
        // Don't grow the panel beyond the usable screen area.
        let limit = max(wheel.outer + 292, max(vertical, horizontal) / layoutScale)
        let wanted = min(limit, wheel.outer + 292 + extra)
        let actual = max(0, wanted - wheel.outer - 292)
        guard actual > wheel.extraSpace + 1 else { return }
        wheel.extraSpace = actual
        preserveLayoutHover = true
        applyFrame()
        preserveLayoutHover = false
    }

    private func applyFrame() {
        let scale = layoutScale
        let c = NSPoint(x: anchor.midX, y: anchor.midY)
        let screen = layoutScreen
        let above = screen.maxY - c.y, below = c.y - screen.minY
        let left = c.x - screen.minX, right = screen.maxX - c.x
        let span = wheel.radius + 4
        let r = span * scale
        func inset(_ space: CGFloat, _ radius: CGFloat) -> CGFloat {
            acos(max(0, min(1, space / (scale * radius))))
        }
        wheel.leftAngle = .pi - inset(left, wheel.outer + 4)
        wheel.rightAngle = inset(right, wheel.outer + 4)
        wheel.fanLeft = .pi - inset(left, span)
        wheel.fanRight = inset(right, span)
        if !preserveLayoutHover { wheel.direction = above >= r || above >= below ? 1 : -1 }
        if !preserveLayoutHover { wheel.reset() }
        wheel.invalidateLayout()
        let y = wheel.direction > 0 ? c.y : c.y - r
        panel.setFrame(NSRect(x: c.x - r, y: y, width: 2 * r, height: r), display: false)
        wheel.bounds = NSRect(x: 0, y: 0, width: 2 * span, height: span)

        // Exact visible screen rectangle in wheel.bounds coordinates so cards never clip off-screen
        let visMinX = max(8, span - left / scale + 8)
        let visMaxX = min(2 * span - 8, span + right / scale - 8)
        let visMinY: CGFloat
        let visMaxY: CGFloat
        if wheel.direction > 0 {
            visMinY = 8
            visMaxY = min(span - 8, above / scale - 8)
        } else {
            visMinY = max(8, span - below / scale + 8)
            visMaxY = span - 8
        }
        wheel.safeRect = NSRect(x: visMinX, y: visMinY, width: max(0, visMaxX - visMinX), height: max(0, visMaxY - visMinY))
        wheel.needsDisplay = true
    }

    func refreshAccess() {
        let granted = vault.hasAccessibility()
        let recording = CGPreflightScreenCaptureAccess()
        wheel.vaultCount = store.settings.vaultItems.count
        wheel.vaultLocked = vault.locked
        guard granted != wheel.granted || recording != wheel.recording else {
            if isOpen { wheel.needsDisplay = true }
            return
        }
        wheel.recording = recording
        wheel.clearPreviews()
        wheel.granted = granted
        cached = []
        if isOpen { reload(wheel); fetch() }
    }

    private func fetch(preserveParent: Bool = false) {
        generation += 1
        guard !loading else { return }
        loading = true
        let request = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let groups = VaultManager.shared.listOpenAppsAndWindows()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.loading = false
                guard self.isOpen else { return }
                guard request == self.generation else { self.fetch(preserveParent: preserveParent); return }
                self.cached = groups
                if !self.showingMenu {
                    self.reload(self.wheel, preserveParent: preserveParent)
                    self.wheel.refreshHover()
                }
            }
        }
    }

    func open(mode: ClickActionMode, anchoredTo rect: NSRect) {
        close()
        self.mode = mode
        if panel.contentView !== wheel { panel.contentView = wheel }
        cacheIcons()
        layout(around: rect)
        refreshAccess()
        reload(wheel)
        isOpen = true
        panel.makeKeyAndOrderFront(nil)
        onVisibility?(true)
        fetch()
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in self?.close() }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [clicks, .keyDown], handler: { [weak self] event in
            guard let self, self.isOpen else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 { self.close(); return nil }
            } else if event.type == .leftMouseDown && self.anchor.contains(NSEvent.mouseLocation) && !self.showingMenu {
                if event.window === self.panel {
                    self.close()
                    self.onBotClick?(event)
                    return nil
                }
                if event.window === self.botPanel { return event }
            } else if event.window !== self.panel && !self.showingMenu {
                self.close()
            }
            return event
        }) { monitors.append(local) }
    }

    private var showingMenu = false
    private func reload(_ wheel: WheelView, preserveParent: Bool = false) {
        let groups = Dictionary(grouping: cached, by: { $0.bundleId })
        let apps: [WheelApp]
        wheel.drawer = mode == .appDrawer
        wheel.vaultCount = store.settings.vaultItems.count
        wheel.vaultLocked = vault.locked
        if wheel.drawer {
            apps = store.settings.pinnedApps.map { pin in
                let live = groups[pin.bundleId] ?? []
                return WheelApp(item: .app(name: pin.name, bundleId: pin.bundleId),
                                icon: live.first?.icon ?? icons[pin.appPath] ?? NSWorkspace.shared.icon(forFile: pin.appPath),
                                running: !live.isEmpty, path: pin.appPath, windows: live.flatMap(\.windows))
            }
        } else {
            apps = groups.values.compactMap { group -> WheelApp? in
                let windows = group.flatMap(\.windows)
                guard let app = group.first, !windows.isEmpty else { return nil }
                return WheelApp(item: .app(name: app.appName, bundleId: app.bundleId),
                                icon: app.icon, running: true, path: nil, windows: windows)
            }.sorted { $0.item.appName.localizedCaseInsensitiveCompare($1.item.appName) == .orderedAscending }
        }
        wheel.apps = apps
        if laidOutBands != wheel.bandCount || wheel.extraSpace > 0 {
            // Keep the parent app when closing a window refreshes the list.
            if preserveParent {
                layoutPreservingHover()
            } else {
                layout(around: anchor)
            }
        }
        if preserveParent {
            wheel.keepParentAndReloadPreviews()
        } else {
            wheel.reset()
        }
    }

    private func layoutPreservingHover() {
        wheel.restoringParent {
            let previousDirection = wheel.direction
            preserveLayoutHover = true
            layout(around: anchor)
            preserveLayoutHover = false
            wheel.direction = previousDirection
        }
    }

    private func handle(_ target: WheelView.Target, _ event: NSEvent, _ wheel: WheelView) {
        if target == .outside { close(); return }
        if event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
            let menu = NSMenu()
            func add(_ title: String, _ selector: Selector, _ object: Any? = nil) {
                let row = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
                row.target = self
                row.representedObject = object
            }
            func membership(_ item: VaultItem, _ name: String, _ window: LiveWindowInfo? = nil) {
                let member = store.settings.vaultItems.contains { $0.id == item.id }
                let remove = window == nil ? "Remove App from Vault" : "Remove Window from Vault"
                add(member ? remove : "Hide \(name) in Vault", #selector(toggleItem(_:)), (item, window))
            }
            switch target {
            case .app(let i):
                let item = wheel.apps[i].item
                membership(item, "App")
                add("Hide Vault Now", #selector(hideVaultNow))
                add("Open Hidden Vault…", #selector(openVaultMenu))
                if wheel.drawer { add("Unpin App", #selector(unpin(_:)), item.bundleId) }
            case .window(let i, let j), .closeWindow(let i, let j):
                let app = wheel.apps[i], window = app.windows[j]
                membership(vault.candidate(window, siblings: app.windows), "This Window", window)
                membership(app.item, "Whole App")
            case .hub, .vault:
                add("Hide Vault Now", #selector(hideVaultNow))
                add("Open Hidden Vault…", #selector(openVaultMenu))
            default: return
            }
            showingMenu = true
            NSMenu.popUpContextMenu(menu, with: event, for: wheel)
            showingMenu = false
            if isOpen { reload(wheel) }
            return
        }
        switch target {
        case .hub:
            mode = wheel.drawer ? .openWindows : .appDrawer
            store.update { $0.clickMode = mode }
            reload(wheel)
        case .vault:
            close()
            onOpenVault?()
        case .settings:
            close()
            onOpenSettings?()
        case .pin:
            pin()
        case .app(let i):
            let app = wheel.apps[i]
            close()
            if app.windows.isEmpty, let path = app.path {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
            } else { vault.focusApp(bundleId: app.item.bundleId) }
        case .window(let i, let j):
            let window = wheel.apps[i].windows[j]
            close()
            vault.focus(window)
        case .closeWindow(let i, let j):
            guard wheel.granted, i < wheel.apps.count, j < wheel.apps[i].windows.count else { return }
            let window = wheel.apps[i].windows[j]
            if vault.closeWindow(window) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
                    guard let self, self.isOpen else { return }
                    self.fetch(preserveParent: true)
                }
            }
        case .outside:
            close()
        }
    }

    @objc private func hideVaultNow() {
        close()
        vault.hideVaultItems()
    }

    @objc private func openVaultMenu() {
        close()
        onOpenVault?()
    }

    @objc private func unpin(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        store.update { $0.pinnedApps.removeAll { $0.bundleId == id } }
    }

    @objc private func toggleItem(_ sender: NSMenuItem) {
        guard let (item, window) = sender.representedObject as? (VaultItem, LiveWindowInfo?) else { return }
        vault.toggle(item, window: window)
    }

    private func pin() {
        close()
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.application]
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        guard picker.runModal() == .OK, let url = picker.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        store.update {
            $0.pinnedApps.removeAll { $0.bundleId == id }
            $0.pinnedApps.insert(PinnedAppEntry(name: url.deletingPathExtension().lastPathComponent,
                                               bundleId: id, appPath: url.path), at: 0)
        }
        cacheIcons()
        open(mode: .appDrawer, anchoredTo: botPanel?.frame ?? anchor)
    }
}
