import AppKit
import QuartzCore

final class RigView: NSView {
    private let stageLayer = CALayer()
    private let bodyLayer = CALayer()
    private let oppositeCup = CALayer()
    private var layered = false
    private var boneLayers: [CALayer] = []
    private var viewBox = CGRect(x: 0, y: 0, width: 200, height: 240)
    private var currentRig: OpaquePointer?

    var onMouseDownEvent: ((NSEvent) -> Void)?
    var onMouseDraggedEvent: ((NSEvent) -> Void)?
    var onMouseUpEvent: ((NSEvent) -> Void)?
    var onRightMouseDownEvent: ((NSEvent) -> Void)?
    var onMouseMovedEvent: ((NSEvent, Bool) -> Void)?

    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        stageLayer.isGeometryFlipped = true
        stageLayer.anchorPoint = .zero
        stageLayer.position = .zero
        stageLayer.backgroundColor = NSColor.clear.cgColor
        layer?.addSublayer(stageLayer)
        stageLayer.addSublayer(bodyLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let r = currentRig {
            eb_rig_free(r)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea {
            removeTrackingArea(ta)
        }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func mouseDown(with event: NSEvent) { onMouseDownEvent?(event) }
    override func mouseDragged(with event: NSEvent) { onMouseDraggedEvent?(event) }
    override func mouseUp(with event: NSEvent) { onMouseUpEvent?(event) }
    override func rightMouseDown(with event: NSEvent) { onRightMouseDownEvent?(event) }
    override func mouseEntered(with event: NSEvent) { onMouseMovedEvent?(event, true) }
    override func mouseMoved(with event: NSEvent) { onMouseMovedEvent?(event, true) }
    override func mouseExited(with event: NSEvent) { onMouseMovedEvent?(event, false) }

    override func layout() {
        super.layout()
        updateStageScale()
    }

    private func updateStageScale() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stageLayer.bounds = bounds
        stageLayer.position = .zero
        let sx = bounds.width / max(viewBox.width, 1)
        let sy = bounds.height / max(viewBox.height, 1)
        let s = min(sx, sy)
        let tx = (bounds.width - viewBox.width * s) * 0.5 - viewBox.minX * s
        let ty = (bounds.height - viewBox.height * s) * 0.5 - viewBox.minY * s
        stageLayer.sublayerTransform = CATransform3DConcat(
            CATransform3DMakeScale(s, s, 1),
            CATransform3DMakeTranslation(tx, ty, 0)
        )
        bodyLayer.position = CGPoint(x: viewBox.midX, y: viewBox.midY)
        CATransaction.commit()
    }

    private struct ParsedGradient {
        let info: EbGradientInfo
        let stops: [EbGradStop]
    }

    private struct BoneShape {
        let info: EbShapeInfo
        let path: CGPath
    }

    @discardableResult
    func loadSVG(path: String) -> Bool {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)), !data.isEmpty else {
            return false
        }
        let rigPtr: OpaquePointer? = data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return nil }
            return eb_rig_load_svg(base, raw.count)
        }
        guard let rig = rigPtr else { return false }

        if let old = currentRig {
            eb_rig_free(old)
        }
        currentRig = rig

        var vx: Float = 0, vy: Float = 0, vw: Float = 200, vh: Float = 240
        eb_rig_viewbox(rig, &vx, &vy, &vw, &vh)
        viewBox = CGRect(x: CGFloat(vx), y: CGFloat(vy), width: CGFloat(vw), height: CGFloat(vh))

        var pivots: [CGPoint] = []
        for b in 0..<Int(EB_BONE_COUNT) {
            var px: Float = 0, py: Float = 0
            eb_rig_bone_pivot(rig, UInt8(b), &px, &py)
            pivots.append(CGPoint(x: CGFloat(px), y: CGFloat(py)))
        }

        // Load SVG gradients
        var gradients: [ParsedGradient] = []
        let gradCount = eb_rig_gradient_count(rig)
        for gIdx in 0..<gradCount {
            var gInfo = EbGradientInfo()
            guard eb_rig_gradient_info(rig, gIdx, &gInfo) else { continue }
            var stopPtr: UnsafePointer<EbGradStop>?
            var stopLen: UInt32 = 0
            var stops: [EbGradStop] = []
            if eb_rig_gradient_stops(rig, gIdx, &stopPtr, &stopLen), let sp = stopPtr, stopLen > 0 {
                for s in 0..<Int(stopLen) {
                    stops.append(sp[s])
                }
            }
            gradients.append(ParsedGradient(info: gInfo, stops: stops))
        }

        // Bucket shapes per bone
        var perBoneShapes: [[BoneShape]] = Array(repeating: [], count: Int(EB_BONE_COUNT))
        let count = eb_rig_shape_count(rig)
        for idx in 0..<count {
            var info = EbShapeInfo()
            guard eb_rig_shape_info(rig, idx, &info) else { continue }
            var cmdPtr: UnsafePointer<EbPathCmd>?
            var cmdLen: UInt32 = 0
            guard eb_rig_shape_cmds(rig, idx, &cmdPtr, &cmdLen), let ptr = cmdPtr, cmdLen > 0 else { continue }

            let bIdx = min(Int(info.bone_id), Int(EB_BONE_COUNT) - 1)
            let piv = pivots[bIdx]
            let cgPath = Self.buildCGPath(cmds: ptr, count: Int(cmdLen), offsetX: -piv.x, offsetY: -piv.y)
            perBoneShapes[bIdx].append(BoneShape(info: info, path: cgPath))
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        bodyLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        bodyLayer.bounds = CGRect(origin: .zero, size: viewBox.size)
        bodyLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        bodyLayer.position = CGPoint(x: viewBox.midX, y: viewBox.midY)

        boneLayers = (0..<Int(EB_BONE_COUNT)).map { _ in
            let l = CALayer()
            l.anchorPoint = .zero
            l.bounds = .zero
            return l
        }

        let pPelvis = pivots[Int(EB_BONE_PELVIS)]
        let pTorso = pivots[Int(EB_BONE_TORSO)]
        let pHead = pivots[Int(EB_BONE_HEAD)]

        // Build nested bone tree in draw order (back to front)
        let pelvisL = boneLayers[Int(EB_BONE_PELVIS)]
        pelvisL.position = CGPoint(x: pPelvis.x - viewBox.minX, y: pPelvis.y - viewBox.minY)
        bodyLayer.addSublayer(pelvisL)

        let pelvisArt = Self.renderBoneLayer(shapes: perBoneShapes[Int(EB_BONE_PELVIS)], pivot: pPelvis, gradients: gradients)
        if let pa = pelvisArt { pelvisL.addSublayer(pa) }

        let legBackL = boneLayers[Int(EB_BONE_LEG_BACK)]
        legBackL.position = CGPoint(x: pivots[Int(EB_BONE_LEG_BACK)].x - pPelvis.x,
                                    y: pivots[Int(EB_BONE_LEG_BACK)].y - pPelvis.y)
        if let la = Self.renderBoneLayer(shapes: perBoneShapes[Int(EB_BONE_LEG_BACK)], pivot: pivots[Int(EB_BONE_LEG_BACK)], gradients: gradients) {
            legBackL.addSublayer(la)
        }
        pelvisL.addSublayer(legBackL)

        let legFrontL = boneLayers[Int(EB_BONE_LEG_FRONT)]
        legFrontL.position = CGPoint(x: pivots[Int(EB_BONE_LEG_FRONT)].x - pPelvis.x,
                                     y: pivots[Int(EB_BONE_LEG_FRONT)].y - pPelvis.y)
        if let la = Self.renderBoneLayer(shapes: perBoneShapes[Int(EB_BONE_LEG_FRONT)], pivot: pivots[Int(EB_BONE_LEG_FRONT)], gradients: gradients) {
            legFrontL.addSublayer(la)
        }
        pelvisL.addSublayer(legFrontL)

        let torsoL = boneLayers[Int(EB_BONE_TORSO)]
        torsoL.position = CGPoint(x: pTorso.x - pPelvis.x, y: pTorso.y - pPelvis.y)
        pelvisL.addSublayer(torsoL)

        let armBackL = boneLayers[Int(EB_BONE_ARM_BACK)]
        armBackL.position = CGPoint(x: pivots[Int(EB_BONE_ARM_BACK)].x - pTorso.x,
                                    y: pivots[Int(EB_BONE_ARM_BACK)].y - pTorso.y)
        if let aa = Self.renderBoneLayer(shapes: perBoneShapes[Int(EB_BONE_ARM_BACK)], pivot: pivots[Int(EB_BONE_ARM_BACK)], gradients: gradients) {
            armBackL.addSublayer(aa)
        }
        torsoL.addSublayer(armBackL)

        if let ta = Self.renderBoneLayer(shapes: perBoneShapes[Int(EB_BONE_TORSO)], pivot: pTorso, gradients: gradients) {
            torsoL.addSublayer(ta)
        }

        let headL = boneLayers[Int(EB_BONE_HEAD)]
        headL.position = CGPoint(x: pHead.x - pTorso.x, y: pHead.y - pTorso.y)
        if let ha = Self.renderBoneLayer(shapes: perBoneShapes[Int(EB_BONE_HEAD)], pivot: pHead, gradients: gradients) {
            headL.addSublayer(ha)
        }
        torsoL.addSublayer(headL)

        func attach(_ id: Int32, to parent: CALayer, relativeTo origin: CGPoint) -> CALayer {
            let i = Int(id)
            let node = boneLayers[i]
            node.position = CGPoint(x: pivots[i].x - origin.x, y: pivots[i].y - origin.y)
            if let art = Self.renderBoneLayer(shapes: perBoneShapes[i], pivot: pivots[i], gradients: gradients) {
                node.addSublayer(art)
            }
            parent.addSublayer(node)
            return node
        }
        layered = !perBoneShapes[Int(EB_BONE_MASK)].isEmpty
        let mask = attach(EB_BONE_MASK, to: headL, relativeTo: pHead)
        _ = attach(EB_BONE_BAND, to: headL, relativeTo: pHead)
        let cup = attach(EB_BONE_CUP, to: headL, relativeTo: pHead)
        oppositeCup.removeFromSuperlayer()
        oppositeCup.sublayers = nil
        if let art = cup.sublayers?.first {
            let copy = CALayer()
            copy.frame = art.frame
            copy.contents = art.contents
            copy.contentsScale = art.contentsScale
            oppositeCup.addSublayer(copy)
            headL.addSublayer(oppositeCup)
        }
        let eyesL = boneLayers[Int(EB_BONE_EYES)]
        eyesL.position = CGPoint(x: pivots[Int(EB_BONE_EYES)].x - pHead.x,
                                 y: pivots[Int(EB_BONE_EYES)].y - pHead.y)
        if let ea = Self.renderBoneLayer(shapes: perBoneShapes[Int(EB_BONE_EYES)], pivot: pivots[Int(EB_BONE_EYES)], gradients: gradients) {
            eyesL.addSublayer(ea)
        }
        (layered ? mask : headL).addSublayer(eyesL)

        let armFrontL = boneLayers[Int(EB_BONE_ARM_FRONT)]
        armFrontL.position = CGPoint(x: pivots[Int(EB_BONE_ARM_FRONT)].x - pTorso.x,
                                     y: pivots[Int(EB_BONE_ARM_FRONT)].y - pTorso.y)
        if let af = Self.renderBoneLayer(shapes: perBoneShapes[Int(EB_BONE_ARM_FRONT)], pivot: pivots[Int(EB_BONE_ARM_FRONT)], gradients: gradients) {
            armFrontL.addSublayer(af)
        }
        torsoL.addSublayer(armFrontL)
        let square = attach(EB_BONE_SQUARE_HOLD, to: torsoL, relativeTo: pTorso)
        square.opacity = 0

        updateStageScale()
        CATransaction.commit()
        return true
    }

    /// Rasterizes one SVG bone's vector paths + linear/radial gradients ONCE at load time into a crisp 3x Retina GPU CALayer texture.
    /// Zero PNGs on disk, 100% pure SVG code, animated purely on the GPU via CATransform3D!
    private static func renderBoneLayer(shapes: [BoneShape], pivot: CGPoint, gradients: [ParsedGradient]) -> CALayer? {
        guard !shapes.isEmpty else { return nil }

        var unionRect = CGRect.null
        for s in shapes {
            let bb = s.path.boundingBoxOfPath
            if bb.isNull || bb.isInfinite { continue }
            let pad = s.info.has_stroke ? CGFloat(s.info.stroke_width) * 0.65 + 2.0 : 2.0
            unionRect = unionRect.union(bb.insetBy(dx: -pad, dy: -pad))
        }
        guard !unionRect.isNull, unionRect.width > 0.5, unionRect.height > 0.5 else { return nil }

        let bounds = CGRect(
            x: floor(unionRect.minX),
            y: floor(unionRect.minY),
            width: ceil(unionRect.maxX) - floor(unionRect.minX),
            height: ceil(unionRect.maxY) - floor(unionRect.minY)
        )
        let renderScale: CGFloat = 3.0
        let pxW = max(1, Int(ceil(bounds.width * renderScale)))
        let pxH = max(1, Int(ceil(bounds.height * renderScale)))

        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.interpolationQuality = .high

        // Map SVG bone-local coords (Y-down) into CGContext (Y-up) so CALayer in flipped stageLayer displays upright!
        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: renderScale, y: -renderScale)
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)

        for s in shapes {
            let info = s.info

            // 1. Fill (gradient or solid)
            if info.has_fill {
                ctx.saveGState()
                ctx.addPath(s.path)
                if info.fill_grad_idx >= 0, Int(info.fill_grad_idx) < gradients.count {
                    let g = gradients[Int(info.fill_grad_idx)]
                    ctx.clip()
                    ctx.setAlpha(CGFloat(info.fill_a))
                    drawGradient(ctx: ctx, grad: g, shapeBounds: s.path.boundingBoxOfPath, pivot: pivot, cs: cs)
                } else {
                    ctx.setFillColor(red: CGFloat(info.fill_r), green: CGFloat(info.fill_g), blue: CGFloat(info.fill_b), alpha: CGFloat(info.fill_a))
                    ctx.fillPath()
                }
                ctx.restoreGState()
            }

            // 2. Stroke
            if info.has_stroke {
                ctx.saveGState()
                ctx.addPath(s.path)
                ctx.setStrokeColor(red: CGFloat(info.stroke_r), green: CGFloat(info.stroke_g), blue: CGFloat(info.stroke_b), alpha: CGFloat(info.stroke_a))
                ctx.setLineWidth(CGFloat(info.stroke_width))
                switch info.line_cap {
                case 1: ctx.setLineCap(.round)
                case 2: ctx.setLineCap(.square)
                default: ctx.setLineCap(.butt)
                }
                switch info.line_join {
                case 1: ctx.setLineJoin(.round)
                case 2: ctx.setLineJoin(.bevel)
                default: ctx.setLineJoin(.miter)
                }
                ctx.strokePath()
                ctx.restoreGState()
            }
        }

        guard let cgImg = ctx.makeImage() else { return nil }
        let artLayer = CALayer()
        artLayer.anchorPoint = .zero
        artLayer.frame = bounds
        artLayer.contents = cgImg
        artLayer.contentsScale = renderScale
        artLayer.magnificationFilter = .linear
        artLayer.minificationFilter = .trilinear
        return artLayer
    }

    private static func drawGradient(ctx: CGContext, grad: ParsedGradient, shapeBounds: CGRect, pivot: CGPoint, cs: CGColorSpace) {
        guard !grad.stops.isEmpty else { return }
        var comps: [CGFloat] = []
        var locs: [CGFloat] = []
        comps.reserveCapacity(grad.stops.count * 4)
        locs.reserveCapacity(grad.stops.count)
        for st in grad.stops {
            comps.append(CGFloat(st.r))
            comps.append(CGFloat(st.g))
            comps.append(CGFloat(st.b))
            comps.append(CGFloat(st.a))
            locs.append(CGFloat(st.offset))
        }
        guard let cgGrad = CGGradient(colorSpace: cs, colorComponents: comps, locations: locs, count: locs.count) else { return }
        let opts: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]

        if grad.info.kind == UInt8(EB_GRAD_LINEAR) {
            let p1: CGPoint
            let p2: CGPoint
            if grad.info.user_space {
                p1 = CGPoint(x: CGFloat(grad.info.x1) - pivot.x, y: CGFloat(grad.info.y1) - pivot.y)
                p2 = CGPoint(x: CGFloat(grad.info.x2) - pivot.x, y: CGFloat(grad.info.y2) - pivot.y)
            } else {
                p1 = CGPoint(x: shapeBounds.minX + shapeBounds.width * CGFloat(grad.info.x1),
                             y: shapeBounds.minY + shapeBounds.height * CGFloat(grad.info.y1))
                p2 = CGPoint(x: shapeBounds.minX + shapeBounds.width * CGFloat(grad.info.x2),
                             y: shapeBounds.minY + shapeBounds.height * CGFloat(grad.info.y2))
            }
            ctx.drawLinearGradient(cgGrad, start: p1, end: p2, options: opts)
        } else {
            let cx: CGFloat, cy: CGFloat, fx: CGFloat, fy: CGFloat, rad: CGFloat
            if grad.info.user_space {
                cx = CGFloat(grad.info.x1) - pivot.x
                cy = CGFloat(grad.info.y1) - pivot.y
                fx = CGFloat(grad.info.x2) - pivot.x
                fy = CGFloat(grad.info.y2) - pivot.y
                rad = CGFloat(grad.info.r)
                ctx.drawRadialGradient(cgGrad, startCenter: CGPoint(x: fx, y: fy), startRadius: 0, endCenter: CGPoint(x: cx, y: cy), endRadius: max(rad, 0.5), options: opts)
            } else {
                // objectBoundingBox radial gradient (elliptical scaling matching SVG spec!)
                ctx.saveGState()
                ctx.translateBy(x: shapeBounds.minX, y: shapeBounds.minY)
                ctx.scaleBy(x: max(shapeBounds.width, 0.5), y: max(shapeBounds.height, 0.5))
                ctx.drawRadialGradient(
                    cgGrad,
                    startCenter: CGPoint(x: CGFloat(grad.info.x2), y: CGFloat(grad.info.y2)),
                    startRadius: 0,
                    endCenter: CGPoint(x: CGFloat(grad.info.x1), y: CGFloat(grad.info.y1)),
                    endRadius: max(CGFloat(grad.info.r), 0.01),
                    options: opts
                )
                ctx.restoreGState()
            }
        }
    }

    func applyFrame(_ frame: EbFrameOut) {
        guard boneLayers.count == Int(EB_BONE_COUNT) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let yaw = CGFloat(frame.yaw)
        let side: CGFloat = yaw < 0 ? -1 : 1
        let profile = abs(yaw)
        // Swap near/far body artwork at center. The hood stays in screen space.
        bodyLayer.transform = CATransform3DMakeScale(side, 1, 1)

        withUnsafePointer(to: frame.bones) { tuplePtr in
            tuplePtr.withMemoryRebound(to: EbBonePose.self, capacity: Int(EB_BONE_COUNT)) { poses in
                for i in 0..<Int(EB_BONE_COUNT) {
                    let p = poses[i]
                    var t = CATransform3DIdentity
                    if p.tx != 0 || p.ty != 0 {
                        t = CATransform3DTranslate(t, CGFloat(p.tx), CGFloat(p.ty), 0)
                    }
                    if p.rot != 0 {
                        t = CATransform3DRotate(t, CGFloat(p.rot), 0, 0, 1)
                    }
                    if p.sx != 1 || p.sy != 1 {
                        t = CATransform3DScale(t, CGFloat(p.sx), CGFloat(p.sy), 1)
                    }
                    boneLayers[i].transform = t
                }
            }
        }

        if layered {
            let head = boneLayers[Int(EB_BONE_HEAD)]
            head.transform = CATransform3DScale(head.transform, side * (0.97 + 0.03 * profile), 1, 1)
            let mask = boneLayers[Int(EB_BONE_MASK)]
            mask.transform = CATransform3DMakeTranslation(11 * (yaw - 1), 0, 0)
            // The mask remains in screen space when the body faces left.
            let eyes = boneLayers[Int(EB_BONE_EYES)]
            var gaze = eyes.transform
            gaze.m41 *= side
            eyes.transform = gaze
            let band = boneLayers[Int(EB_BONE_BAND)]
            band.transform = CATransform3DMakeScale(side, 1, 1)
            // Share one earcup texture. The receding cup passes behind the hood.
            for (cup, direction) in [(boneLayers[Int(EB_BONE_CUP)], CGFloat(1)), (oppositeCup, CGFloat(-1))] {
                let depth = yaw * direction
                let width = 0.68 + 0.32 * depth
                let center = 85 - 7 * depth
                cup.transform = CATransform3DScale(
                    CATransform3DMakeTranslation(direction * (78 * width - center), 0, 0),
                    direction * width, 1, 1)
                cup.opacity = Float(min(1, max(0, 1 + depth * 2)))
                cup.zPosition = depth < -0.12 ? -1 : 1
            }
            let weapon = boneLayers[Int(EB_BONE_ARM_FRONT)]
            let sleeve = boneLayers[Int(EB_BONE_ARM_BACK)]
            let square = boneLayers[Int(EB_BONE_SQUARE_HOLD)]
            let blend = min(1, max(0, (profile - 0.16) / 0.45))
            let reach = 0.55 + 0.45 * profile
            weapon.transform = CATransform3DScale(weapon.transform, reach, 1, 1)
            sleeve.transform = weapon.transform
            sleeve.opacity = Float(blend)
            weapon.opacity = Float(blend)
            square.opacity = Float(1 - blend)
            square.transform = CATransform3DMakeTranslation(12 * profile, 0, 0)
            for id in [EB_BONE_LEG_BACK, EB_BONE_LEG_FRONT] {
                let leg = boneLayers[Int(id)]
                leg.transform = CATransform3DScale(
                    CATransform3DTranslate(leg.transform, -2 * (1 - profile), 0, 0),
                    0.84 + 0.16 * profile, 1, 1)
            }
        }

        CATransaction.commit()
    }

    private static func buildCGPath(cmds: UnsafePointer<EbPathCmd>, count: Int, offsetX: CGFloat, offsetY: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for i in 0..<count {
            let c = cmds[i]
            switch c.kind {
            case UInt8(EB_CMD_MOVE):
                path.move(to: CGPoint(x: CGFloat(c.x1) + offsetX, y: CGFloat(c.y1) + offsetY))
            case UInt8(EB_CMD_LINE):
                path.addLine(to: CGPoint(x: CGFloat(c.x1) + offsetX, y: CGFloat(c.y1) + offsetY))
            case UInt8(EB_CMD_QUAD):
                path.addQuadCurve(
                    to: CGPoint(x: CGFloat(c.x2) + offsetX, y: CGFloat(c.y2) + offsetY),
                    control: CGPoint(x: CGFloat(c.x1) + offsetX, y: CGFloat(c.y1) + offsetY)
                )
            case UInt8(EB_CMD_CUBIC):
                path.addCurve(
                    to: CGPoint(x: CGFloat(c.x3) + offsetX, y: CGFloat(c.y3) + offsetY),
                    control1: CGPoint(x: CGFloat(c.x1) + offsetX, y: CGFloat(c.y1) + offsetY),
                    control2: CGPoint(x: CGFloat(c.x2) + offsetX, y: CGFloat(c.y2) + offsetY)
                )
            case UInt8(EB_CMD_CLOSE):
                path.closeSubpath()
            default:
                break
            }
        }
        return path
    }
}
