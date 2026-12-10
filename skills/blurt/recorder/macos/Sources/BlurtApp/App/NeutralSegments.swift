// The app's one segmented control (docs/design/system.md §3.3, §3.5a): a view switch or a small choice, never an action,
// so its selection is neutral — a raised pill (white in light mode, a lighter grey in dark) on a quiet track, label
// colour text, no dividers, no brand fill, and the same in a window that isn't key. Drawn here because AppKit's fills the
// selected segment with the accent in the active window whatever `selectedSegmentBezelColor` says, and its height
// follows the SDK the app is marked with.
//
// What the system's control does, this one does: a press tracks and picks on release, ← → move while it has the keyboard
// (Tab reaches it with Full Keyboard Access, with the focus ring), VoiceOver reads a radio group with its selected
// button, it dims while disabled, Increase Contrast outlines it, and the pill slides unless Reduce Motion is on. Every
// segment is as wide as the widest, so the control is the same shape in both languages.
import AppKit
import SwiftUI
import BlurtCore

enum SegmentMetrics {
    /// The regular control's height. Everything else in it follows (padding, corners, the header band that holds it).
    static let height: CGFloat = {
        #if DEBUG || BLURT_TEST_HOOKS
        if let h = ProcessInfo.processInfo.environment["BLURT_TEST_SEGMENT_HEIGHT"].flatMap(Double.init), h >= 16 { return CGFloat(h) }
        #endif
        return 24
    }()
    static func height(small: Bool) -> CGFloat { small ? height - 4 : height }
    /// the pill's distance from the track's edge
    static let inset: CGFloat = 2
    static func radius(_ h: CGFloat) -> CGFloat { (h * 2 / 7).rounded() }                  // 20 → 6, 24 → 7, 28 → 8
    static func padding(_ h: CGFloat) -> CGFloat { (h / 2).rounded() }                     // each side of the widest label
    static func font(small: Bool) -> NSFont { .systemFont(ofSize: small ? 12 : 13, weight: .medium) }
}

struct NeutralSegments<V: Hashable>: NSViewRepresentable {
    let items: [(value: V, title: String)]
    @Binding var selection: V
    var small = false
    /// what is being chosen, for VoiceOver
    var label: String
    /// false: nothing can be picked now (the detail's views while a correction is being edited)
    var enabled = true

    func makeNSView(context: Context) -> SegmentsView { SegmentsView() }

    func updateNSView(_ v: SegmentsView, context: Context) {
        let items = self.items, sel = $selection
        v.onPick = { i in if items.indices.contains(i) { sel.wrappedValue = items[i].value } }
        v.set(titles: items.map(\.title), selected: items.firstIndex { $0.value == selection }, small: small)
        v.isEnabled = enabled && context.environment.isEnabled
        v.setAccessibilityLabel(label)
    }

    @available(macOS 13.0, *)
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SegmentsView, context: Context) -> CGSize? { nsView.intrinsicContentSize }
}

final class SegmentsView: NSView {
    var onPick: ((Int) -> Void)?
    var isEnabled = true { didSet { if isEnabled != oldValue { alphaValue = isEnabled ? 1 : 0.45; if !isEnabled { hovered = nil } } } }
    private(set) var titles: [String] = []
    private(set) var selected: Int?
    private var small = false
    private var hovered: Int? { didSet { if hovered != oldValue { labels.needsDisplay = true } } }
    private let pill = Pill()
    private let labels = Labels()
    private var buttons: [Button] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        labels.owner = self
        addSubview(pill)
        addSubview(labels)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(contrastChanged),
                                                          name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NSWorkspace.shared.notificationCenter.removeObserver(self) }

    @objc private func contrastChanged() { needsDisplay = true; pill.needsDisplay = true; labels.needsDisplay = true }

    func set(titles t: [String], selected s: Int?, small sm: Bool) {
        let shape = t != titles || sm != small
        if shape {
            titles = t
            small = sm
            buttons = t.indices.map { Button(owner: self, index: $0) }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
        guard shape || s != selected else { return }
        let slide = !shape && selected != nil && s != nil && window != nil && !reduceMotion
        selected = s
        labels.needsDisplay = true
        place(animated: slide)
    }

    // MARK: size and place

    private var height: CGFloat { SegmentMetrics.height(small: small) }
    private var font: NSFont { SegmentMetrics.font(small: small) }
    override var intrinsicContentSize: NSSize {
        let widest = titles.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let one = max(ceil(widest) + 2 * SegmentMetrics.padding(height), height * (small ? 2.5 : 3))
        return NSSize(width: one * CGFloat(titles.count) + 2 * SegmentMetrics.inset, height: height)
    }
    override var isFlipped: Bool { true }

    func segment(_ i: Int) -> NSRect {
        let b = bounds.insetBy(dx: SegmentMetrics.inset, dy: SegmentMetrics.inset)
        let w = b.width / CGFloat(max(1, titles.count))
        return NSRect(x: b.minX + w * CGFloat(i), y: b.minY, width: w, height: b.height)
    }
    private func index(at p: NSPoint) -> Int? { bounds.contains(p) ? titles.indices.first { segment($0).insetBy(dx: 0, dy: -SegmentMetrics.inset).contains(p) } ?? nil : nil }

    override func layout() {
        super.layout()
        labels.frame = bounds
        place(animated: false)
    }

    private func place(animated: Bool) {
        pill.radius = SegmentMetrics.radius(height) - SegmentMetrics.inset
        guard let s = selected, titles.indices.contains(s) else { pill.isHidden = true; return }
        pill.isHidden = false
        // the pill's view is larger than the pill by its shadow
        let f = segment(s).insetBy(dx: -Pill.margin, dy: -Pill.margin)
        guard animated else { pill.frame = f; return }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.18
            c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            pill.animator().frame = f
        }
    }

    // MARK: drawing

    private static var contrast: Bool { BrandColor.increaseContrast }
    /// the titles not chosen: a step under the label colour, still read as something to click — 7 : 1 or more on the track
    /// in both modes (secondary's 4 : 1 looked switched off; blind comparison 2026-12-10)
    private static let quiet = NSColor(name: nil) { ap in
        ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.80) : NSColor(white: 0, alpha: 0.72)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        contrastChanged()
    }

    override func draw(_ dirty: NSRect) {
        let r = SegmentMetrics.radius(height)
        NSColor.labelColor.withAlphaComponent(Self.contrast ? 0.12 : 0.06).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
        if Self.contrast {
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: r - 0.5, yRadius: r - 0.5)
            NSColor.labelColor.withAlphaComponent(0.5).setStroke()
            p.stroke()
        }
    }

    /// The selected segment, raised: its fill, a hairline, a soft shadow.
    private final class Pill: NSView {
        static let margin: CGFloat = 4
        var radius: CGFloat = 5 { didSet { if radius != oldValue { needsDisplay = true } } }
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func draw(_ dirty: NSRect) {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let b = bounds.insetBy(dx: Self.margin, dy: Self.margin)
            NSGraphicsContext.saveGraphicsState()
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.3 : 0.16)
            s.shadowBlurRadius = 2.5
            s.shadowOffset = NSSize(width: 0, height: -0.75)
            s.set()
            (dark ? NSColor(white: 0.40, alpha: 1) : .white).setFill()
            NSBezierPath(roundedRect: b, xRadius: radius, yRadius: radius).fill()
            NSGraphicsContext.restoreGraphicsState()
            let line = 1 / max(window?.backingScaleFactor ?? 2, 1)
            let c = SegmentsView.contrast ? NSColor.labelColor.withAlphaComponent(0.7) : dark ? NSColor.white.withAlphaComponent(0.10) : NSColor.black.withAlphaComponent(0.08)
            c.setStroke()
            let p = NSBezierPath(roundedRect: b.insetBy(dx: line / 2, dy: line / 2), xRadius: radius, yRadius: radius)
            p.lineWidth = line
            p.stroke()
        }
    }

    /// The titles, over the pill.
    private final class Labels: NSView {
        weak var owner: SegmentsView?
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func draw(_ dirty: NSRect) {
            guard let o = owner else { return }
            for (i, t) in o.titles.enumerated() {
                let on = i == o.selected || i == o.hovered
                let a = NSAttributedString(string: t, attributes: [.font: o.font, .foregroundColor: on || SegmentsView.contrast ? NSColor.labelColor : SegmentsView.quiet])
                let z = a.size(), r = o.segment(i)
                // on the capitals' middle, not the line box's
                let top = r.midY - (o.font.ascender - o.font.capHeight / 2)
                a.draw(at: NSPoint(x: (r.midX - z.width / 2).rounded(), y: (top * 2).rounded() / 2))
            }
        }
    }

    // MARK: pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with e: NSEvent) { if isEnabled { hovered = index(at: convert(e.locationInWindow, from: nil)) } }
    override func mouseEntered(with e: NSEvent) { mouseMoved(with: e) }
    override func mouseExited(with e: NSEvent) { hovered = nil }

    override func mouseDown(with e: NSEvent) {
        guard isEnabled else { return }
        mouseDragged(with: e)
    }
    override func mouseDragged(with e: NSEvent) { if isEnabled { hovered = index(at: convert(e.locationInWindow, from: nil)) } }
    override func mouseUp(with e: NSEvent) {
        guard isEnabled, let i = index(at: convert(e.locationInWindow, from: nil)) else { return }
        pick(i)
    }

    fileprivate func pick(_ i: Int) {
        guard isEnabled, titles.indices.contains(i), i != selected else { return }
        set(titles: titles, selected: i, small: small)
        onPick?(i)
        NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
    }

    // MARK: keyboard

    /// A click picks without taking the keyboard (from the list, the search field); Tab takes it, as for AppKit's own.
    override var acceptsFirstResponder: Bool {
        guard isEnabled else { return false }
        switch NSApp.currentEvent?.type {
        case .leftMouseDown?, .rightMouseDown?, .otherMouseDown?: return false
        default: return true
        }
    }
    override var canBecomeKeyView: Bool { isEnabled && NSApp.isFullKeyboardAccessEnabled }
    override func keyDown(with e: NSEvent) {
        let n = titles.count, at = selected ?? -1
        switch e.keyCode {
        case 123: pick(max(0, at - 1))
        case 124: pick(min(n - 1, at + 1))
        default: super.keyDown(with: e)
        }
    }
    override var focusRingType: NSFocusRingType { get { .exterior } set {} }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        let r = SegmentMetrics.radius(height)
        NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
    }

    // MARK: VoiceOver: a radio group of radio buttons

    override func accessibilityChildren() -> [Any]? { buttons }
    override func accessibilityValue() -> Any? { selected.flatMap { buttons.indices.contains($0) ? buttons[$0] : nil } }
    override func isAccessibilityEnabled() -> Bool { isEnabled }

    private final class Button: NSAccessibilityElement {
        weak var owner: SegmentsView?
        let index: Int
        init(owner: SegmentsView, index: Int) {
            self.owner = owner
            self.index = index
            super.init()
        }
        override func accessibilityRole() -> NSAccessibility.Role? { .radioButton }
        override func accessibilityParent() -> Any? { owner }
        override func accessibilityLabel() -> String? { owner.flatMap { $0.titles.indices.contains(index) ? $0.titles[index] : nil } }
        override func accessibilityValue() -> Any? { NSNumber(value: owner?.selected == index ? 1 : 0) }
        override func isAccessibilityEnabled() -> Bool { owner?.isEnabled ?? false }
        override func accessibilityFrame() -> NSRect {
            guard let o = owner, let w = o.window else { return .zero }
            return w.convertToScreen(o.convert(o.segment(index), to: nil))
        }
        override func accessibilityPerformPress() -> Bool {
            guard let o = owner, o.isEnabled else { return false }
            o.pick(index)
            return true
        }
    }

    // MARK: tests

    /// `mainsegments [left|right|press N]`
    static func test(_ arg: String, in w: NSWindow?) -> [String: Any] {
        #if DEBUG || BLURT_TEST_HOOKS
        func first(_ v: NSView) -> SegmentsView? { v as? SegmentsView ?? v.subviews.lazy.compactMap(first).first }
        guard let w, let c = w.contentView.flatMap(first) else { return ["segments": NSNull()] }
        let a = arg.split(separator: " ").map(String.init), was = w.firstResponder
        if a.first == "left" || a.first == "right" {
            w.makeFirstResponder(c)
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                        context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: a[0] == "left" ? 123 : 124) { w.firstResponder?.keyDown(with: e) }
            w.makeFirstResponder(was)
        } else if a.first == "press", a.count > 1, let n = Int(a[1]), c.buttons.indices.contains(n) { _ = c.buttons[n].accessibilityPerformPress() }
        return ["segments": c.buttons.map { [$0.accessibilityLabel() ?? "", "\($0.accessibilityValue() ?? "")", $0.accessibilityRole()?.rawValue ?? ""] },
                "role": c.accessibilityRole()?.rawValue ?? "", "label": c.accessibilityLabel() ?? "", "selected": c.selected ?? -1,
                "height": c.frame.height, "enabled": c.isEnabled]
        #else
        return [:]
        #endif
    }
}
