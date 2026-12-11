// The app's one search field (the items' list, Dictation, Cards, Text & Translation, Settings, the shortcuts' panel):
// flat, as the pop-ups and buttons beside it (OutlinedPopUpButton) — the control's ground, a hairline of one colour all
// round, 7 pt corners, 28 pt tall. The system's own bezel (macOS 27) is lighter at its top edge and darker at its bottom
// one, which read as a shadow under the field (founder, 2026-12-11). It is still an NSSearchField: the glyph, the clear
// button, the recents, Esc, accessibility and the field editor are the system's.
import AppKit

final class SearchField: NSSearchField {
    static let height = OutlinedPopUpButton.height
    static let radius: CGFloat = 7

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBezeled = false
        isBordered = false
        drawsBackground = false
        focusRingType = .default
        wantsLayer = true
        layer?.cornerRadius = Self.radius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        paint()
    }
    required init?(coder: NSCoder) { fatalError() }

    override class var cellClass: AnyClass? {
        get { Cell.self }
        set {}
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: super.intrinsicContentSize.width, height: Self.height)
    }
    /// the outline is the whole frame, as the pop-ups': it lines up with what stands beside it
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paint() }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: Self.radius, yRadius: Self.radius).fill()
    }

    private func paint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    /// Without the bezel the system's cell sits its parts on the frame's edges: the glyph 8 pt in, the words after it, the
    /// clear button 6 pt from the end, all on the field's middle.
    final class Cell: NSSearchFieldCell {
        private static let glyph: CGFloat = 16, inset: CGFloat = 8, gap: CGFloat = 6

        override func searchButtonRect(forBounds r: NSRect) -> NSRect {
            NSRect(x: r.minX + Self.inset, y: r.midY - Self.glyph / 2, width: Self.glyph, height: Self.glyph)
        }
        override func cancelButtonRect(forBounds r: NSRect) -> NSRect {
            NSRect(x: r.maxX - 6 - Self.glyph, y: r.midY - Self.glyph / 2, width: Self.glyph, height: Self.glyph)
        }
        override func searchTextRect(forBounds r: NSRect) -> NSRect {
            let line = ceil((font ?? .systemFont(ofSize: 13)).boundingRectForFont.height)
            let h = min(r.height, max(line, 16))
            let x = r.minX + Self.inset + Self.glyph + Self.gap - 2        // the field editor pads its line by 2 pt
            return NSRect(x: x, y: r.midY - h / 2, width: max(0, r.maxX - 6 - Self.glyph - 4 - x), height: h)
        }
        override func drawingRect(forBounds r: NSRect) -> NSRect { searchTextRect(forBounds: r) }
        // the field editor where the words are drawn (a cell without a bezel gives it the whole field, from its top)
        override func edit(withFrame r: NSRect, in v: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {
            super.edit(withFrame: searchTextRect(forBounds: r), in: v, editor: editor, delegate: delegate, event: event)
        }
        override func select(withFrame r: NSRect, in v: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) {
            super.select(withFrame: searchTextRect(forBounds: r), in: v, editor: editor, delegate: delegate, start: start, length: length)
        }
    }
}
