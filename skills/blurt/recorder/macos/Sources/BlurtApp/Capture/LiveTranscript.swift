// The words while you talk (v0.8.6): a panel under the island with the last lines (up to three, newest at
// the bottom) of what has been recognised so far — the voice note (⌥V, VoiceNoteStream) and dictation
// (DictationStream) — the newest words fading in. The report: nothing to see while talking, and seeing it would help.
//  • Dictation keeps up with the speech (v0.9, docs/design/dictation.md §Live text): after the finished pieces'
//    transcripts (committed, 92 % white) comes the piece still being said, decoded about once a second (pending,
//    60 %: provisional until its piece's own transcript replaces it). Seeing it is how the user decides between
//    fixing it by hand and double-tapping to send. A take's panel doesn't jump: it keeps the height it reached, and
//    the lines showing aren't re-wrapped as the text grows (LiveTextLines' anchor). When the take stops and its text
//    goes in, the panel shows that text — the polished or structured version actually typed, not the transcript —
//    for about 1.5 s (`showTyped`; a little longer for a longer text, at most 4 s), the caret after the words turned
//    into the ok check (it is in): the moment to check before a double tap sends it — so it shows that text from its
//    top, up to eight lines (IslandLayout.liveLines: a Structured list keeps its heading and its first item; the last
//    line fades out when there is more), where a listening take shows its last three. When there is text above the top line, that line's start fades in from the
//    left edge, so a line that begins mid-sentence reads as continued, not cut.
//
//  • It is the island's lower half, not a second pop-up: one black surface with the island (`joined`), no gap, no step
//    in width — the island takes the panel's width when the take starts (IslandLayout.liveWidth), so nothing grows
//    sideways when the words come. Its lower edge is lit in the colour of the key at work, as the island's is without
//    it (Island.edgeColor). A toast during a take, or the hanging cards, come between them: then it hangs 6 pt under
//    that, with corners all round, and at the bottom of the screen the same.
//  • Settings → General → "Show text while I talk" (边说边显示文字; record.live_text, on).
//  • It shows nothing until there are words (the island already says it is listening), follows the island's bottom
//    edge (and goes below the hanging cards when they are down), and fades away a moment after the take ends. While
//    it fades it stays the island's lower half: the width its words were laid out at, on the island's bottom edge,
//    never re-placed below cards that came down meanwhile; under an open island that closes (a voice note finishing:
//    its card has the words) it goes at once (IslandLayout.livePanelGoes) rather than narrowing and floating loose.
//  • It never takes the focus or a click (a non-activating panel that ignores the mouse), is never in
//    Blurt's own recordings (left out by window, like the other chrome; other tools can capture it: chromeSharing), and stays clear of
//    what you type into: when dictation's caret (Accessibility, read once at the start, read-only) is under where
//    the panel would be, it sits at the bottom of the screen instead, like subtitles.
//  • Nothing here changes what is typed or filed, or when: it only shows the pieces that were transcribed anyway.
// Tests (test commands only): `live state` reports what it shows and where; `live caret X,Y,W,H` stands in for
// dictation's caret (global top-left points), `live caret -` clears it; `live show COMMITTED|PENDING` puts words up;
// `live late TEXT` ends the take, then its late words arrive (they must not bring the panel back).

import AppKit
import BlurtCore

final class LiveTranscript {
    static let shared = LiveTranscript()

    enum Source: String { case voice, dictation }

    /// "Show text while I talk" (on)
    static var enabled: Bool { recordConfig()["live_text"] as? Bool ?? true }
    static func setEnabled(_ on: Bool) { setRecordConfig("live_text", on ? nil : false) }

    static let gap: CGFloat = 6

    private var panel: NSPanel?
    private let view = LiveTextView()
    private var session = 0
    private var source: Source?
    private var text = ""
    private var pending = ""
    private(set) var shown = false
    private var hideToken = 0
    /// where the take types (dictation's caret, global Cocoa points): the panel stays off it
    private var avoid: NSRect?
    private var bottom = false
    /// one shape with the island above it: no gap, no corners between them
    private(set) var joined = false
    /// The take is over and the panel goes in a moment: it holds its width and stays on the island's edge.
    private var ending = false
    /// The island was open when the panel took its width (a voice note): when it closes, the panel goes with it.
    private var laidOutOpen = false
    /// The width the panel's words were laid out at (kept while it fades).
    private var heldWidth: CGFloat?
    /// tests: `live caret …`
    var testCaret: NSRect?
    /// A voice edit's take shows also with the live words off: without them nothing would say what listens, or how it ends.
    private var always = false
    private var allowed: Bool { always || LiveTranscript.enabled }
    /// The first run's keyboard page shows a take's words in its own field, where they will land (KeyboardModel): true
    /// when it took them, and nothing comes out from under the island.
    var elsewhere: ((_ words: String, _ pending: String) -> Bool)?
    /// lets the pointer through but over the buttons
    private var pointer: Timer?

    // MARK: a take

    /// A take starts listening: a new session (the words of an older one no longer land here).
    @discardableResult
    func begin(_ s: Source, avoid caret: NSRect? = nil) -> Int {
        session += 1
        source = s
        text = ""
        pending = ""
        avoid = caret
        hideToken += 1
        ending = false
        heldWidth = nil
        always = false
        setFoot(nil, session: session)
        view.reset()
        view.setListening(true)
        view.setTyped(false)
        if shown { hide(animated: false) }
        return session
    }

    /// Dictation's caret, once it has been read (Accessibility answers off the main thread).
    func setAvoid(_ r: NSRect?, session s: Int) {
        guard s == session else { return }
        avoid = r
        emit(["event": "live_avoid", "caret": r.map { c -> [Double] in let g = toCG(c); return [g.minX, g.minY, g.width, g.height].map { Double($0) } } ?? []])
        if shown { place(animated: true) }
    }

    /// The words so far: `committed` (transcribed pieces) then `pending` (dictation's piece still being said,
    /// provisional — shown quieter).
    func update(_ committed: String, pending p: String = "", session s: Int) {
        guard s == session, allowed else { return }
        var c = String(committed.drop { $0.isWhitespace || $0.isNewline })
        var q = c.isEmpty ? String(p.drop { $0.isWhitespace || $0.isNewline }) : p
        q = String(q.reversed().drop { $0.isWhitespace || $0.isNewline }.reversed())
        if q.isEmpty { c = c.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !(c + q).isEmpty, c != text || q != pending else { return }
        text = c
        pending = q
        if source == .dictation, elsewhere?(c, q) == true { return }
        view.show(committed: c, pending: q, animated: !reduceMotion)
        emit(["event": "live_text", "source": source?.rawValue ?? "", "chars": c.count + q.count, "pending": q.count,
              "session": s])
        if !shown { show() } else { place(animated: true) }
    }

    /// Dictation's text went in: the panel shows what was actually typed (polished, structured — what a double tap
    /// now sends) in place of the transcript, for `seconds`, then goes. Only while it is still this take's panel.
    func showTyped(_ typed: String, session s: Int, seconds: Double) {
        guard s == session, LiveTranscript.enabled else { return }
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, source != .dictation || elsewhere?(t, "") != true else { return end(session: s) }
        view.setListening(false)
        view.setTyped(true)
        if t != text || !pending.isEmpty {
            text = t
            pending = ""
            view.show(committed: t, pending: "", animated: !reduceMotion)
        }
        if !shown { show() } else { place(animated: true) }
        // a longer text (a Structured list) stays up a little longer: it is read before a double tap sends it
        let lines = view.lineCount(width: view.frame.width)
        let hold = min(4, seconds + 0.35 * Double(max(0, lines - LiveTextLines.maxLines)))
        emit(["event": "live_typed", "chars": t.count, "session": s, "seconds": hold, "lines": lines])
        end(session: s, after: hold)
    }

    /// The take is over: the panel goes after `after` seconds (now: at once). Once it has gone, the take's session is
    /// over too: its late words (a voice note's last piece, transcribed after the note ended) never bring it back.
    func end(session s: Int, after: Double = 0) {
        guard s == session else { return }
        view.setListening(false)            // the line is committed: the caret goes
        if shown, !ending, let p = panel { ending = true; heldWidth = p.frame.width }
        hideToken += 1
        let tok = hideToken
        let go = { [weak self] in
            guard let self = self, tok == self.hideToken, s == self.session else { return }
            if after > 0, self.view.foot != nil, let p = self.panel, p.frame.contains(NSEvent.mouseLocation) {
                return self.end(session: s, after: 0.5)         // the pointer is on its way to the button
            }
            self.setFoot(nil, session: s)
            self.session += 1               // as islandMoved: nothing more for this take lands here
            self.source = nil
            self.hide(animated: true)
        }
        if after > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: go) } else { go() }
    }

    /// A voice edit's instruction, whole, while its answer is on the way: no caret and no ✓, nothing was typed.
    func hold(_ said: String, session s: Int) {
        guard s == session, allowed else { return }
        view.setListening(false)
        update(said, session: s)
    }

    /// The row under the words: what listens (“修改”) and its buttons; or one button beside the words that went in.
    func setFoot(_ f: LiveFoot?, session s: Int) {
        guard s == session else { return }
        view.foot = f
        pointer?.invalidate()
        pointer = nil
        panel?.ignoresMouseEvents = true
        if let f = f {
            if f.label != nil { always = true }
            let t = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
                guard let self = self, let p = self.panel else { return }
                let on = self.overButtons
                if p.ignoresMouseEvents == on { p.ignoresMouseEvents = !on }
                self.view.hover(on ? p.convertPoint(fromScreen: NSEvent.mouseLocation) : nil)
            }
            RunLoop.main.add(t, forMode: .common)
            pointer = t
        }
        if shown { place(animated: false) }
        emit(["event": "live_foot", "label": f?.label ?? NSNull(), "buttons": f?.buttons.map(\.title) ?? []])
    }

    /// The pointer is on one of the row's buttons: a click there is Blurt's, not one into the app behind.
    var overButtons: Bool {
        guard shown, let p = panel else { return false }
        return view.button(at: p.convertPoint(fromScreen: NSEvent.mouseLocation)) != nil
    }

    /// The words went in: a button beside them for `seconds`, and for as long as the pointer is on the panel.
    @discardableResult
    func offer(_ b: LiveButton, session s: Int, seconds: Double) -> Bool {
        guard s == session, LiveTranscript.enabled, shown, view.typed else { return false }
        setFoot(LiveFoot(label: nil, buttons: [b]), session: s)
        ending = false
        end(session: s, after: seconds)
        return true
    }

    /// The user went on typing or clicked elsewhere: the button beside the words goes.
    func dropOffer() {
        guard let f = view.foot, f.label == nil else { return }
        setFoot(nil, session: session)
        endNow()
    }

    /// tests: the button called `title`, as a click does it
    func press(_ title: String) -> Bool {
        guard let b = view.foot?.buttons.first(where: { $0.title == title }) else { return false }
        b.run()
        return true
    }

    /// Whatever it shows goes now (a voice edit cancelled while its answer was on the way).
    func endNow() { end(session: session) }

    /// The island grew, shrank or moved: the panel follows its bottom edge — or, under an open island that has just
    /// closed, goes now (IslandLayout.livePanelGoes).
    func islandMoved() {
        guard shown else { return }
        if IslandLayout.livePanelGoes(laidOutOpen: laidOutOpen, open: island.open) {
            emit(["event": "live_end_with_island", "session": session])
            // this take's panel is over: its late words (the last piece's transcript) go to its card, not back up here
            session += 1
            hideToken += 1
            source = nil
            return hide(animated: true)
        }
        place(animated: false)
    }

    // MARK: the panel

    private func ensurePanel() -> NSPanel {
        if let p = panel { return p }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 345, height: 60),
                        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true              // the system's soft shadow round the black shape: its edge on any wallpaper
        p.ignoresMouseEvents = true
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.sharingType = chromeSharing
        p.animationBehavior = .none
        p.setAccessibilityTitle(Loc.t("capture.live.ax", table: "Capture"))
        p.contentView = view
        panel = p
        return p
    }

    private func show() {
        let p = ensurePanel()
        shown = true
        island.wake()                       // a capsule widens to the panel's width family (Island.target)
        place(animated: false)
        p.alphaValue = 0
        p.orderFrontRegardless()
        island.orderFront()                 // the island stays above (the panel comes out from under it)
        NSAnimationContext.runAnimationGroup { c in
            c.duration = reduceMotion ? 0.12 : 0.22
            c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().alphaValue = 1
        }
        emit(["event": "live_shown", "source": source?.rawValue ?? "", "bottom": bottom, "frame": frameDump])
    }

    private func hide(animated: Bool) {
        guard shown, let p = panel else { return }
        shown = false
        joined = false
        ending = false
        heldWidth = nil
        laidOutOpen = false
        island.wake()                       // a capsule goes back to its ears' width
        emit(["event": "live_hidden", "chars": text.count + pending.count])
        guard animated else { p.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = reduceMotion ? 0.12 : 0.3
            p.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self = self, !self.shown else { return }
            p.orderOut(nil)
        })
    }

    /// Under the island (below the hanging cards when they are down), or at the bottom of the screen when that
    /// would cover the caret.
    private func place(animated: Bool) {
        guard let p = panel else { return }
        let isl = island.frameOnScreen
        let screen = island.screen ?? NSScreen.screens.first { $0.frame.contains(NSPoint(x: isl.midX, y: isl.midY)) } ?? NSScreen.main
        guard let s = screen else { return }
        // fading: the width its words were laid out at (no re-wrap as the island settles), under the island's edge
        let w = heldWidth ?? IslandLayout.livePanelWidth(islandWidth: island.restingWidth, open: island.open, screenWidth: s.frame.width)
        if !ending { laidOutOpen = island.open }
        let h = view.fittingHeight(width: w)
        if !ending { view.radius = IslandLayout.livePanelRadius(open: island.open) }
        view.edge = view.typed ? nil : island.edgeColor
        if view.frame.size != NSSize(width: w, height: h) { view.frame = NSRect(x: 0, y: 0, width: w, height: h) }
        let cards = ending ? nil : hanging.shownBottom
        var join = island.joins && cards == nil && abs(island.restingWidth - w) < 1
        // (a point of overlap: no seam between two windows' blacks)
        var top = join ? isl.minY + 1 : isl.minY - LiveTranscript.gap
        if let c = cards { top = min(top, c - LiveTranscript.gap) }
        var f = NSRect(x: (isl.midX - w / 2).clamped(s.frame.minX + 16, s.frame.maxX - 16 - w), y: top - h, width: w, height: h)
        let caret = testCaret ?? avoid
        bottom = false
        // what is about to be typed there: the caret's line, rightwards, and the line under it (a caret is 0 wide)
        let typing = caret.map { NSRect(x: $0.minX - 8, y: $0.minY - $0.height - 4, width: 360, height: $0.height * 2 + 8) }
        if let c = typing, f.insetBy(dx: -6, dy: -10).intersects(c) {
            // the caret is up here: like subtitles, at the bottom of the screen instead
            let b = NSRect(x: f.minX, y: s.visibleFrame.minY + 28, width: w, height: h)
            if !b.insetBy(dx: -6, dy: -10).intersects(c) { f = b; bottom = true; join = false }
        }
        joined = join
        view.joined = join
        if p.frame != f {
            let resized = p.frame.size != f.size
            if animated && !resized && abs(p.frame.minY - f.minY) < 60 && !reduceMotion {
                NSAnimationContext.runAnimationGroup { c in c.duration = 0.18; p.animator().setFrame(f, display: true) }
            } else {
                p.setFrame(f, display: true)
            }
            if resized { p.invalidateShadow() }
        }
    }

    private var frameDump: [Double] {
        guard let p = panel else { return [] }
        let r = toCG(p.frame)
        return [r.minX, r.minY, r.width, r.height].map { Double($0) }
    }

    // MARK: tests

    /// `live state | caret X,Y,W,H | caret - | set on|off | show TEXT[|PENDING] | typed TEXT | end` — `typed` shows TEXT
    /// as dictation's text that went in (4 s; `\\n` breaks a line); `show` puts TEXT up as a
    /// listening voice note's words would (a take begins if none is on; no microphone), PENDING after it as
    /// dictation's provisional words; `end` commits it (the caret goes, the panel goes 1.5 s later).
    func testCommand(_ arg: String) {
        let a = arg.split(separator: " ").map(String.init)
        switch a.first ?? "" {
        case "show":
            if source == nil { begin(.voice) }
            let parts = String(arg.dropFirst(4)).trimmingCharacters(in: .whitespaces).split(separator: "|", maxSplits: 1,
                                                                                          omittingEmptySubsequences: false)
            update(String(parts.first ?? ""), pending: parts.count > 1 ? String(parts[1]) : "", session: session)
        case "end":
            end(session: session, after: 1.5)
        case "late":                                    // late TEXT: the take ends (its panel goes at once), then its
            let s = session                             // late words land, as a voice note's last piece does
            end(session: s)
            update(String(arg.dropFirst(4)), session: s)
        case "typed":                                   // typed TEXT (\n = a line break): as dictation's text going in
            if source == nil { begin(.dictation) }
            showTyped(String(arg.dropFirst(5)).replacingOccurrences(of: "\\n", with: "\n"), session: session, seconds: 4)
        case "caret":
            let v = (a.count > 1 ? a[1] : "-").split(separator: ",").compactMap { Double($0) }
            testCaret = v.count == 4 ? toNS(CGRect(x: v[0], y: v[1], width: v[2], height: v[3])) : nil
            if shown { place(animated: false) }
        case "set":
            LiveTranscript.setEnabled(a.count > 1 ? a[1] != "off" : true)
        default: break
        }
        emit(["event": "live_state", "enabled": LiveTranscript.enabled, "shown": shown, "source": source?.rawValue ?? NSNull(),
              "text": text, "pending": pending, "lines": view.shownLines, "bottom": bottom, "frame": frameDump,
              "typed": view.typed, "continued": view.continued, "more": view.more, "ending": ending,
              "session": session])
    }
}

private extension CGFloat {
    func clamped(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat { hi < lo ? lo : Swift.min(Swift.max(self, lo), hi) }
}

/// A button in the live line: its name, the key that does the same, and what it does.
struct LiveButton {
    var title: String
    var key: String?
    var primary = false
    var run: () -> Void
}
struct LiveFoot {
    var label: String?
    var buttons: [LiveButton]
}

/// The panel's face: the island's own black (#000), its lower corners round, the lit edge 4 pt under it, the
/// text on top — neutral white (92 % committed, 60 % pending) and a flat mint caret after the words while the take
/// listens. No blur, no border, no rule or underline: it is the island's lower half, and the island's level bars
/// already say blurt is hearing, and the lit edge which key is at work.
final class LiveTextView: NSView {
    private let text = LiveTextLines()
    var radius: CGFloat = 20 { didSet { if radius != oldValue { shapeUp() } } }
    /// one shape with the island above: its upper corners are square
    var joined = false { didSet { if joined != oldValue { shapeUp() } } }
    /// the lit lower edge, in the colour of the key at work (nil: the words are in, nothing is going on)
    var edge: NSColor? { didSet { if edge != oldValue { shapeUp() } } }
    private let body = CALayer(), wall = CALayer()

    private func shapeUp() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [body, wall] {
            l.cornerRadius = radius
            l.maskedCorners = joined ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
        let foot = IslandLayout.panelEdge
        body.frame = NSRect(x: 0, y: foot, width: bounds.width, height: max(0, bounds.height - foot))
        // (only its foot shows below the black)
        wall.frame = NSRect(x: 0, y: 0, width: bounds.width, height: min(bounds.height, radius * 2 + foot))
        wall.backgroundColor = edge?.cgColor
        wall.isHidden = edge == nil
        CATransaction.commit()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        body.backgroundColor = NSColor.black.cgColor
        for l in [wall, body] {
            l.cornerCurve = .continuous
            layer?.addSublayer(l)
        }
        shapeUp()
        text.frame = bounds
        addSubview(text)
        addSubview(row)
        row.isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { button(at: convert(point, from: superview)) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { button(at: convert(event.locationInWindow, from: nil))?.run() }

    // MARK: the row of buttons

    private let row = LiveFootRow()
    var foot: LiveFoot? {
        didSet { row.foot = foot; row.isHidden = foot == nil; needsLayout = true }
    }
    static let rowH: CGFloat = 32
    /// One button and a last line with room for it: beside the words, no row of its own.
    private func inline(width: CGFloat) -> Bool {
        guard let f = foot, f.label == nil, text.typed else { return false }
        return text.lastLineEnd(width: width) + row.width + 14 <= width
    }
    private func layoutRow(width: CGFloat, height: CGFloat) {
        let beside = inline(width: width), extra = foot == nil || beside ? 0 : LiveTextView.rowH
        let foot = IslandLayout.panelEdge
        text.frame = NSRect(x: 0, y: foot + extra, width: width, height: max(0, height - foot - extra))
        row.frame = beside ? NSRect(x: width - row.width - 10, y: foot + LiveTextLines.below + LiveTextLines.lineH / 2 - 16, width: row.width + 10, height: 32)
            : NSRect(x: 0, y: foot + 6, width: width, height: 32)
        shapeUp()
    }
    override func layout() { super.layout(); layoutRow(width: bounds.width, height: bounds.height) }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); layoutRow(width: s.width, height: s.height) }
    func button(at p: NSPoint) -> LiveButton? { foot == nil ? nil : row.button(at: convert(p, to: row)) }
    func hover(_ p: NSPoint?) { row.pointer = p.map { convert($0, to: row) } }

    /// The take listens (the caret shows) or its line has committed (the caret goes).
    func setListening(_ on: Bool) {
        text.listening = on
    }
    /// The text shown is what was typed (the check after it).
    func setTyped(_ on: Bool) { text.typed = on }
    var typed: Bool { text.typed }
    /// the top line continues text above it (its start fades in)
    var continued: Bool { text.continued }
    /// typed text with more lines than show
    var more: Bool { text.more }

    /// the lines drawn now (tests)
    var shownLines: [String] { text.lines }
    func reset() { text.reset() }
    func fittingHeight(width: CGFloat) -> CGFloat {
        IslandLayout.panelEdge + text.fittingHeight(width: width) + (foot == nil || inline(width: width) ? 0 : LiveTextView.rowH)
    }
    /// the text's lines at this width (the typed text: all of them)
    func lineCount(width: CGFloat) -> Int { text.lineCount(width: width) }
    func show(committed: String, pending: String, animated: Bool) { text.show(committed: committed, pending: pending, animated: animated) }
}

/// What listens, at the left in the island's mint; the buttons at the right, each with its key in the quiet colour.
private final class LiveFootRow: NSView {
    var foot: LiveFoot? { didSet { needsDisplay = true } }
    var pointer: NSPoint? { didSet { if pointer != oldValue { needsDisplay = true } } }
    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium), gap: CGFloat = 6, inset: CGFloat = 10
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func label(_ b: LiveButton) -> NSAttributedString {
        let s = NSMutableAttributedString(string: b.title, attributes: [.font: Self.font, .foregroundColor: b.primary ? BrandColor.Island.on : NSColor(white: 1, alpha: 0.92)])
        if let k = b.key {
            s.append(NSAttributedString(string: "  " + k, attributes: [.font: Self.font, .foregroundColor: b.primary ? BrandColor.Island.on.withAlphaComponent(0.85) : NSColor(white: 1, alpha: 0.75)]))
        }
        return s
    }
    private func wide(_ b: LiveButton) -> CGFloat { ceil(label(b).size().width) + Self.inset * 2 }
    /// the buttons' width
    var width: CGFloat { (foot?.buttons ?? []).reduce(-Self.gap) { $0 + wide($1) + Self.gap } }
    private var frames: [(NSRect, LiveButton)] {
        var x = bounds.width - 10
        return (foot?.buttons ?? []).reversed().map { b in
            let w = wide(b)
            x -= w
            defer { x -= Self.gap }
            return (NSRect(x: x, y: 4, width: w, height: 24), b)
        }
    }
    func button(at p: NSPoint) -> LiveButton? { frames.first { $0.0.insetBy(dx: -3, dy: -4).contains(p) }?.1 }

    override func draw(_ dirty: NSRect) {
        if let t = foot?.label {
            let im = BlurtIcon.pencil.image(size: 13, color: BrandColor.Island.ink)
            im.draw(in: NSRect(x: LiveTextLines.pad.width, y: 9.5, width: 13, height: 13), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            let s = NSAttributedString(string: t, attributes: [.font: Self.font, .foregroundColor: BrandColor.Island.ink])
            s.draw(at: NSPoint(x: LiveTextLines.pad.width + 18, y: 16 - s.size().height / 2))
        }
        for (r, b) in frames {
            let over = pointer.map { r.insetBy(dx: -3, dy: -4).contains($0) } ?? false
            (b.primary ? BrandColor.Island.fill.withAlphaComponent(over ? 1 : 0.9) : NSColor(white: 1, alpha: over ? 0.24 : 0.14)).setFill()
            NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12).fill()
            let s = label(b)
            s.draw(at: NSPoint(x: r.minX + Self.inset, y: r.midY - s.size().height / 2))
        }
    }
}

/// The last three lines of the text, newest at the bottom: the committed words 92 % white, the pending ones (the piece
/// still being said, provisional) 60 %; the words new since the last update fade in. No jumping: the lines are laid
/// out from a line start that only moves forward (a long take doesn't re-wrap what is showing), and the panel keeps
/// the height it reached during the take. Once the text is what was typed (`typed`): from its top, up to eight lines
/// (IslandLayout.liveLines), the last one fading out when there is more.
final class LiveTextLines: NSView {
    static let font = NSFont.systemFont(ofSize: 15, weight: .regular)
    /// at the sides, and over the first line (the ears' row above has its own room)
    static let pad = NSSize(width: 18, height: 7)
    /// under the last line
    static let below: CGFloat = 13
    static let lineH: CGFloat = 22
    static let maxLines = IslandLayout.liveListeningLines

    private var text = ""
    /// where the pending words start in `text` (UTF-16; = its length when everything is committed)
    private var pendingFrom = 0
    /// characters of `text` that were already showing (the rest fades in)
    private var stable = 0
    private var fade: CGFloat = 1
    private var fadeStart: CFTimeInterval = 0
    private var timer: Timer?
    /// the layout starts here (UTF-16, a line start of an earlier layout) while the text before it stays the same
    private var anchor = 0
    private var anchorPrefix = ""
    /// the most lines shown this take: the panel never shrinks back while it is up
    private var tallest = 1
    private(set) var lines: [String] = []
    /// the lines' pending part (tests)
    private(set) var pendingText = ""
    /// the take listens: a flat 2 pt mint caret after the last word (steady: the island's level moves)
    var listening = false { didSet { if listening != oldValue { needsDisplay = true } } }
    /// the text is what was typed: the ok check after the last word, where the caret was. The panel is sized again
    /// for it: the no-shrink rule holds while listening, not for a typed text shorter than what showed live (an
    /// empty black band under one line, dogfood 1.1.0)
    var typed = false { didSet { if typed != oldValue { cached = nil; if typed { tallest = 1 }; needsDisplay = true } } }
    /// typed text with more lines than show (the last shown fades out; tests)
    private(set) var more = false
    /// there is text above the top line shown (tests)
    private(set) var continued = false
    /// the top line's start fades in over this much when it continues text above
    static let continueFade: CGFloat = 28

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var allowsVibrancy: Bool { false }

    func reset() {
        text = ""; pendingFrom = 0; stable = 0; fade = 1; lines = []; pendingText = ""
        anchor = 0; anchorPrefix = ""; tallest = 1; cached = nil
        timer?.invalidate(); timer = nil
        needsDisplay = true
    }

    /// As many lines as the text needs, up to three (typed: up to eight) — and never fewer than this take already showed.
    func fittingHeight(width: CGFloat) -> CGFloat {
        tallest = max(tallest, max(1, IslandLayout.liveLines(total: layout(width: width).count, typed: typed).range.count))
        return LiveTextLines.pad.height + LiveTextLines.below + CGFloat(tallest) * LiveTextLines.lineH
    }

    func lineCount(width: CGFloat) -> Int { layout(width: width).count }
    /// where the only line ends, its ✓ included; the whole width when there are more
    func lastLineEnd(width: CGFloat) -> CGFloat {
        let l = layout(width: width)
        guard l.count == 1 else { return width }
        return LiveTextLines.pad.width + ceil((l[0].1 as NSString).size(withAttributes: [.font: LiveTextLines.font]).width) + 18
    }

    /// `committed` then `pending` (provisional: the piece still being said).
    func show(committed: String, pending: String, animated: Bool) {
        let t = committed + pending
        let old = text as NSString, new = t as NSString
        // what was there stays; only what changed fades in (a revision of the pending words, a rewrite at a seam)
        var common = 0
        let n = min(old.length, new.length)
        while common < n, old.character(at: common) == new.character(at: common) { common += 1 }
        stable = common
        text = t
        pendingFrom = (committed as NSString).length
        pendingText = pending
        fade = animated ? 0 : 1
        fadeStart = CACurrentMediaTime()
        timer?.invalidate()
        timer = nil
        if animated {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] tm in
                guard let self = self else { return tm.invalidate() }
                let k = min(1, (CACurrentMediaTime() - self.fadeStart) / 0.45)
                self.fade = CGFloat(1 - pow(1 - k, 3))
                self.needsDisplay = true
                if k >= 1 { tm.invalidate(); self.timer = nil }
            }
        }
        needsDisplay = true
    }

    /// The text's lines at this width from the anchor on, as (range in `text`, the line).
    private func layout(width: CGFloat) -> [(NSRange, String)] {
        // the island ticks this every frame while it moves: the same text at the same width is laid out once
        if let c = cached, c.text == text, c.width == width { return c.lines }
        // typed: the whole text from its start (it shows from the top); listening: the tail from the anchor
        let out = typed ? typedLines(width: width) : layoutTail(width: width)
        cached = (text, width, out)
        return out
    }
    private var cached: (text: String, width: CGFloat, lines: [(NSRange, String)])?

    private func layoutTail(width: CGFloat) -> [(NSRange, String)] {
        let ns = text as NSString
        guard ns.length > 0 else { return [] }
        // the text before the anchor changed (a seam rewritten, a new take): start over near the end
        if anchor > ns.length || !text.hasPrefix(anchorPrefix) {
            anchor = max(0, ns.length - 240)
            anchorPrefix = ns.substring(to: anchor)
        }
        var out = lineRanges(ns, from: anchor, width: width)
        // more lines than show: the anchor moves to a line start above the visible ones, where the next layout
        // breaks exactly as this one did
        if out.count > LiveTextLines.maxLines + 2 {
            anchor = out[out.count - LiveTextLines.maxLines - 1].0.location
            anchorPrefix = ns.substring(to: anchor)
            out = Array(out.suffix(LiveTextLines.maxLines + 1))
        }
        return out
    }

    /// The typed text's lines, without a widow: a last line of one or two characters beside the check (「变/化 ✓」 —
    /// Chinese breaks anywhere) is laid out again one character narrower, so a character goes down with it — when
    /// that takes no more lines.
    private func typedLines(width: CGFloat) -> [(NSRange, String)] {
        let ns = text as NSString
        let out = lineRanges(ns, from: 0, width: width)
        guard out.count >= 2, let last = out.last?.1.trimmingCharacters(in: .whitespaces), last.count <= 2 else { return out }
        // a little more than one character: at exactly one em a full line of CJK still fits
        let narrower = lineRanges(ns, from: 0, width: width - ceil(LiveTextLines.font.pointSize * 1.25))
        guard narrower.count == out.count, (narrower.last?.1.count ?? 0) > last.count else { return out }
        return narrower
    }

    private func lineRanges(_ ns: NSString, from: Int, width: CGFloat) -> [(NSRange, String)] {
        let tail = ns.substring(from: from)
        let storage = NSTextStorage(string: tail, attributes: [.font: LiveTextLines.font])
        let lm = NSLayoutManager()
        let tc = NSTextContainer(size: NSSize(width: max(40, width - LiveTextLines.pad.width * 2), height: .greatestFiniteMagnitude))
        tc.lineFragmentPadding = 0
        lm.addTextContainer(tc)
        storage.addLayoutManager(lm)
        var out: [(NSRange, String)] = []
        var g = 0
        let glyphs = lm.numberOfGlyphs
        while g < glyphs {
            var r = NSRange()
            _ = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: &r)
            let cr = lm.characterRange(forGlyphRange: r, actualGlyphRange: nil)
            let line = (tail as NSString).substring(with: cr).trimmingCharacters(in: .newlines)
            out.append((NSRange(location: cr.location + from, length: cr.length), line))
            g = max(g + 1, NSMaxRange(r))
        }
        return out
    }

    override func draw(_ dirty: NSRect) {
        let all = layout(width: bounds.width)
        let pick = IslandLayout.liveLines(total: all.count, typed: typed)
        let shown = Array(all[pick.range])
        more = pick.more
        lines = shown.map(\.1)
        continued = !typed && (shown.first?.0.location ?? 0) > 0
        let ink = NSColor(white: 1, alpha: 0.92), dim = NSColor(white: 1, alpha: 0.6)      // neutral, never brand
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byClipping
        let rows = max(shown.count, Int((bounds.height - LiveTextLines.pad.height - LiveTextLines.below) / LiveTextLines.lineH + 0.5))
        let room = bounds.width - LiveTextLines.pad.width * 2
        for (i, (range, line)) in shown.enumerated() {
            let s = NSMutableAttributedString(string: line, attributes: [.font: LiveTextLines.font, .foregroundColor: ink,
                                                                         .paragraphStyle: style])
            let len = (line as NSString).length
            // the pending words (the piece still being said) are quieter until their piece is final
            let pendingAt = min(len, max(0, pendingFrom - range.location))
            if pendingAt < len { s.addAttribute(.foregroundColor, value: dim, range: NSRange(location: pendingAt, length: len - pendingAt)) }
            // what is new on this line since the last update fades in, in its own tone
            let newFrom = min(len, max(0, stable - range.location))
            if newFrom < len, fade < 1 {
                s.enumerateAttribute(.foregroundColor, in: NSRange(location: newFrom, length: len - newFrom)) { v, r, _ in
                    guard let c = v as? NSColor else { return }
                    s.addAttribute(.foregroundColor, value: c.withAlphaComponent(c.alphaComponent * fade), range: r)
                }
            }
            // newest at the bottom while listening (a take that showed more lines before keeps them in place from
            // below); the typed text from the top
            let row = typed ? i : rows - shown.count + i
            let y = LiveTextLines.pad.height + CGFloat(row) * LiveTextLines.lineH + 1
            s.draw(with: NSRect(x: LiveTextLines.pad.width, y: y, width: room, height: LiveTextLines.lineH),
                   options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            // a top line that continues text above: its start fades in from the edge (it doesn't look cut off)
            // typed text with more below the last line shown: that line fades out towards its end (there is more)
            if i == shown.count - 1, more, let ctx = NSGraphicsContext.current,
               let g = NSGradient(starting: NSColor(white: 0, alpha: 0), ending: NSColor(white: 0, alpha: 1)) {
                ctx.saveGraphicsState()
                ctx.compositingOperation = .destinationOut
                g.draw(in: NSRect(x: bounds.width - LiveTextLines.pad.width - 64, y: y - 1, width: 64 + 1, height: LiveTextLines.lineH),
                       angle: 0)
                ctx.restoreGraphicsState()
            }
            if i == 0, continued, let ctx = NSGraphicsContext.current,
               let g = NSGradient(starting: NSColor(white: 0, alpha: 1), ending: NSColor(white: 0, alpha: 0)) {
                ctx.saveGraphicsState()
                ctx.compositingOperation = .destinationOut
                g.draw(in: NSRect(x: LiveTextLines.pad.width - 1, y: y - 1, width: LiveTextLines.continueFade, height: LiveTextLines.lineH),
                       angle: 0)
                ctx.restoreGraphicsState()
            }
            if (listening || typed) && i == shown.count - 1 && !more {
                let tw = min(room, ceil(s.size().width))
                if listening {
                    BrandColor.Island.fill.setFill()
                    NSBezierPath(roundedRect: NSRect(x: LiveTextLines.pad.width + tw + 1.5, y: y + 1, width: 2, height: LiveTextLines.lineH - 3),
                                 xRadius: 1, yRadius: 1).fill()
                } else if let c = LiveTextLines.check {
                    // typed: the ok check (the design system's done shape), where the caret was
                    let x = min(LiveTextLines.pad.width + tw + 5, bounds.width - LiveTextLines.pad.width / 2 - c.size.width)
                    c.draw(in: NSRect(x: x, y: y + (LiveTextLines.lineH - c.size.height) / 2 - 1, width: c.size.width, height: c.size.height),
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
        }
    }

    /// The island's own ok check (BlurtIcon's line family, as the ear's "Sent"), 11 pt, in the island's ok — not SF's
    /// checkmark, whose stroke and ends differ from the check beside it.
    private static let check: NSImage? = BlurtIcon.check.image(size: 11, color: BrandColor.Island.ok, weight: 1.3)
}
