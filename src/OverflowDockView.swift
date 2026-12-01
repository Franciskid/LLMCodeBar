import AppKit
import QuartzCore

/// Compact representation of an account card used by the scrolled-out overflow dock.
struct OverflowAccountSummary {
    let profileID: String
    let providerName: String
    let shortName: String
    let badgeLabel: String
    let appIcon: NSImage
    let primaryPercent: Double?
    let secondaryPercent: Double?
    let isMonthlyOnly: Bool
    let tooltip: String
}

/// Scroll-derived state for one account in the overflow dock: how far it is scrolled
/// out of view (`0` = visible in the list, `1` = collapsed into the dock) and which
/// edge of the scroll viewport it crossed.
struct OverflowChipState: Equatable {
    enum Edge: Equatable {
        case below
        case above
    }

    var visibility: CGFloat
    var edge: Edge
}

/// App icon with the account's short white-capsule label across its bottom edge,
/// matching the menu bar badge style so multiple accounts of one app stay distinct.
final class BadgedAppIconView: NSView {
    static let size = NSSize(width: 22, height: 22)

    private let icon: NSImage
    private let badgeLabel: String

    init(icon: NSImage, badgeLabel: String) {
        self.icon = icon
        self.badgeLabel = badgeLabel
        super.init(frame: NSRect(origin: .zero, size: Self.size))
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize { Self.size }

    override func draw(_ dirtyRect: NSRect) {
        let iconRect = NSRect(x: 2, y: 3, width: 18, height: 18)
        icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1)

        guard !badgeLabel.isEmpty else { return }
        let pillFont: CGFloat = 7.2
        let text = NSAttributedString(string: badgeLabel, attributes: [
            .font: NSFont.systemFont(ofSize: pillFont, weight: .heavy),
            .foregroundColor: NSColor(white: 0.22, alpha: 1),
            .kern: 0.1,
        ])
        let textSize = text.size()
        let pillHeight: CGFloat = 8.8
        let pillWidth = max(pillHeight + 3, textSize.width + 4.5)
        let pillRect = NSRect(
            x: max(0.5, min(bounds.width - pillWidth - 0.5, iconRect.midX - pillWidth / 2)),
            y: 0.5,
            width: pillWidth,
            height: pillHeight
        )
        let pill = NSBezierPath(roundedRect: pillRect, xRadius: pillHeight / 2, yRadius: pillHeight / 2)
        NSColor.white.setFill()
        pill.fill()
        NSColor(white: 0, alpha: 0.28).setStroke()
        pill.lineWidth = 0.5
        pill.stroke()
        text.draw(at: NSPoint(
            x: pillRect.midX - textSize.width / 2,
            y: pillRect.midY - textSize.height / 2 + 0.2
        ))
    }
}

/// GPU-backed concentric circular gauge: outer ring for the 5h session limit and inner
/// ring for the 7d weekly limit, or a single bold ring for monthly-only accounts (Mistral).
/// Uses `CAShapeLayer.strokeEnd` so the arcs sweep open smoothly in 1:1 lockstep with
/// trackpad scrolling without redrawing on the CPU.
final class ConcentricRingView: NSView {
    static let size = NSSize(width: 24, height: 24)

    private let primaryPercent: Double?
    private let secondaryPercent: Double?
    private let isMonthlyOnly: Bool

    private let outerTrack = CAShapeLayer()
    private let outerArc = CAShapeLayer()
    private let innerTrack = CAShapeLayer()
    private let innerArc = CAShapeLayer()

    private let outerTargetEnd: CGFloat
    private let innerTargetEnd: CGFloat
    private var currentSweep: CGFloat = 1

    init(primaryPercent: Double?, secondaryPercent: Double?, isMonthlyOnly: Bool) {
        self.primaryPercent = primaryPercent
        self.secondaryPercent = secondaryPercent
        self.isMonthlyOnly = isMonthlyOnly
        self.outerTargetEnd = Self.arcFraction(for: primaryPercent)
        self.innerTargetEnd = (!isMonthlyOnly && primaryPercent != nil) ? Self.arcFraction(for: secondaryPercent) : 0
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        layerContentsRedrawPolicy = .never

        let center = CGPoint(x: Self.size.width / 2, y: Self.size.height / 2)
        let isDual = !isMonthlyOnly && primaryPercent != nil && secondaryPercent != nil
        let outerRadius: CGFloat = isDual ? 9.2 : 8.2
        let outerWidth: CGFloat = isDual ? 2.5 : (primaryPercent == nil ? 2.4 : 3.1)

        Self.configureRing(track: outerTrack, arc: outerArc, center: center, radius: outerRadius, lineWidth: outerWidth, fullCircle: (primaryPercent ?? 0) >= 99.5)
        layer?.addSublayer(outerTrack)
        layer?.addSublayer(outerArc)

        if isDual {
            Self.configureRing(track: innerTrack, arc: innerArc, center: center, radius: 5.3, lineWidth: 2.3, fullCircle: (secondaryPercent ?? 0) >= 99.5)
            layer?.addSublayer(innerTrack)
            layer?.addSublayer(innerArc)
        }

        applyColors()
        setSweep(1)
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize { Self.size }

    private static func arcFraction(for percent: Double?) -> CGFloat {
        guard let percent, percent > 0.1 else { return 0 }
        if percent >= 99.5 { return 1 }
        return CGFloat(max(0.03, min(1.0, percent / 100.0)))
    }

    private static func configureRing(track: CAShapeLayer, arc: CAShapeLayer, center: CGPoint, radius: CGFloat, lineWidth: CGFloat, fullCircle: Bool) {
        // Non-flipped Cartesian coordinates (+Y up): +pi/2 is 12 o'clock; clockwise: true sweeps
        // clockwise around the dial as strokeEnd grows from 0 to 1.
        let path = CGMutablePath()
        path.addArc(center: center, radius: radius, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)

        for shape in [track, arc] {
            shape.frame = CGRect(origin: .zero, size: size)
            shape.path = path
            shape.fillColor = nil
            shape.lineWidth = lineWidth
            shape.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        }
        arc.lineCap = fullCircle ? .butt : .round
        arc.strokeStart = 0
    }

    /// Scrubs how far the ring arcs have drawn open (`0` = empty, `1` = full target value).
    func setSweep(_ sweep: CGFloat) {
        let clamped = min(1, max(0, sweep))
        guard abs(clamped - currentSweep) > 0.002 || outerArc.strokeEnd != outerTargetEnd * clamped else { return }
        currentSweep = clamped
        outerArc.strokeEnd = outerTargetEnd * clamped
        if innerArc.superlayer != nil {
            innerArc.strokeEnd = innerTargetEnd * clamped
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        for shape in [outerTrack, outerArc, innerTrack, innerArc] {
            shape.contentsScale = scale
        }
    }

    private func applyColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let trackColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
            outerTrack.strokeColor = trackColor
            innerTrack.strokeColor = trackColor
            outerArc.strokeColor = primaryPercent.map { QuotaWindowView.color(for: $0).cgColor }
            innerArc.strokeColor = secondaryPercent.map { QuotaWindowView.color(for: $0).cgColor }
        }
        CATransaction.commit()
    }
}

/// One compact account chip inside the bottom overflow dock: app icon + label pill,
/// concentric 5h/7d ring, and stacked percentage readout. Clicking scrolls to that card.
final class CompressedAccountChipView: NSView {
    static let height: CGFloat = 32

    override var isFlipped: Bool { true }

    let profileID: String
    let naturalWidth: CGFloat
    var onSelect: (() -> Void)?

    private let ringView: ConcentricRingView
    private var trackingArea: NSTrackingArea?
    private var isHovering = false {
        didSet {
            guard isHovering != oldValue else { return }
            applyChrome()
        }
    }

    init(summary: OverflowAccountSummary, onSelect: (() -> Void)? = nil) {
        self.profileID = summary.profileID
        self.onSelect = onSelect

        let topText: String
        let topColor: NSColor
        let bottomText: String?
        let bottomColor: NSColor

        if let p1 = summary.primaryPercent {
            topText = "\(Int(p1.rounded()))%"
            topColor = Self.textColor(for: p1, primary: true)
            if !summary.isMonthlyOnly, let p2 = summary.secondaryPercent {
                bottomText = "\(Int(p2.rounded()))%"
                bottomColor = Self.textColor(for: p2, primary: false)
            } else {
                bottomText = summary.isMonthlyOnly ? "1m" : "5h"
                bottomColor = .tertiaryLabelColor
            }
        } else {
            topText = "–"
            topColor = .tertiaryLabelColor
            bottomText = nil
            bottomColor = .tertiaryLabelColor
        }

        let topFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
        let bottomFont = NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .medium)
        let topW = ceil((topText as NSString).size(withAttributes: [.font: topFont]).width)
        let botW = bottomText.map { ceil(($0 as NSString).size(withAttributes: [.font: bottomFont]).width) } ?? 0
        let textColWidth = max(18, max(topW, botW))

        let leftPad: CGFloat = 6
        let iconGap: CGFloat = 5
        let ringGap: CGFloat = 4
        let rightPad: CGFloat = 7
        let width = leftPad + BadgedAppIconView.size.width + iconGap + ConcentricRingView.size.width + ringGap + textColWidth + rightPad
        self.naturalWidth = width

        let ring = ConcentricRingView(
            primaryPercent: summary.primaryPercent,
            secondaryPercent: summary.secondaryPercent,
            isMonthlyOnly: summary.isMonthlyOnly
        )
        self.ringView = ring

        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 0.5
        toolTip = summary.tooltip
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(summary.providerName) \(summary.shortName)")

        let iconView = BadgedAppIconView(icon: summary.appIcon, badgeLabel: summary.badgeLabel)
        iconView.frame = NSRect(
            x: leftPad,
            y: (Self.height - BadgedAppIconView.size.height) / 2,
            width: BadgedAppIconView.size.width,
            height: BadgedAppIconView.size.height
        )
        addSubview(iconView)

        let ringX = iconView.frame.maxX + iconGap
        ring.frame = NSRect(
            x: ringX,
            y: (Self.height - ConcentricRingView.size.height) / 2,
            width: ConcentricRingView.size.width,
            height: ConcentricRingView.size.height
        )
        addSubview(ring)

        let textX = ring.frame.maxX + ringGap
        if let bottomText {
            let topLabel = Self.makeLabel(topText, font: topFont, color: topColor)
            topLabel.frame = NSRect(x: textX, y: 4, width: textColWidth, height: 12)
            addSubview(topLabel)

            let bottomLabel = Self.makeLabel(bottomText, font: bottomFont, color: bottomColor)
            bottomLabel.frame = NSRect(x: textX, y: 16, width: textColWidth, height: 11)
            addSubview(bottomLabel)
        } else {
            let label = Self.makeLabel(topText, font: topFont, color: topColor)
            label.frame = NSRect(x: textX, y: (Self.height - 12) / 2, width: textColWidth, height: 12)
            addSubview(label)
        }

        applyChrome()
    }

    required init?(coder: NSCoder) { nil }

    func setRingSweep(_ sweep: CGFloat) {
        ringView.setSweep(sweep)
    }

    private static func makeLabel(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.alignment = .left
        label.lineBreakMode = .byClipping
        return label
    }

    private static func textColor(for percent: Double, primary: Bool) -> NSColor {
        if percent >= 99.5 { return .systemRed }
        if percent >= min(QuotaWindowView.warnAt, 95) { return .systemOrange }
        return primary ? .labelColor : .secondaryLabelColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyChrome()
    }

    private func applyChrome() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isHovering ? 0.11 : 0.055).cgColor
            layer?.borderColor = (isHovering
                ? NSColor.controlAccentColor.withAlphaComponent(0.45)
                : NSColor.separatorColor.withAlphaComponent(0.6)).cgColor
        }
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onSelect?()
        keepRestOfClick(event)
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?()
        return true
    }
}

/// Fixed-height horizontal dock below the scrollable accounts list.
///
/// Orders off-screen chips in continuous conveyor-belt order (`[...below, ...above]`):
/// - Scrolling **down** moves chips right-to-left: the next card lifts out from the left
///   directly into the bottom of the list while scrolled-away top cards glide in from the right.
/// - Scrolling **up** mirrors it left-to-right: top cards exit to the right while bottom
///   cards tuck back down into the left.
///
/// Every chip is pre-built once and scrubbed 1:1 with native scroll offset using pure
/// GPU layer transforms and `CAShapeLayer.strokeEnd` ring sweeps — zero redraws during scroll.
final class OverflowDockView: NSView {
    static let width: CGFloat = 320
    static let height: CGFloat = 46
    private static let horizontalInset: CGFloat = 12
    private static let chipGap: CGFloat = 6
    private static let dividerSlotWidth: CGFloat = 10

    override var isFlipped: Bool { true }

    private struct Slot {
        let clip: ClipView
        let chip: CompressedAccountChipView
        let fullWidth: CGFloat
    }

    private let separator = NSBox()
    /// Subtle hairline pill separating `.below` (left) and `.above` (right) chips when
    /// both sides have scrolled-out accounts mid-scroll.
    private let groupDivider = NSView()
    private var slots: [Slot] = []
    private(set) var states: [OverflowChipState] = []
    /// The current left-to-right index order of visible chips (`[...below, ...above]`).
    private(set) var displayedOrder: [Int] = []
    var onSelectIndex: ((Int) -> Void)?

    var visibilities: [CGFloat] { states.map(\.visibility) }

    init(summaries: [OverflowAccountSummary]) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.height))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.masksToBounds = true

        separator.boxType = .separator
        separator.frame = NSRect(
            x: Self.horizontalInset,
            y: 0,
            width: Self.width - Self.horizontalInset * 2,
            height: 1
        )
        addSubview(separator)

        groupDivider.wantsLayer = true
        groupDivider.layer?.cornerRadius = 0.75
        groupDivider.isHidden = true
        addSubview(groupDivider)

        var built: [Slot] = []
        for (index, summary) in summaries.enumerated() {
            let clip = ClipView(frame: .zero)
            clip.isHidden = true
            let chip = CompressedAccountChipView(summary: summary) { [weak self] in
                self?.onSelectIndex?(index)
            }
            chip.frame = NSRect(x: 0, y: 0, width: chip.naturalWidth, height: CompressedAccountChipView.height)
            clip.addSubview(chip)
            addSubview(clip)
            built.append(Slot(clip: clip, chip: chip, fullWidth: chip.naturalWidth))
        }
        self.slots = built
        self.states = Array(repeating: OverflowChipState(visibility: -1, edge: .below), count: built.count)
        applyDividerColor()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyDividerColor()
    }

    private func applyDividerColor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            groupDivider.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.75).cgColor
        }
        CATransaction.commit()
    }

    /// Smoothstep helper over `[edge0, edge1]`.
    static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let raw = min(1, max(0, (x - edge0) / (edge1 - edge0)))
        return raw * raw * (3 - 2 * raw)
    }

    /// Computes both how hidden a card is (`0...1`) and which edge (`.below` vs `.above`)
    /// it crossed relative to the scroll viewport.
    static func state(forCardRect cardRect: NSRect, inVisibleRect visibleRect: NSRect) -> OverflowChipState {
        guard cardRect.height > 0 else { return OverflowChipState(visibility: 0, edge: .below) }
        let overlap = max(0, min(cardRect.maxY, visibleRect.maxY) - max(cardRect.minY, visibleRect.minY))
        let hiddenFrac = 1 - (overlap / cardRect.height)
        let edge: OverflowChipState.Edge = cardRect.midY < visibleRect.midY ? .above : .below
        return OverflowChipState(visibility: smoothstep(0.28, 0.88, hiddenFrac), edge: edge)
    }

    /// Convenience accessor returning just the smoothstep visibility `[0...1]`.
    static func visibility(forCardRect cardRect: NSRect, inVisibleRect visibleRect: NSRect) -> CGFloat {
        state(forCardRect: cardRect, inVisibleRect: visibleRect).visibility
    }

    /// Scrubs pre-mounted chips in continuous conveyor-belt order (`[...below, ...above]`).
    func update(states next: [OverflowChipState]) {
        guard next.count == slots.count else { return }
        var changed = false
        for i in 0..<next.count {
            if next[i].edge != states[i].edge || abs(next[i].visibility - states[i].visibility) > 0.0005 {
                changed = true
                break
            }
        }
        guard changed else { return }
        states = next

        let belowIndices = (0..<next.count).filter { next[$0].edge == .below && next[$0].visibility > 0.002 }
        let aboveIndices = (0..<next.count).filter { next[$0].edge == .above && next[$0].visibility > 0.002 }
        let ordered = belowIndices + aboveIndices
        displayedOrder = ordered

        let maxBelow = belowIndices.map { next[$0].visibility }.max() ?? 0
        let maxAbove = aboveIndices.map { next[$0].visibility }.max() ?? 0
        let dividerT = min(maxBelow, maxAbove)

        let availableWidth = Self.width - Self.horizontalInset * 2
        var desiredTotal: CGFloat = 0
        for (pos, index) in ordered.enumerated() {
            let t = next[index].visibility
            desiredTotal += slots[index].fullWidth * t
            if pos < ordered.count - 1 {
                // Between the last below chip and first above chip, replace the plain gap
                // with the subtle group divider slot once both sides are present.
                let isBoundary = pos == belowIndices.count - 1 && !aboveIndices.isEmpty
                if isBoundary {
                    desiredTotal += Self.dividerSlotWidth * dividerT + Self.chipGap * (1 - dividerT) * min(t, next[ordered[pos + 1]].visibility)
                } else {
                    desiredTotal += Self.chipGap * min(t, next[ordered[pos + 1]].visibility)
                }
            }
        }
        let scaleFit: CGFloat = desiredTotal > availableWidth && desiredTotal > 0
            ? availableWidth / desiredTotal
            : 1.0

        let chipY = (Self.height - CompressedAccountChipView.height) / 2 + 0.5
        let cy = CompressedAccountChipView.height / 2

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // Hide inactive slots immediately.
        for i in 0..<slots.count where next[i].visibility <= 0.002 {
            if !slots[i].clip.isHidden { slots[i].clip.isHidden = true }
            slots[i].chip.setRingSweep(0)
        }

        var x = Self.horizontalInset
        var placedDivider = false
        for (pos, index) in ordered.enumerated() {
            let slot = slots[index]
            let st = next[index]
            let t = st.visibility

            if slot.clip.isHidden { slot.clip.isHidden = false }
            let w = slot.fullWidth * t * scaleFit
            slot.clip.frame = NSRect(x: x, y: chipY, width: w, height: CompressedAccountChipView.height)

            // Directional tactile morph:
            // - `.below` (left side): unfurls downward from the seam directly under its card,
            //   tilting flat with perspective as the card above tucks into the seam.
            // - `.above` (right side): glides in from the right edge with a subtle turn.
            let s = (0.86 + 0.14 * t) * scaleFit
            var transform = CATransform3DIdentity
            transform.m34 = -1.0 / 420.0
            if st.edge == .below {
                let ty = -(1 - t) * 9.0
                transform = CATransform3DTranslate(transform, 0, cy + ty, 0)
                transform = CATransform3DRotate(transform, (1 - t) * 0.34, 1, 0, 0)
                transform = CATransform3DScale(transform, s, s, 1)
                transform = CATransform3DTranslate(transform, 0, -cy, 0)
            } else {
                let tx = (1 - t) * 6.0
                let ty = (1 - t) * 2.0
                transform = CATransform3DTranslate(transform, tx, cy + ty, 0)
                transform = CATransform3DRotate(transform, -(1 - t) * 0.28, 0, 1, 0)
                transform = CATransform3DScale(transform, s, s, 1)
                transform = CATransform3DTranslate(transform, 0, -cy, 0)
            }
            slot.chip.layer?.transform = transform
            slot.chip.layer?.opacity = Float(t)
            slot.chip.setRingSweep(Self.smoothstep(0.18, 0.96, t))

            x += w
            if pos < ordered.count - 1 {
                let nextT = next[ordered[pos + 1]].visibility
                let isBoundary = pos == belowIndices.count - 1 && !aboveIndices.isEmpty
                if isBoundary && dividerT > 0.02 {
                    let span = (Self.dividerSlotWidth * dividerT + Self.chipGap * (1 - dividerT) * min(t, nextT)) * scaleFit
                    let lineHeight = max(4, 16 * dividerT)
                    groupDivider.isHidden = false
                    groupDivider.frame = NSRect(
                        x: x + (span - 1.5) / 2,
                        y: chipY + (CompressedAccountChipView.height - lineHeight) / 2,
                        width: 1.5,
                        height: lineHeight
                    )
                    groupDivider.layer?.opacity = Float(dividerT)
                    placedDivider = true
                    x += span
                } else {
                    x += Self.chipGap * min(t, nextT) * scaleFit
                }
            }
        }
        if !placedDivider {
            groupDivider.isHidden = true
        }
        CATransaction.commit()
    }
}
