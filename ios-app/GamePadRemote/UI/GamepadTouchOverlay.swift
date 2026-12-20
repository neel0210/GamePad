import SwiftUI
import UIKit

/// Multi-touch UIKit overlay that tracks simultaneous touches with zero SwiftUI gesture lag
/// and draws crisp vector controls matching the Android GamePad Remote design.
public struct GamepadOverlayView: UIViewRepresentable {
    public let profile: ControllerProfileConfig
    public let editMode: Bool
    public let linkLost: Bool
    public let topInset: CGFloat
    public let deadZone: CGFloat
    public let sensitivity: CGFloat
    public let onPlacementMoved: (ControlElementId, CGFloat, CGFloat) -> Void
    public let onControlSelected: (ControlElementId) -> Void
    public let onButtonMaskChanged: (UInt32) -> Void
    public let onStickChanged: (Int16, Int16, Int16, Int16) -> Void
    public let onNdsTouch: (TouchEventPayload) -> Void
    public let onToggleFastForward: () -> Void
    public let onHaptic: () -> Void
    public let onUserInputSample: (UInt32) -> Void

    public func makeUIView(context: Context) -> GamepadTouchCanvasView {
        let view = GamepadTouchCanvasView()
        view.isMultipleTouchEnabled = true
        view.isExclusiveTouch = false
        view.backgroundColor = .clear
        return view
    }

    public func updateUIView(_ uiView: GamepadTouchCanvasView, context: Context) {
        uiView.profile = profile
        uiView.editMode = editMode
        uiView.linkLost = linkLost
        uiView.topInset = topInset
        uiView.deadZone = deadZone
        uiView.sensitivity = sensitivity
        uiView.onPlacementMoved = onPlacementMoved
        uiView.onControlSelected = onControlSelected
        uiView.onButtonMaskChanged = onButtonMaskChanged
        uiView.onStickChanged = onStickChanged
        uiView.onNdsTouch = onNdsTouch
        uiView.onToggleFastForward = onToggleFastForward
        uiView.onHaptic = onHaptic
        uiView.onUserInputSample = onUserInputSample
        uiView.syncStateAfterPropsChange()
    }
}

public final class GamepadTouchCanvasView: UIView {
    var profile: ControllerProfileConfig = ControllerProfileConfig(
        consoleType: .switch,
        placements: ControllerLayoutEngine.defaultPlacements(for: .switch)
    )
    var editMode = false
    var linkLost = false
    var topInset: CGFloat = 0
    var deadZone: CGFloat = 0.15
    var sensitivity: CGFloat = 1.0

    var onPlacementMoved: ((ControlElementId, CGFloat, CGFloat) -> Void)?
    var onControlSelected: ((ControlElementId) -> Void)?
    var onButtonMaskChanged: ((UInt32) -> Void)?
    var onStickChanged: ((Int16, Int16, Int16, Int16) -> Void)?
    var onNdsTouch: ((TouchEventPayload) -> Void)?
    var onToggleFastForward: (() -> Void)?
    var onHaptic: (() -> Void)?
    var onUserInputSample: ((UInt32) -> Void)?

    private var touchAssignments: [UITouch: ControlElementId] = [:]
    private var dpadMask: UInt32 = 0
    private var buttonsMask: UInt32 = 0
    private var lastSentMask: UInt32 = 0
    private var lx: Int16 = 0
    private var ly: Int16 = 0
    private var rx: Int16 = 0
    private var ry: Int16 = 0
    private var selectedControl: ControlElementId?

    private var isDimmed = false
    private var dimTimer: Timer?
    private var wasLinkLost = false

    private let bgSurface = UIColor(red: 0x15/255, green: 0x17/255, blue: 0x1C/255, alpha: 0.85)
    private let bgElevated = UIColor(red: 0x1C/255, green: 0x1F/255, blue: 0x26/255, alpha: 0.90)
    private let borderColor = UIColor(red: 0x2A/255, green: 0x2D/255, blue: 0x36/255, alpha: 1.0)
    private let accentRed = UIColor(red: 0xE5/255, green: 0x48/255, blue: 0x4D/255, alpha: 1.0)
    private let accentGold = UIColor(red: 0xD9/255, green: 0x9B/255, blue: 0x26/255, alpha: 1.0)
    private let accentBlue = UIColor(red: 0x5B/255, green: 0x9B/255, blue: 0xD5/255, alpha: 1.0)
    private let accentEmerald = UIColor(red: 0x1C/255, green: 0x9C/255, blue: 0x64/255, alpha: 1.0)
    private let textPrimary = UIColor(red: 0xF1/255, green: 0xF5/255, blue: 0xF9/255, alpha: 1.0)
    private let textSecondary = UIColor(red: 0x94/255, green: 0xA3/255, blue: 0xB8/255, alpha: 1.0)
    private let bgDeep = UIColor(red: 0x0E/255, green: 0x0F/255, blue: 0x12/255, alpha: 1.0)

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentMode = .redraw
        scheduleDimTimer()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        contentMode = .redraw
        scheduleDimTimer()
    }

    deinit {
        dimTimer?.invalidate()
    }

    func syncStateAfterPropsChange() {
        if linkLost && !wasLinkLost {
            clearAllInputs()
        }
        wasLinkLost = linkLost
        if editMode {
            isDimmed = false
            dimTimer?.invalidate()
        } else if dimTimer == nil {
            scheduleDimTimer()
        }
        setNeedsDisplay()
    }

    private func scheduleDimTimer() {
        dimTimer?.invalidate()
        guard !editMode else { return }
        isDimmed = false
        dimTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: false) { [weak self] _ in
            guard let self, !self.editMode else { return }
            self.isDimmed = true
            self.setNeedsDisplay()
        }
    }

    private func clearAllInputs() {
        touchAssignments.removeAll()
        dpadMask = 0
        buttonsMask = 0
        if lastSentMask != 0 {
            lastSentMask = 0
            onButtonMaskChanged?(0)
        }
        if lx != 0 || ly != 0 || rx != 0 || ry != 0 {
            lx = 0; ly = 0; rx = 0; ry = 0
            onStickChanged?(0, 0, 0, 0)
        }
        setNeedsDisplay()
    }

    private func effectivePlacements() -> [ControlPlacement] {
        ControllerLayoutEngine.applyMirrorOrLeftHanded(
            profile.placements,
            leftHanded: profile.leftHanded,
            mirrored: profile.mirrored
        )
    }

    private func computeLayoutMetrics() -> (width: CGFloat, layoutHeight: CGFloat, sizeScale: CGFloat) {
        let w = max(1, bounds.width)
        let lh = max(1, bounds.height - topInset)
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let previewScale: CGFloat = editMode ? max(0.45, min(1.0, bounds.height / (isPad ? 560.0 : 380.0))) : 1.0
        let responsive = ControllerLayoutEngine.responsiveControlScale(widthPt: w, layoutHeightPt: lh, isPad: isPad)
        let effectiveScale = editMode ? min(previewScale, responsive) : responsive
        return (w, lh, effectiveScale)
    }

    // MARK: - Touch Handling

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        scheduleDimTimer()
        let (w, lh, scale) = computeLayoutMetrics()
        let placements = effectivePlacements()

        for touch in touches {
            let pos = touch.location(in: self)
            if let hit = findHitControl(at: pos, placements: placements, width: w, layoutHeight: lh, sizeScale: scale) {
                touchAssignments[touch] = hit
                if editMode {
                    selectedControl = hit
                    onControlSelected?(hit)
                } else {
                    onHaptic?()
                    if hit == .fastForward {
                        onToggleFastForward?()
                    } else if hit == .ndsTouch {
                        sendNdsTouchEvent(action: TouchEventPayload.actionDown, touch: touch, pos: pos, placements: placements, width: w, layoutHeight: lh, sizeScale: scale)
                    }
                }
            }
        }
        recomputeAllActiveTouches(event: event, placements: placements, width: w, layoutHeight: lh, sizeScale: scale)
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        scheduleDimTimer()
        let (w, lh, scale) = computeLayoutMetrics()
        let placements = effectivePlacements()

        if editMode {
            for touch in touches {
                guard let id = touchAssignments[touch] else { continue }
                let pos = touch.location(in: self)
                let rawX = max(0.05, min(0.95, pos.x / w))
                let rawY = max(0.05, min(0.95, (pos.y - topInset) / lh))
                let nx = (rawX * 40.0).rounded() / 40.0
                let ny = (rawY * 40.0).rounded() / 40.0
                onPlacementMoved?(id, nx, ny)
            }
            setNeedsDisplay()
            return
        }

        for touch in touches {
            if touchAssignments[touch] == .ndsTouch {
                let pos = touch.location(in: self)
                sendNdsTouchEvent(action: TouchEventPayload.actionMove, touch: touch, pos: pos, placements: placements, width: w, layoutHeight: lh, sizeScale: scale)
            }
        }
        recomputeAllActiveTouches(event: event, placements: placements, width: w, layoutHeight: lh, sizeScale: scale)
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        handleTouchesFinished(touches, event: event, cancelled: false)
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        handleTouchesFinished(touches, event: event, cancelled: true)
    }

    private func handleTouchesFinished(_ touches: Set<UITouch>, event: UIEvent?, cancelled: Bool) {
        let (w, lh, scale) = computeLayoutMetrics()
        let placements = effectivePlacements()

        for touch in touches {
            if let prev = touchAssignments.removeValue(forKey: touch), !editMode, prev == .ndsTouch {
                let pid = UInt8(truncatingIfNeeded: ObjectIdentifier(touch).hashValue)
                let action = cancelled ? TouchEventPayload.actionCancel : TouchEventPayload.actionUp
                onNdsTouch?(TouchEventPayload(action: action, pointerId: pid, xNorm: 0, yNorm: 0))
            }
        }
        recomputeAllActiveTouches(event: event, placements: placements, width: w, layoutHeight: lh, sizeScale: scale)
    }

    private func sendNdsTouchEvent(
        action: UInt8,
        touch: UITouch,
        pos: CGPoint,
        placements: [ControlPlacement],
        width: CGFloat,
        layoutHeight: CGFloat,
        sizeScale: CGFloat
    ) {
        guard let p = placements.first(where: { $0.id == .ndsTouch }) else { return }
        let boxW = 210 * p.scale * sizeScale
        let boxH = 155 * p.scale * sizeScale
        let left = p.xNorm * width - boxW / 2
        let top = topInset + p.yNorm * layoutHeight - boxH / 2
        let xn = UInt16(max(0, min(65535, Int(((pos.x - left) / boxW) * 65535))))
        let yn = UInt16(max(0, min(65535, Int(((pos.y - top) / boxH) * 65535))))
        let pid = UInt8(truncatingIfNeeded: ObjectIdentifier(touch).hashValue)
        onNdsTouch?(TouchEventPayload(action: action, pointerId: pid, xNorm: xn, yNorm: yn))
    }

    private func recomputeAllActiveTouches(
        event: UIEvent?,
        placements: [ControlPlacement],
        width: CGFloat,
        layoutHeight: CGFloat,
        sizeScale: CGFloat
    ) {
        guard !editMode else {
            setNeedsDisplay()
            return
        }

        // Remove stale entries no longer active
        touchAssignments = touchAssignments.filter { touch, _ in
            touch.phase != .ended && touch.phase != .cancelled
        }

        var nextDpad: UInt32 = 0
        var nextButtons: UInt32 = 0
        var nextLx: Int16 = 0
        var nextLy: Int16 = 0
        var nextRx: Int16 = 0
        var nextRy: Int16 = 0

        for (touch, id) in touchAssignments {
            let pos = touch.location(in: self)
            guard let p = placements.first(where: { $0.id == id }) else { continue }
            let cx = p.xNorm * width
            let cy = topInset + p.yNorm * layoutHeight

            switch id {
            case .dpad:
                let radius = 64 * p.scale * sizeScale
                let dx = max(-1, min(1, (pos.x - cx) / radius))
                let dy = max(-1, min(1, (pos.y - cy) / radius))
                nextDpad |= ControllerLayoutEngine.resolveDpadMask(dx: dx, dy: dy, deadZone: max(0.15, deadZone))
            case .leftStick:
                let radius = 48 * p.scale * sizeScale
                let dx = (pos.x - cx) / radius
                let dy = (pos.y - cy) / radius
                (nextLx, nextLy) = ControllerLayoutEngine.applyRadialDeadZone(x: dx, y: dy, deadZone: deadZone, sensitivity: sensitivity)
            case .rightStick:
                let radius = 48 * p.scale * sizeScale
                let dx = (pos.x - cx) / radius
                let dy = (pos.y - cy) / radius
                (nextRx, nextRy) = ControllerLayoutEngine.applyRadialDeadZone(x: dx, y: dy, deadZone: deadZone, sensitivity: sensitivity)
            case .ndsTouch, .fastForward:
                break
            default:
                nextButtons |= id.buttonMask
            }
        }

        dpadMask = nextDpad
        buttonsMask = nextButtons
        if nextLx != lx || nextLy != ly || nextRx != rx || nextRy != ry {
            lx = nextLx; ly = nextLy; rx = nextRx; ry = nextRy
            onStickChanged?(lx, ly, rx, ry)
        }
        let rawMask = dpadMask | buttonsMask
        onUserInputSample?(rawMask)
        if rawMask != lastSentMask {
            lastSentMask = rawMask
            onButtonMaskChanged?(rawMask)
        }
        setNeedsDisplay()
    }

    private func findHitControl(
        at pos: CGPoint,
        placements: [ControlPlacement],
        width: CGFloat,
        layoutHeight: CGFloat,
        sizeScale: CGFloat
    ) -> ControlElementId? {
        var bestId: ControlElementId?
        var bestScore = CGFloat.greatestFiniteMagnitude

        for p in placements {
            let cx = p.xNorm * width
            let cy = topInset + p.yNorm * layoutHeight
            let normDist: CGFloat?

            if p.id == .ndsTouch {
                let halfW = 105 * p.scale * sizeScale
                let halfH = 77.5 * p.scale * sizeScale
                if abs(pos.x - cx) <= halfW && abs(pos.y - cy) <= halfH {
                    normDist = max(abs(pos.x - cx) / halfW, abs(pos.y - cy) / halfH)
                } else {
                    normDist = nil
                }
            } else if p.id.isPill {
                let base: CGFloat = (p.id == .start || p.id == .select) ? 50 : 60
                let halfW = (base * 1.45 * 0.5 + 10) * p.scale * sizeScale
                let halfH = (base * 0.68 * 0.5 + 12) * p.scale * sizeScale
                if abs(pos.x - cx) <= halfW && abs(pos.y - cy) <= halfH {
                    normDist = hypot((pos.x - cx) / halfW, (pos.y - cy) / halfH)
                } else {
                    normDist = nil
                }
            } else {
                let radius: CGFloat = (p.id == .dpad ? 56 : (p.id.isStick ? 58 : 42)) * p.scale * sizeScale
                let d = hypot(pos.x - cx, pos.y - cy)
                normDist = d <= radius ? (d / radius) : nil
            }

            if let nd = normDist {
                let score = nd + (p.id.isStick ? 0.12 : 0)
                if score < bestScore {
                    bestScore = score
                    bestId = p.id
                }
            }
        }
        return bestId
    }

    // MARK: - Drawing

    public override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let (w, lh, sizeScale) = computeLayoutMetrics()
        let compact = sizeScale < 0.88
        let placements = effectivePlacements()

        for p in placements {
            let size = ControllerLayoutEngine.controlSizePt(id: p.id, placementScale: p.scale, sizeScale: sizeScale)
            let center = CGPoint(x: p.xNorm * w, y: topInset + p.yNorm * lh)
            let frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
            let alpha = (isDimmed && !editMode) ? (p.opacity * 0.45) : p.opacity

            ctx.saveGState()
            ctx.setAlpha(alpha)

            switch p.id {
            case .leftStick:
                drawStick(ctx: ctx, frame: frame, offsetX: CGFloat(lx) / 32767.0, offsetY: CGFloat(ly) / 32767.0, pressed: lx != 0 || ly != 0)
            case .rightStick:
                drawStick(ctx: ctx, frame: frame, offsetX: CGFloat(rx) / 32767.0, offsetY: CGFloat(ry) / 32767.0, pressed: rx != 0 || ry != 0)
            case .dpad:
                drawDpad(ctx: ctx, frame: frame, mask: dpadMask)
            case .ndsTouch:
                drawTouchPad(ctx: ctx, frame: frame)
            default:
                let pressed = p.id.buttonMask != 0 && (buttonsMask & p.id.buttonMask) != 0
                drawButton(ctx: ctx, frame: frame, id: p.id, pressed: pressed, compact: compact)
            }

            if editMode && selectedControl == p.id {
                ctx.setStrokeColor(accentRed.cgColor)
                ctx.setLineWidth(2.0)
                ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.stroke(frame.insetBy(dx: -3, dy: -3))
            }

            ctx.restoreGState()
        }
    }

    private func drawStick(ctx: CGContext, frame: CGRect, offsetX: CGFloat, offsetY: CGFloat, pressed: Bool) {
        let r = min(frame.width, frame.height) / 2
        let center = CGPoint(x: frame.midX, y: frame.midY)

        ctx.setFillColor(bgSurface.cgColor)
        ctx.fillEllipse(in: frame)
        ctx.setStrokeColor((pressed ? accentGold : borderColor).cgColor)
        ctx.setLineWidth(pressed ? 2.0 : 1.5)
        ctx.strokeEllipse(in: frame)

        let maxTravel = r * 0.42
        let kx = center.x + max(-1, min(1, offsetX)) * maxTravel
        let ky = center.y + max(-1, min(1, offsetY)) * maxTravel
        let knobR = r * 0.48
        let knobRect = CGRect(x: kx - knobR, y: ky - knobR, width: knobR * 2, height: knobR * 2)
        ctx.setFillColor((pressed ? accentBlue.withAlphaComponent(0.35) : bgElevated).cgColor)
        ctx.fillEllipse(in: knobRect)
        ctx.setStrokeColor((pressed ? accentGold : textSecondary.withAlphaComponent(0.65)).cgColor)
        ctx.setLineWidth(1.6)
        ctx.strokeEllipse(in: knobRect)
    }

    private func drawDpad(ctx: CGContext, frame: CGRect, mask: UInt32) {
        let r = min(frame.width, frame.height) / 2
        let cx = frame.midX
        let cy = frame.midY
        let pressed = mask != 0

        ctx.setFillColor(bgSurface.cgColor)
        ctx.fillEllipse(in: frame)
        ctx.setStrokeColor((pressed ? accentGold : borderColor).cgColor)
        ctx.setLineWidth(pressed ? 2.0 : 1.5)
        ctx.strokeEllipse(in: frame)

        let armW = frame.width * 0.145
        let armL = frame.width * 0.39
        let cross = CGMutablePath()
        cross.move(to: CGPoint(x: cx - armW, y: cy - armL))
        cross.addLine(to: CGPoint(x: cx + armW, y: cy - armL))
        cross.addLine(to: CGPoint(x: cx + armW, y: cy - armW))
        cross.addLine(to: CGPoint(x: cx + armL, y: cy - armW))
        cross.addLine(to: CGPoint(x: cx + armL, y: cy + armW))
        cross.addLine(to: CGPoint(x: cx + armW, y: cy + armW))
        cross.addLine(to: CGPoint(x: cx + armW, y: cy + armL))
        cross.addLine(to: CGPoint(x: cx - armW, y: cy + armL))
        cross.addLine(to: CGPoint(x: cx - armW, y: cy + armW))
        cross.addLine(to: CGPoint(x: cx - armL, y: cy + armW))
        cross.addLine(to: CGPoint(x: cx - armL, y: cy - armW))
        cross.addLine(to: CGPoint(x: cx - armW, y: cy - armW))
        cross.closeSubpath()

        ctx.addPath(cross)
        ctx.setFillColor(bgElevated.cgColor)
        ctx.fillPath()
        ctx.addPath(cross)
        ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.16).cgColor)
        ctx.setLineWidth(1.2)
        ctx.strokePath()

        let pipR = r * 0.055
        let pipDist = armL * 0.72
        let pips: [(CGFloat, CGFloat, UInt32)] = [
            (cx, cy - pipDist, ButtonMask.dpadUp),
            (cx, cy + pipDist, ButtonMask.dpadDown),
            (cx - pipDist, cy, ButtonMask.dpadLeft),
            (cx + pipDist, cy, ButtonMask.dpadRight)
        ]
        for (px, py, bit) in pips {
            let active = (mask & bit) != 0
            ctx.setFillColor((active ? accentGold : UIColor.white.withAlphaComponent(0.24)).cgColor)
            ctx.fillEllipse(in: CGRect(x: px - pipR, y: py - pipR, width: pipR * 2, height: pipR * 2))
        }

        let centerR = r * 0.12
        ctx.setFillColor(bgDeep.cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - centerR, y: cy - centerR, width: centerR * 2, height: centerR * 2))
    }

    private func drawTouchPad(ctx: CGContext, frame: CGRect) {
        let path = UIBezierPath(roundedRect: frame, cornerRadius: 12)
        ctx.addPath(path.cgPath)
        ctx.setFillColor(bgSurface.withAlphaComponent(0.76).cgColor)
        ctx.fillPath()
        ctx.addPath(path.cgPath)
        ctx.setStrokeColor(borderColor.cgColor)
        ctx.setLineWidth(1.2)
        ctx.strokePath()
        drawCenteredText("Touch", in: frame, color: textSecondary, fontSize: 12)
    }

    private func drawButton(ctx: CGContext, frame: CGRect, id: ControlElementId, pressed: Bool, compact: Bool) {
        let accent: UIColor
        switch id {
        case .a: accent = accentRed
        case .b, .l3, .r3: accent = accentGold
        case .x: accent = accentBlue
        case .y: accent = accentEmerald
        default: accent = textPrimary
        }
        let isColored = [.a, .b, .x, .y, .l3, .r3].contains(id)
        let fill = pressed ? accent.withAlphaComponent(0.32) : bgElevated
        let stroke = pressed ? accent : (isColored ? accent.withAlphaComponent(0.55) : borderColor)

        if id.isPill {
            let path = UIBezierPath(roundedRect: frame, cornerRadius: 8)
            ctx.addPath(path.cgPath)
            ctx.setFillColor(fill.cgColor)
            ctx.fillPath()
            ctx.addPath(path.cgPath)
            ctx.setStrokeColor(stroke.cgColor)
            ctx.setLineWidth(pressed ? 1.8 : 1.0)
            ctx.strokePath()
        } else {
            ctx.setFillColor(fill.cgColor)
            ctx.fillEllipse(in: frame)
            ctx.setStrokeColor(stroke.cgColor)
            ctx.setLineWidth(pressed ? 1.8 : 1.0)
            ctx.strokeEllipse(in: frame)
        }

        let labelColor: UIColor = pressed ? .white : (isColored ? accent : textPrimary)
        drawCenteredText(id.label, in: frame, color: labelColor, fontSize: compact ? 9.5 : 12.0)
    }

    private func drawCenteredText(_ text: String, in rect: CGRect, color: UIColor, fontSize: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let drawRect = CGRect(
            x: rect.midX - size.width / 2,
            y: rect.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        (text as NSString).draw(in: drawRect, withAttributes: attrs)
    }
}
