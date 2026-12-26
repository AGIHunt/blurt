// The island (K7): one component at the top centre of the screen that holds the recording controls, the current
// project, voice input, the capture counts and the work in progress. It replaces the recording HUD and the perch.
//
// Geometry — on a screen with a notch (safeAreaInsets.top > 0) the island *is* the notch: pure black, flush with the
// top edge, 10 pt bottom corners, with concave shoulders into the screen edge. When there is something live to show it
// grows "ears" (56 pt; each side wider only for its own content — IslandLayout.earNeed). Both ears grow when both have
// something to say (recording, dictation, a voice note); a standing thing alone is told across the notch as a live
// activity is — its glyph on the left, its value on the right (the cards waiting: stack | 2; captures just landed:
// tray | +3); a moment grows its own side (Peep thinking, an alert, the launch hello). At rest — nothing live — it is the
// bare notch: the inbox's backlog is the menu bar's count and the open island's Inbox row, never a standing number
// beside the notch. A short done state is said in the ears, not a toast: "✓ Sent" after a double tap, "✓ Saved 0:42"
// after a take (earMoment). A screen without a notch (an external display) gets the same island since v1.0.3: a notch
// drawn in its menu bar's row, the built-in notch's width and the menu bar's height (it was a capsule 6 pt under the
// menu bar, hidden when idle; that code is still there behind geo.notch == false). A punch hole (the touch-screen
// MacBook Pro: a 59 pt gap between the menu bar's halves, a 40 pt unsafe band under a 45 pt menu bar) is not a notch:
// macOS draws its own island over it and grows it to about 140 pt while the microphone is on, so the island is hidden
// at rest and, while live, is a capsule floating where macOS's is (5 pt down, 35 pt tall) with its ears outside 185 pt
// (IslandLayout.cutout; ~/.blurt/config.json app.island_cutout_width tunes that width). Hovering 180 ms (or a hotkey)
// opens it: 480 wide, as tall as its content (≤ 420), 22 pt corners; it closes 400 ms after the pointer leaves it and
// the hanging cards (HangingCards.swift), which drop after the same rest (CardReveal.dwell, 180 ms: a brush past the
// notch drops nothing). Resting on the cards' count opens the island after 450 ms (the cards are down by then).
//
// Collapsed (ears)        left                         right
//   idle                  cards waiting (n) — a click   Peep thinking + n processing, else an agent that
//                         brings them down to stay      waits on you (the alert dot), else "+n" for a few seconds as
//                                                       new captures land in the inbox; nothing at all otherwise
//   recording             red dot (1 Hz breath) + time  the pen while latched, else snaps (n, the snap frame), else
//                         (paused: pause bars, amber)   the mic level
//   voice input           Peep listening + the live     duration
//                         wave (open: the mic glyph —
//                         the row has Peep and the wave)
//   dictation             Peep talking (its beak with   clock or style chip (in the last minute the time left, in attention
//                         your voice) + the level;      amber), dots while working or sending, then "Sent" with the
//                         Peep thinking while it works  ok check for 1.6 s after a double tap (dictationSent)
//   a done moment         Peep's peep and hop           the ok check and the words ("Sent", "Saved 0:42")
// Settings → General → "Show the notch when idle" (app.island_idle, on by default; issue #35). Off: what stands — the
// cards' count, Peep thinking over a long organize, an agent waiting — stays out of the ears at rest, and on a screen
// without a notch the drawn notch is gone from the menu bar. What is live still shows (recording, dictation, a voice
// note, a done moment, a toast). The top edge's centre brings it out (the hot zone, 0.25 s), with its cards' count;
// resting on it opens it and drops the cards, as always. On a screen with a notch, hovering the notch opens it.
// Every ear glyph is the BlurtIcon line family at one weight; Peep is the clay character (Ears.swift).
// Each ear's content sits against the island's outer edge (BlurtCore IslandLayout.earOrigin), never centred in its ear.
// Open: IslandContent.swift (home, recording, voice, the project drawer / switcher, one-line toasts).
// Toasts: BlurtCore ToastQueue — the newest reply first, replaced by key, passive lines (launch, jobs) behind replies,
// stale ones dropped, ≥ 5 s and held while the pointer is on one (hovering a toast doesn't open the island under it;
// a click on its line does, and only its button runs its action — ToastQueue.bodyClick).
// Right-click (on the count, anywhere on it): Show N Hanging Cards · Copy All · Organize All · Delete All
// (TakenPanel.islandMenu; cards used in other apps are the Cards panel's History, ⌥H).
// Capabilities (v1.0.23, BlurtCore IslandHome): the island shows only what is switched on. Recording & Items off — no
// project, no switcher, no jobs, no Organize, no Inbox count or "+n" (the index isn't even read); Cards off — no snap
// or voice button, no cards and no count (the cards stay stored and come back with the switch), nothing taken from
// another app's drag; neither — it doesn't open at all: the notch, its ears for what is live, and its toasts.
//
// Motion: the shape is three springs (width, height, corner) — response 0.42 s, damping 0.78 — so it can be
// interrupted at any point; a bump (1.04 → 1, 0.25 s) when it swallows a capture; Reduce Motion = 0.2 s cross-fades.
// Window: a non-activating panel above the menu bar, on all spaces, left out of Blurt's own recordings and snaps by
// their content filters (other tools can capture it: chromeSharing), on the screen with the pointer; mouse-transparent except over the island itself.

import AppKit
import BlurtCore
import QuartzCore

final class IslandPanel: NSPanel {
    var keyable = false
    override var canBecomeKey: Bool { keyable }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// v1.0.23 — drops from other apps on the island (docs/design/drag-drop.md §3): a small transparent panel over the
/// notch (notch + 8 pt; the drawer + 24 pt once it opens), shown only while another app's drag of something the
/// island takes is under way, and gone at mouse-up. The island's own 640×470 panel never becomes the drop target for
/// another app: under its transparent parts a browser's tab strip or upload area must still get its drops.
final class DropCatcher: NSPanel {
    let catchView = CatchView()
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)    // over the island's own panel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        contentView = catchView
        // a window with nothing drawn in it gets no drags (the window server gives a clear pixel's events to what is
        // under it — first build: the catcher came up and every drop went past it): told to take the mouse, and
        // filled with the faintest colour so every pixel of it is there to hit
        ignoresMouseEvents = false
        catchView.wantsLayer = true
        catchView.layer?.backgroundColor = CGColor(gray: 0, alpha: 0.02)
        catchView.registerForDraggedTypes(DropIn.types)
        setAccessibilityElement(false)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

final class CatchView: NSView {
    weak var island: Island?
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { island?.externalOver(s) ?? [] }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { island?.externalOver(s) ?? [] }
    override func draggingExited(_ s: NSDraggingInfo?) { island?.externalLeft() }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool { island?.externalDrop(s) ?? false }
}

final class IslandView: NSView {
    weak var island: Island?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with e: NSEvent) { if island?.key(e) != true { super.keyDown(with: e) } }
    override func mouseDown(with e: NSEvent) { island?.clicked(at: convert(e.locationInWindow, from: nil)) }
    /// Right-click (the ear's count, anywhere on the island): what concerns every hanging card — TakenPanel.islandMenu.
    override func rightMouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        emit(["event": "island_menu"])
        TakenPanel.islandMenu().popUp(positioning: nil, at: p, in: self)
    }
    /// The left ear's count takes its own clicks, even while the open content grows over it.
    override func hitTest(_ p: NSPoint) -> NSView? {
        if let i = island, i.earHit(convert(p, from: superview)) { return self }
        return super.hitTest(p)
    }

    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { island?.dragOver(convert(s.draggingLocation, from: nil)) ?? [] }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { island?.dragOver(convert(s.draggingLocation, from: nil)) ?? [] }
    override func draggingExited(_ s: NSDraggingInfo?) { _ = island?.dragOver(nil) }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        island?.drop(s.draggingPasteboard, at: convert(s.draggingLocation, from: nil)) ?? false
    }
}

final class Island: NSObject, IslandHosting {
    static let earW: CGFloat = 56
    static let openW: CGFloat = 480
    static let maxH: CGFloat = 420
    static let panelSize = CGSize(width: 640, height: 470)

    // MARK: geometry of the current screen (panel coordinates: y down from the screen's top edge)

    struct Geo {
        var notch = false
        var notchW: CGFloat = 0, notchH: CGFloat = 0
        var top: CGFloat = 0           // the island's top edge (0 with a notch, under the menu bar without)
        var row: CGFloat = 30          // height of the ears row
        var cx: CGFloat = 320          // centre x in the panel
        var drawn = false              // no notch on this screen: the island draws one in the menu bar's row
        var rest: CGSize?              // a punch hole: the shape at rest is only the hole (IslandLayout.cutout)
    }

    /// "Show the notch when idle" (app.island_idle): off hides what stands at rest (see the header).
    static var showsAtRest: Bool = Config.shared["app.island_idle"] as? Bool ?? true {
        didSet {
            guard showsAtRest != oldValue else { return }
            Config.shared.set("app.island_idle", showsAtRest ? nil : false)
            emit(["event": "island_idle_setting", "show": showsAtRest])
            island.refresh()
        }
    }
    /// Tests: whether the island is drawn now, what each ear says, and the hot zone's reveal.
    var shownNow: Bool { capsuleVisible }
    var earsNow: [String] { [left.content, right.content].map { "\($0)" } }
    func testReveal() { revealed = true; refresh() }
    /// At rest with "Show the notch when idle" off, and not brought out: nothing that stands is shown.
    private var quietAtRest: Bool { !Island.showsAtRest && !revealed && !open && drawer == nil }

    private(set) var screen: NSScreen?
    private var geo = Geo()
    private var panel: IslandPanel?
    private var view: IslandView!
    private let shape = CAShapeLayer()
    private let ears = CALayer()
    private let left = EarSlot(), right = EarSlot()
    let content = IslandContent()
    private let clip = FlippedView()
    private var driver: MotionDriver?
    /// The lit lower edge: the island as a key, its wall 3 pt under it in the colour of the key at work (`edgeColor`). It
    /// comes out in 110 ms and goes the same way; with live words joined under the island their panel has it instead.
    private let edge = CAShapeLayer()
    private var edgeAmount: CGFloat = 0

    private var w = Spring(200, response: 0.42, damping: 0.78)
    private var h = Spring(32, response: 0.42, damping: 0.78)
    private var r = Spring(10, response: 0.42, damping: 0.78)
    /// How far the shape's centre sits right of the notch's: an ear on one side only grows that side (half its width).
    private var dx = Spring(0, response: 0.42, damping: 0.78)
    private var vis = Spring(0, response: 0.3, damping: 1)       // capsule screens: shown or not
    private var bumpStart: CFTimeInterval = 0
    private var shapeMoving = false
    /// The outline last drawn (its path and shadow path are made again only when it changes).
    private var lastOutline: (rect: CGRect, radius: CGFloat, notch: Bool, lifted: Bool)?

    // MARK: state

    enum Drawer: Equatable { case switcher, drop }
    private(set) var drawer: Drawer?
    private var hoverSince: CFTimeInterval?
    private var awaySince: CFTimeInterval?
    private var hotSince: CFTimeInterval?
    private var revealed = false                 // capsule screens: brought out by the hot zone
    private var sticky = false
    private(set) var open = false
    private var confirmingDiscard = false
    private var dragActive = false
    private var dropped = false
    private(set) var cardCount = 0
    private var reviewCount = 0
    private var reviewLoaded = false
    /// New captures landed in the inbox: "+n" in the right ear until then (news, not a standing count).
    private var newsUntil: CFTimeInterval = 0
    private var newsCount = 0
    static let newsSeconds: CFTimeInterval = 4.5
    /// The widest words a done moment says in the ear (≈ "✓ Copied", "✓ 已复制"); longer lines stay toasts.
    static let earMomentMaxText: CGFloat = 96
    /// The toasts (BlurtCore ToastQueue: newest first, replaced by key, stale ones dropped, ≥ 5 s, paused while
    /// pointed at). The one showing is `toastNow`.
    private let toastQ: ToastQueue<Toast> = {
        let q = ToastQueue<Toast>()
        q.floorSeconds = Double(ProcessInfo.processInfo.environment["BLURT_TOAST_MIN_SECONDS"] ?? "") ?? 0   // tests: time to screenshot
        q.onGone = { e in
            emit(["event": "island_toast_gone", "text": e.text])
            e.payload.gone?()
        }
        return q
    }()
    var toastNow: Toast? { toastQ.current?.payload }
    /// A short done moment in the ears ("✓ Sent" after a double tap, "✓ Saved 0:42"): the source's glyph on the left
    /// (when it has one), the ok check and the words on the right — until then. No toast for a word or two.
    private var momentUntil: CFTimeInterval = 0
    private var moment: (lead: BlurtIcon?, text: String)?
    /// The launch hello (Peep turns to you and blinks in the right ear, then goes): until then.
    private var helloUntil: CFTimeInterval = 0
    /// Tests: dictation's working ears held for a look (`testWorkingEars`).
    private var testWorking: (polishing: Bool, until: CFTimeInterval)?
    private var hatches: [Hatch] = []
    /// Captures are being organised (Peep thinks in the ear and in the menu bar).
    var organizing: Bool { hatches.contains { $0.ended == nil } }
    private(set) var started = false
    var watch: RecordingWatch?

    struct Toast {
        var text: String
        var actionTitle: String?
        var action: (() -> Void)?
        var art: NSView?
        /// How long it shows: at least 5 s whatever is asked (ToastQueue.minSeconds), and it waits while pointed at.
        var seconds: Double = 5
        /// Shown at once, also over the open island (an Undo for something just done on the cards under it); other
        /// toasts wait until the island closes.
        var overOpen = false
        /// What the toast is about ("Deleted · Undo"): a toast with the same key takes its place — its text and its
        /// action — instead of being dropped as a repeat, so a second delete's Undo is never lost behind the first's.
        var key: String?
        /// A project's key badge before the text ("Filed to …").
        var badge: (text: String, color: NSColor)?
        /// A small icon before the text: `.check` for a done toast (Saved, Copied), in the island's ok green (§2.3).
        var icon: BlurtIcon?
        /// A small mark before the detail line (the text after its "\n"): a peck's state — the ✓ for done, the ⚠
        /// for to verify, the same marks a toast leads with — in shape and colour.
        var detailMark: (icon: BlurtIcon, color: NSColor)?
        /// Not a reply to what the user just did (a launch message, a job that finished, a reminder): it waits behind
        /// every reply instead of taking the slot (ToastQueue).
        var passive = false
        /// Work still under way that the user just asked for ("Translating…"): the spinner in the leading slot and no
        /// trailing dots, as a passive line at work has — a reply, so it takes the slot at once.
        var working = false
        /// It went without being acted on (expired, replaced, superseded, stale, dropped — ToastQueue.onGone): the
        /// main window's page toast answers its page "gone" here, so the page never waits on an Undo that's gone.
        var gone: (() -> Void)?
        /// A question: the text wraps, two answers under it (also over the open island). `action` is the first
        /// answer. It goes after its `seconds` like any toast (going is its "no": `gone`); only `.infinity` (Island.ask,
        /// the kept text) waits until one is chosen.
        var secondTitle: String?
        var second: (() -> Void)?
        /// A third answer, as quiet, left of the second (a take saved with no agent: Set Up an Agent…, Copy Phrase,
        /// Show in Finder).
        var thirdTitle: String?
        var third: (() -> Void)?
        /// A question's quoted text, under it in the quiet colour (the dictated text the island keeps)
        var quote: String?
        /// how many lines of it show
        var quoteLines = 3
        /// Called each time it goes up on the island (a line explained "the first couple of times" counts a showing,
        /// not a post that waited and went stale unseen).
        var onShown: (() -> Void)?
        var isQuestion: Bool { secondTitle != nil }

        init(text: String, actionTitle: String?, action: (() -> Void)?) {
            self.text = text
            self.actionTitle = actionTitle
            self.action = action
        }
    }

    /// A question in the island that stays until answered (two answers, the first is the suggested one).
    func ask(_ text: String, _ first: String, _ a: @escaping () -> Void, _ second: String, _ b: @escaping () -> Void) {
        var t = Toast(text: text, actionTitle: first, action: a)
        t.secondTitle = second
        t.second = b
        t.seconds = .infinity
        toast(t)
    }

    final class Hatch {
        let session: URL
        var captures: [Int]
        var job: String?
        let since = CACurrentMediaTime()
        let born = Date()
        var ended: (at: CFTimeInterval, ok: Bool, items: Int)?
        init(session: URL, captures: [Int]) { self.session = session; self.captures = captures }
    }

    var isRecording: Bool { rec.map { !$0.stopping } ?? false }
    var rec: Recorder? { (NSApp.delegate as? App)?.rec }

    /// The island as it is drawn now, in screen coordinates.
    var frameOnScreen: NSRect {
        guard let p = panel else {
            let s = NSScreen.main?.frame ?? .zero
            return NSRect(x: s.midX - 100, y: s.maxY - 32, width: 200, height: 32)
        }
        return NSRect(x: p.frame.minX + shapeMinX, y: p.frame.maxY - geo.top - h.value, width: w.value, height: h.value)
    }

    /// The notch's middle on its screen: where the island's own middle comes to rest once both its sides are out (at rest
    /// one side may be longer).
    var notchMidX: CGFloat { panel.map { $0.frame.minX + geo.cx } ?? frameOnScreen.midX }

    /// The shape's corner radius now (the hanging cards' lip joins its bottom corners).
    var cornerRadiusNow: CGFloat { r.value }

    /// The pointer is on the island (the hanging cards stay down meanwhile).
    var pointerInside: Bool { hoverSince != nil }
    /// …and has rested there CardReveal.dwell: the cards come down (brushing past the notch drops nothing).
    var pointerDwelled: Bool { CardReveal.dwelled(since: hoverSince, now: CACurrentMediaTime()) }
    private var cardsCalled = false
    /// The cards stay down whatever the pointer does: the island is open by a key or a command (until the pointer has
    /// come and gone), a drawer is open, or a card is being dragged.
    var holdsCards: Bool { (open && sticky) || dragActive || drawer != nil }

    /// The ear holding the hanging cards' count (their stack and the number together), where it is drawn now (panel
    /// coordinates): the left ear, or the right one while Peep or its news holds the left — nil when it isn't showing
    /// (no cards, recording, voice input, or the open island's content has taken the ears row).
    private var cardsEarRect: CGRect? {
        guard cardCount > 0, Capability.cards.isOn, !isRecording, !VoiceInput.shared.active, ears.opacity > 0.3 else { return nil }
        if case .cards = left.content, left.layer.opacity > 0.5 {
            if geo.notch { return CGRect(x: geo.cx - geo.notchW / 2 - earNeed.left, y: geo.top, width: earNeed.left, height: geo.row) }
            return CGRect(x: shapeMinX, y: geo.top, width: left.width + 28, height: geo.row)
        }
        if case .cards = right.content, right.layer.opacity > 0.5 {
            if geo.notch { return CGRect(x: geo.cx + geo.notchW / 2, y: geo.top, width: earNeed.right, height: geo.row) }
            return CGRect(x: shapeMinX + w.value - right.width - 28, y: geo.top, width: right.width + 28, height: geo.row)
        }
        return nil
    }

    /// The right ear while a voice note listens (its clock, with the list mark while Structured): a click toggles
    /// Structured, as a click on the island does for dictation.
    private var rightEarRect: CGRect? {
        guard VoiceInput.shared.active, right.layer.opacity > 0.5, ears.opacity > 0.3 else { return nil }
        if geo.notch { return CGRect(x: geo.cx + geo.notchW / 2, y: geo.top, width: earNeed.right, height: geo.row) }
        return CGRect(x: shapeMinX + w.value - right.width - 28, y: geo.top, width: right.width + 28, height: geo.row)
    }

    /// A click there goes to the island itself (not to the open content growing over it): see clicked(at:).
    func earHit(_ p: NSPoint) -> Bool {
        (cardsEarRect?.contains(p) ?? false) || (rightEarRect?.contains(p) ?? false)
    }

    // MARK: setup

    func start() {
        guard !started else { return }
        started = true
        ensurePanel(on: screenWithPointer())
        JobStore.shared.start()
        // JobNotifier owns JobStore.onChange (the one listener) and re-posts every change; setting onChange here was
        // overwritten by it, so the ear never learned its job ended (it went on until the 120 s timeout)
        NotificationCenter.default.addObserver(forName: .blurtJobsChanged, object: nil, queue: .main) { [weak self] n in
            self?.jobsChanged(n.userInfo?["jobs"] as? [Job] ?? [])
        }
        ProjectStore.shared.onChange = { [weak self] in self?.refresh() }
        // a capability switched on or off (Home, Settings, config.json): what is its goes from the island, or comes back
        NotificationCenter.default.addObserver(forName: Capability.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.capabilitiesChanged()
        }
        refreshReviewCount()
        // often enough that captures landing are news while they are new ("+3" in the ear)
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refreshReviewCount() }
        // a click anywhere else closes the open island (its projects, the switcher): it no longer stays down over
        // the app the user went back to (v1.0.4 report). Global: a click in another app; local: another Blurt window.
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async { self?.clickedElsewhere() }
        }
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            if let self, e.window !== self.panel { self.clickedElsewhere() }
            return e
        }
        refresh()
        // blurt is running: a short hello in the ear once the panel is up (Alcove and NotchNook say hello too)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.hello() }
    }

    /// Tests: one of Peep's ear states held `seconds` for a look, without a microphone, a take or a job — talking
    /// (dictation, a made-up voice), listening (a voice note), thinking (organising 3), done (sorted: +5), error (sorting
    /// failed). `nil` ends it.
    func testPeepEars(_ state: PeepState?, seconds: Double) {
        testPeep = state.map { ($0, CACurrentMediaTime(), CACurrentMediaTime() + seconds) }
        if state == .hello { testPeep = nil; toastQ.dismissCurrent(); hello() }
        emit(["event": "island_test_peep", "state": state?.rawValue ?? NSNull()])
        refresh()
    }
    private var testPeep: (state: PeepState, since: CFTimeInterval, until: CFTimeInterval)?

    /// Peep's own moments across the notch: Peep left, its words or count right ("Blurt is ready", "3", "+5", "Not
    /// sorted"). False for anything else.
    private func peepAcross(_ r: EarSlot.Content) -> Bool {
        switch r {
        case .hello:
            left.set(.hello)
            right.set(.text(Loc.t("capture.island.hello", table: "Capture"), mono: false))
        case .thinking(let n):
            left.set(.peep(.thinking))
            right.set(.text(Loc.number(n), mono: true))
        case .sorted(let since, let ok, let n):
            left.set(.sorted(since: since, ok: ok, n: 0))
            right.set(.text(ok ? "+" + Loc.number(n) : Loc.t("capture.island.sort_failed", table: "Capture"), mono: ok,
                            attn: !ok))
        default: return false
        }
        return true
    }
    /// A made-up voice for the test states: words about every 0.3 s, louder and softer.
    static func testVoice(_ t: Double) -> Float {
        Float(max(0, 0.55 * sin(t * 11) + 0.35 * sin(t * 2.7 + 1) + 0.1))
    }

    /// Tests: dictation's working ears — Peep thinking and the dots — held `seconds` for a look: on a fast Mac a take's
    /// working moment lasts a tenth of a second.
    func testWorkingEars(polishing: Bool, seconds: Double) {
        testWorking = (polishing, CACurrentMediaTime() + seconds)
        refresh()
    }

    /// The launch hello: Peep turns to you and blinks in the right ear (the hello clip), then goes — the one sign at launch that blurt is
    /// there (the island is the bare notch at rest). Not over something live.
    func hello() {
        guard !isRecording, !VoiceInput.shared.active, !Dictation.shared.busy, toastNow == nil, !open, drawer == nil else { return }
        helloUntil = CACurrentMediaTime() + EarSlot.helloSeconds
        emit(["event": "island_hello", "wall": Date().timeIntervalSince1970])
        refresh()
    }

    /// The capability switches changed (BlurtCore IslandHome has the rules): with Recording & Items off the switcher
    /// closes and the Inbox's count and news are forgotten; with Cards off the cards under the notch are put away
    /// (they stay stored: HangingCards.refresh) and a drag from another app is let go; with neither, the island
    /// closes — its home has nothing on it.
    private func capabilitiesChanged() {
        let off = Capability.off
        if off.contains(.recording) {
            if drawer == .switcher { closeSwitcher() }
            reviewCount = 0
            reviewLoaded = false
            newsCount = 0
            newsUntil = 0
        }
        if !IslandHome.drop(off: off).hang, external != nil { endExternal() }
        // (a card being dragged over the drawer: without projects there is nothing left in it to drop on)
        if drawer == .drop, external == nil, !IslandHome.drop(off: off).projects { drawer = nil }
        if open, !canOpen { setOpen(false) }
        hanging.refresh(quiet: true)
        emit(["event": "island_capabilities", "off": off.map(\.rawValue).sorted(), "opens": canOpen, "cards": cardCount])
        refreshReviewCount()
        refresh()
    }

    /// The open island has something on it: its home (a project, buttons, rows — IslandHome.opens), or what is live
    /// (a take, a voice note).
    private var canOpen: Bool { IslandHome.opens() || isRecording || VoiceInput.shared.active }

    var screenUnderPointer: NSScreen { screenWithPointer() }
    func moveTo(_ s: NSScreen) { if s != screen { ensurePanel(on: s) } }
    func clearToast() { toastQ.dismissCurrent() }

    private func screenWithPointer() -> NSScreen { pointerScreen() ?? NSScreen.main ?? NSScreen.screens[0] }

    /// The screen under the pointer. Scripted visual checks (test commands only) can pin the island instead:
    /// BLURT_ISLAND_SCREEN=notch → the screen with a notch (else the first), =plain → one without (else the first),
    /// whatever the pointer does.
    private static let pinnedScreen: String? = {
        let env = ProcessInfo.processInfo.environment
        guard env["BLURT_TEST_COMMANDS"] == "1", let s = env["BLURT_ISLAND_SCREEN"], ["notch", "plain"].contains(s) else { return nil }
        return s
    }()
    private func pointerScreen() -> NSScreen? {
        if let pin = Island.pinnedScreen {
            if #available(macOS 12.0, *), let n = NSScreen.screens.first(where: { ($0.safeAreaInsets.top > 0) == (pin == "notch") }) { return n }
            return NSScreen.screens.first
        }
        let m = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(m, $0.frame, false) }
    }

    /// Scripted pointer tests (test commands only): BLURT_ISLAND_DX=-560 draws the island that far left of the screen's
    /// middle (same shape), so a test's pointer never touches another Blurt's island at the notch.
    static let testOffset: CGFloat = {
        let env = ProcessInfo.processInfo.environment
        guard env["BLURT_TEST_COMMANDS"] == "1", let dx = env["BLURT_ISLAND_DX"].flatMap(Double.init) else { return 0 }
        return CGFloat(dx)
    }()

    /// Visual checks (test commands only): BLURT_ISLAND_NOTCH=0 draws it as on a screen without a notch.
    static let testNoNotch: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["BLURT_TEST_COMMANDS"] == "1" && env["BLURT_ISLAND_NOTCH"] == "0"
    }()

    /// The built-in screen's notch width, which a screen without a notch borrows (185 pt, a 14" MacBook Pro's, when no
    /// screen has one).
    static var builtInNotchWidth: CGFloat {
        if #available(macOS 12.0, *), let n = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }),
           let l = n.auxiliaryTopLeftArea, let r = n.auxiliaryTopRightArea {
            return Island.cutout(on: n, left: l, right: r).live.width
        }
        return 185
    }

    /// The island's middle on a screen with a notch or a punch hole (IslandLayout.cutout). The width the ears keep
    /// clear of beside a punch hole can be tuned in ~/.blurt/config.json: {"app": {"island_cutout_width": 200}}.
    static func cutout(on s: NSScreen, left l: NSRect, right r: NSRect) -> IslandLayout.Cutout {
        let live = (Config.shared["app.island_cutout_width"] as? Double).map { CGFloat($0) } ?? IslandLayout.punchHoleLiveWidth
        return IslandLayout.cutout(gap: s.frame.width - l.width - r.width, safeTop: s.safeAreaInsets.top,
                                   menuBar: max(s.frame.maxY - s.visibleFrame.maxY, 24), liveWidth: live)
    }

    private func ensurePanel(on s: NSScreen) {
        var g = Geo()
        let menuH = max(s.frame.maxY - s.visibleFrame.maxY, 24)
        if #available(macOS 12.0, *), !Island.testNoNotch, s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea,
           let r = s.auxiliaryTopRightArea {
            g.notch = true
            let c = Island.cutout(on: s, left: l, right: r)
            g.notchW = c.live.width
            g.notchH = c.live.height
            if c.rest != c.live { g.rest = c.rest }
            g.top = c.top                     // a punch hole: floating, as macOS's own island (IslandLayout.cutout)
            g.row = g.notchH
            g.cx = Island.panelSize.width / 2 + ((l.maxX + r.minX) / 2 - s.frame.midX)
        } else {
            // a screen without one (an external display): the same island, drawn as a notch in its menu bar's row — as
            // wide as the built-in screen's notch, as tall as this menu bar
            g.notch = true
            g.drawn = true
            g.notchW = Island.builtInNotchWidth
            g.notchH = menuH
            g.top = 0
            g.row = g.notchH
            g.cx = Island.panelSize.width / 2
        }
        let f = NSRect(x: s.frame.midX - Island.panelSize.width / 2 + Island.testOffset, y: s.frame.maxY - Island.panelSize.height,
                       width: Island.panelSize.width, height: Island.panelSize.height)
        if panel == nil {
            let p = IslandPanel(contentRect: f, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.isFloatingPanel = true          // (before the level: it resets the level to .floating)
            p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            p.hidesOnDeactivate = false
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.acceptsMouseMovedEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.sharingType = chromeSharing
            p.setAccessibilityTitle(Loc.t("capture.island.ax", table: "Capture"))
            let v = IslandView(frame: NSRect(origin: .zero, size: f.size))
            v.island = self
            v.wantsLayer = true
            v.registerForDraggedTypes([capturePasteboardType])
            p.contentView = v
            view = v
            panel = p
            build()
            let d = MotionDriver(view: v)
            d.tick = { [weak self] dt in self?.frame(dt) ?? false }
            // at rest the poll (pointer, hover) also keeps a resting toast's clock: a toast that just sits there needs no
            // frames; the next one (or none) wakes the shape
            d.idle = { [weak self] in
                guard let self else { return }
                let now = CACurrentMediaTime()
                self.poll(now)
                guard self.toastNow != nil || !self.toastQ.waiting.isEmpty else { return }
                let before = self.toastQ.current?.order
                self.tickToasts(now)
                self.content.tick(now)
                if self.toastQ.current?.order != before { self.wake() }
            }
            d.idleRate = 1.0 / 15
            driver = d
            // Peep in the ear pauses while the panel can't be seen (another space's full-screen app, a sleeping screen)
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: p, queue: .main) { [weak self] _ in
                self?.earsSeen()
            }
        }
        let moved = screen != s
        screen = s
        geo = g
        panel?.setFrame(f, display: false)
        view.frame = NSRect(origin: .zero, size: f.size)
        if moved {
            let t = target()
            w.value = t.w; h.value = t.h; r.value = t.r; dx.value = t.dx
            w.snap(); h.snap(); r.snap(); dx.snap()
        }
        panel?.orderFrontRegardless()
        wake()
    }

    private func build() {
        guard let root = view.layer else { return }
        shape.fillColor = NSColor.black.cgColor
        shape.shadowColor = NSColor.black.cgColor
        shape.shadowOpacity = 0
        shape.shadowRadius = 8                 // flat (BA-8): enough to part the open island from the page under it
        shape.shadowOffset = CGSize(width: 0, height: 3)
        edge.actions = EarSlot.noActions
        edge.isHidden = true
        root.addSublayer(edge)
        root.addSublayer(shape)
        ears.addSublayer(left.layer)
        ears.addSublayer(right.layer)
        root.addSublayer(ears)
        content.island = self
        content.wantsLayer = true
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true
        clip.alphaValue = 0
        clip.addSubview(content)
        view.addSubview(clip)
    }

    func orderFront() { panel?.orderFrontRegardless() }

    /// The ears row (the notch's height, or the capsule's) and the notch's width in it (0 without a notch).
    var rowHeight: CGFloat { geo.row }
    var notchGap: CGFloat { geo.notch ? geo.notchW : 0 }

    // MARK: what the island should look like now

    /// Only what is live: recording, listening, the cards waiting, processing, an agent waiting on you, captures that
    /// just landed. The inbox's backlog is not live — it is the menu bar's count and the open island's Inbox row.
    private var earsWanted: (left: Bool, right: Bool) {
        if isRecording || VoiceInput.shared.active || Dictation.shared.busy || Dictation.shared.sendQueued { return (true, true) }
        if let tw = testWorking, CACurrentMediaTime() < tw.until { return (true, true) }
        // what updateEars put there: a standing thing alone already takes both sides (glyph | value)
        return (left.content != .none, right.content != .none)
    }

    /// Each ear's width beside the notch: its own content's need, 0 when it says nothing (IslandLayout.earNeed).
    private var earNeed: (left: CGFloat, right: CGFloat) {
        let e = earsWanted
        return (IslandLayout.earNeed(content: left.width, shown: e.left), IslandLayout.earNeed(content: right.width, shown: e.right))
    }

    /// "+n" in the right ear: captures landed in the inbox in the last few seconds.
    private var inboxNews: Bool { newsCount > 0 && CACurrentMediaTime() < newsUntil && Capability.recording.isOn }

    /// The shape's left edge in the panel (its centre is the notch's, moved by `dx` while one ear shows).
    private var shapeMinX: CGFloat { geo.cx + dx.value - w.value / 2 }

    /// The middle of the shape now, in the screen's coordinates, when the island is on that screen and shows: what hangs under it lines up
    /// with it (RemoteBanner).
    func shapeMidX(on s: NSScreen) -> CGFloat? {
        guard let panel, let screen, screen.frame == s.frame, capsuleVisible else { return nil }
        return panel.frame.minX + geo.cx + dx.value
    }

    /// The shape's target: (width, height, corner radius, centre offset). `toast`: false — what it would be without
    /// the toast showing (the live-text panel's width goes by that).
    private func target(toast: Bool = true) -> (w: CGFloat, h: CGFloat, r: CGFloat, dx: CGFloat) {
        let e = earsWanted
        let anyEar = e.left || e.right
        if open || drawer != nil {
            return (content.preferredWidth, min(Island.maxH, content.fittingHeight), 22, 0)
        }
        if toast, toastNow != nil {
            return (min(Island.openW, max(toastFloor, content.toastWidth)), content.fittingHeight, 20, 0)
        }
        if geo.notch {
            // each side as wide as its own content: "✓ Sent" widens the right ear only; a moment on one side grows that side
            let n = earNeed
            if n.left == 0, n.right == 0, let r = geo.rest { return (r.width, r.height, 10, 0) }
            if liveWide { return (IslandLayout.liveWidth(notchWidth: geo.notchW), geo.notchH, hangs ? 0 : geo.top > 0 ? geo.notchH / 2 : 12, 0) }
            // beside a punch hole a capsule, as macOS's island it wraps; a notch's ears have 10 pt corners
            return (geo.notchW + n.left + n.right, geo.notchH, geo.top > 0 ? geo.notchH / 2 : 10,
                    IslandLayout.earShift(left: n.left, right: n.right))
        }
        if liveWide { return (IslandLayout.livePanelMinWidth, 30, hangs ? 0 : 15, 0) }
        let cw = max(120, (e.left ? left.width + 24 : 0) + (e.right ? right.width + 24 : 0) + (anyEar ? 8 : 0))
        return (anyEar || revealed ? max(cw, revealed && !anyEar ? 150 : 0) : 120, 30, 15, 0)
    }

    /// Dictation or a voice note is on (or their words, or ⌥T's card, still hang under the island): the closed island is
    /// as wide as what hangs under it, from the start, so no step shows when the words come.
    private var liveWide: Bool {
        let hanging = LiveTranscript.shared.shown || ScreenTextCard.shared.shown || CountdownView.current != nil
        guard !isRecording else { return hanging }
        return hanging
            || LiveTranscript.enabled && (VoiceInput.shared.active || Dictation.shared.busy || Dictation.shared.sendQueued || testLive)
    }
    /// The live words, ⌥T's card or a recording's countdown are joined under it: one black shape, so the island has no lower corners of its own.
    private var hangs: Bool { LiveTranscript.shared.joined || ScreenTextCard.shared.joined || CountdownView.current?.joined == true }
    /// Something can hang joined under it: not under a toast, which is as wide as its own line.
    var joins: Bool { toastNow == nil }
    private var testLive: Bool { testPeep.map { [.talking, .listening].contains($0.state) } ?? false || testWorking != nil }

    /// The colour of what is going on, for the lit lower edge: the key's own. Idle, sent, saved: none.
    var edgeColor: NSColor? {
        if let rec = rec, rec.sessionStart.isValid, RecordingDone.text == nil {
            return rec.isPaused ? BrandColor.Island.attn : BrandColor.Key.coral.face
        }
        if VoiceInput.shared.active { return BrandColor.Key.white.wall }
        if Dictation.shared.busy {
            // (a tap that may still become a double tap waits: Dictation.glowOn)
            return Dictation.shared.phase == .listening ? (Dictation.shared.glowOn ? BrandColor.Key.mint.wall : nil) : Island.workingEdge
        }
        if let tp = testPeep, CACurrentMediaTime() < tp.until {
            return tp.state == .talking ? BrandColor.Key.mint.wall : tp.state == .listening ? BrandColor.Key.white.wall : nil
        }
        return testWorking != nil || Dictation.shared.sendQueued ? Island.workingEdge : nil
    }
    /// transcribing, polishing: the same colour, turned down
    static let workingEdge = BrandColor.Key.mint.wall.blended(withFraction: 0.5, of: .black) ?? BrandColor.Key.mint.wall

    /// A toast's shape is never narrower than this: the notch with both ears, or the capsule's minimum — and its
    /// content spans all of it (IslandLayout.toast), so the text lines up with the island's edges.
    var toastFloor: CGFloat { IslandLayout.toastFloor(notchWidth: geo.notch ? geo.notchW : nil) }

    /// The width the island is settling to (not the spring's value now), as it is without a toast: the live-text
    /// panel goes by it, so its words don't re-wrap while the shape springs — nor when a toast (⇧'s style, "nothing
    /// heard") grows the island for a few seconds during a take.
    var restingWidth: CGFloat { target(toast: false).w }

    private var capsuleVisible: Bool {
        // a drawn notch (no notch on this screen) is left out at rest when the user said so (app.island_idle); a punch
        // hole floats under the menu bar's top edge, so a notch drawn flush around it at rest is left out too
        (geo.notch && geo.rest == nil && !(geo.drawn && !Island.showsAtRest)) || open || drawer != nil || toastNow != nil || revealed
            || earsWanted.left || earsWanted.right
    }

    func refresh() {
        updateEars()
        content.rebuild()
        wake()
    }

    func wake() { driver?.wake() }

    // MARK: animation

    private func frame(_ dt: CGFloat) -> Bool {
        let now = CACurrentMediaTime()
        poll(now)
        tickToasts(now)
        if isRecording || VoiceInput.shared.active || Dictation.shared.busy || dictationMoment || momentUntil > 0 {
            updateEars()        // the time, the level, the wave; the end of a done moment
        }
        if let tw = testWorking { if now < tw.until { updateEars() } else { testWorking = nil; updateEars() } }
        if let tp = testPeep { if now < tp.until { updateEars() } else { testPeep = nil; updateEars() } }
        if helloUntil > 0, now >= helloUntil {                                     // the hello is over: the bare notch
            helloUntil = 0
            updateEars()
            emit(["event": "island_hello_end", "wall": Date().timeIntervalSince1970])
        }
        if newsUntil > 0, now >= newsUntil { newsUntil = 0; newsCount = 0; updateEars() }    // the news is old: the ear goes
        let t = target()
        w.target = t.w; h.target = t.h; r.target = t.r; dx.target = t.dx
        if hangs { r.snap() }                 // (no corner shows for a moment above the words)
        vis.target = capsuleVisible ? 1 : 0
        let reduce = reduceMotion
        if reduce {
            w.snap(); h.snap(); r.snap(); dx.snap()
            vis.value += (vis.target - vis.value) * min(1, dt / 0.2 * 1.2)
        } else {
            _ = w.step(dt); _ = h.step(dt); _ = r.step(dt); _ = dx.step(dt); _ = vis.step(dt)
        }
        let bt = now - bumpStart
        let bump: CGFloat = reduce || bt > 0.25 ? 1 : 1 + 0.04 * (1 - Ease.outCubic(CGFloat(bt / 0.25)))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let rect = CGRect(x: shapeMinX, y: geo.top, width: w.value, height: max(1, h.value))
        let lifted = h.value > geo.row + 8
        // set only what changed: a new path (and a shadow along it, so the shadow isn't found from the pixels) only
        // when the outline moves
        let outline = (rect: rect, radius: r.value, notch: geo.notch, lifted: lifted)
        if lastOutline.map({ $0 != outline }) ?? true {
            lastOutline = outline
            let p = Island.path(rect, radius: r.value, shoulders: geo.notch && geo.top == 0)
            shape.path = p
            shape.shadowPath = lifted ? p : nil
        }
        let opacity = Float(max(0, min(1, vis.value)))
        if shape.opacity != opacity { shape.opacity = opacity }
        let shadow: Float = lifted ? Float(min(0.2, (h.value - geo.row) / 200)) : 0
        if shape.shadowOpacity != shadow { shape.shadowOpacity = shadow }
        if bump != 1 {
            let c = CGPoint(x: rect.midX, y: geo.top + h.value / 2)
            var tr = CATransform3DMakeTranslation(c.x, c.y, 0)
            tr = CATransform3DScale(tr, bump, bump, 1)
            tr = CATransform3DTranslate(tr, -c.x, -c.y, 0)
            shape.transform = tr
            ears.transform = tr
        } else {
            shape.transform = CATransform3DIdentity
            ears.transform = CATransform3DIdentity
        }
        layoutEars(rect, now: now)
        updateEdge(dt, under: rect)
        // the open content: from the top of the shape (home and the drawer use the ears row, beside the notch),
        // revealed as it grows, clipped to it — only the bottom corners round
        let cw = content.preferredWidth
        let clipFrame = NSRect(x: rect.minX, y: geo.top, width: rect.width, height: rect.height)
        if clip.frame != clipFrame { clip.frame = clipFrame }
        let corner = min(r.value, rect.height / 2)
        // a floating island (beside a punch hole) rounds its top corners too
        let corners: CACornerMask = geo.top > 0 ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                                                : [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        if let l = clip.layer, l.cornerRadius != corner || l.maskedCorners != corners {
            l.cornerRadius = corner
            l.maskedCorners = corners
        }
        // home grows from its left edge: Peep and the project lead it out as the shape widens (the right side's buttons
        // are uncovered as it reaches them), so a Peep riding over from the ear never sits on the name
        var cx0 = geo.cx - cw / 2 - rect.minX
        if content.usesRow, drawer == nil, toastNow == nil, !isRecording { cx0 = max(cx0, 0) }
        let contentFrame = NSRect(x: cx0, y: 0, width: cw, height: Island.maxH)
        if content.frame != contentFrame { content.frame = contentFrame }
        let grown = (h.value - geo.row) / max(1, content.fittingHeight - geo.row)
        let showing = open || drawer != nil || toastNow != nil
        let reveal = showing ? max(0, min(1, (grown - 0.55) / 0.35)) : 0
        clip.alphaValue = reveal * CGFloat(shape.opacity)
        // the content under a 0 alpha (closed, or a live take's ears) is hidden, not just faded: the accessibility tree
        // flattens the clip away, so VoiceOver and layoutcheck found home's Snap / Voice note / Inbox there, laid out at
        // the open width past the closed shape — outside the panel
        let unseen = clip.alphaValue <= 0.01
        if content.isHidden != unseen { content.isHidden = unseen }
        // the ears make way for the open content when it uses their row — but a riding Peep is handed over, not faded
        let riding = showing ? peepRide : nil
        content.contentSeen(!unseen, peepHeld: riding == false)
        ears.opacity = shape.opacity * Float(content.usesRow && showing && riding == nil ? 1 - reveal : 1)
        if let arrived = riding {
            if left.layer.opacity > 0 { left.layer.opacity = arrived ? 0 : 1 }
            right.layer.opacity *= Float(1 - reveal)
        }
        CATransaction.commit()
        content.tick(now)
        hanging.islandMoved()
        LiveTranscript.shared.islandMoved()
        ScreenTextCard.shared.islandMoved()
        RemoteBanner.islandMoved()
        let moving = !w.resting || !h.resting || !r.resting || !dx.resting || abs(vis.value - vis.target) > 0.01 || bt < 0.3
        // While the shape grows, AppKit draws the open content piece by piece as the clip uncovers it; the seams of
        // those pieces show through translucent fills (the Let AI sort and Finish pills). Once it rests: whole again.
        if shapeMoving && !moving { content.redrawAll() }
        shapeMoving = moving
        // the shape's springs and a fading glow at the display's rate; the ears (dots, level, clock: the mic's levels
        // come 20 times a second, Peep's frames 30) at 30 Hz. A resting toast needs no frames (the idle poll keeps its
        // clock), and with nothing at all to move the link stops.
        let small = left.animating || right.animating || isRecording
            || VoiceInput.shared.active || Dictation.shared.busy || dictationMoment || momentUntil > 0 || newsUntil > 0
            || helloUntil > 0 || testWorking != nil || testPeep != nil
        let lighting = edgeAmount > 0 && edgeAmount < 1
        driver?.maxFPS = moving || lighting ? 120 : 30
        return moving || small || lighting || (edgeAmount > 0) != (edgeColor != nil)
    }

    /// Dictation or a voice note hears you (not while the mic is still starting, not while recording).
    private var listening: Bool { !isRecording && (VoiceInput.shared.active || Dictation.shared.glowOn) }

    /// The lit edge: the island's own outline, 3 pt lower, under it (inside a transaction without actions).
    private func updateEdge(_ dt: CGFloat, under rect: CGRect) {
        let color = hangs ? nil : edgeColor
        if let c = color { edge.fillColor = c.cgColor }
        let step = reduceMotion ? 1 : dt / 0.11
        edgeAmount = color != nil ? min(1, edgeAmount + step) : max(0, edgeAmount - step)
        edge.isHidden = edgeAmount <= 0 || shape.opacity <= 0
        guard !edge.isHidden else { return }
        edge.opacity = shape.opacity
        // (only its foot shows: the rest is behind the black, so it needs no shoulders)
        let drop = IslandLayout.edge * Ease.outCubic(edgeAmount), foot = min(rect.height, max(r.value * 2, rect.height / 2))
        edge.path = Island.path(CGRect(x: rect.minX, y: rect.maxY - foot + drop, width: rect.width, height: foot), radius: r.value, shoulders: true, shoulder: 0)
    }

    /// The island's outline: flush top (with small concave shoulders on a notch screen), rounded bottom corners;
    /// a capsule / rounded rect without a notch.
    static func path(_ r: CGRect, radius: CGFloat, shoulders: Bool, shoulder: CGFloat = 6) -> CGPath {
        let p = CGMutablePath()
        let rad = min(radius, r.height / 2, r.width / 2)
        guard shoulders else {
            p.addRoundedRect(in: r, cornerWidth: rad, cornerHeight: rad)
            return p
        }
        let s: CGFloat = min(shoulder, r.height / 3)
        p.move(to: CGPoint(x: r.minX - s, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + s), control: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - rad))
        p.addQuadCurve(to: CGPoint(x: r.minX + rad, y: r.maxY), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - rad, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - rad), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + s))
        p.addQuadCurve(to: CGPoint(x: r.maxX + s, y: r.minY), control: CGPoint(x: r.maxX, y: r.minY))
        p.closeSubpath()
        return p
    }

    // MARK: ears

    /// Peep is in the left ear, where it can be seen.
    private var earShowsPeep: Bool {
        guard panel?.isVisible == true, capsuleVisible else { return false }
        switch left.content {
        case .hello, .peep, .peepLevel, .thinking, .sorted: return true
        default: return false
        }
    }

    /// Peep in the left ear while the island opens on its home (or closes from it): it rides the shape's left edge out
    /// to where the open island's Peep stands — and back — and hands over there: the open island's Peep shows only
    /// once the ear's has arrived, so it is one Peep moving, never two at once. (The ear's Peep is drawn 2 pt before
    /// its slot's leading x.)
    private func peepRidesEdge(_ x: CGFloat, _ rect: CGRect) -> CGFloat {
        peepRide = nil
        guard open || h.value > geo.row + 1, drawer == nil, toastNow == nil, !isRecording, content.usesRow else { return x }
        switch left.content {
        case .hello, .peep, .thinking, .sorted: break
        default: return x
        }
        let home = geo.cx - content.preferredWidth / 2 + IslandLayout.iconColumn - 12 + 2
        let at = max(home, min(x, rect.minX + IslandLayout.iconColumn - 12 + 2))
        peepRide = abs(at - home) < 1
        return at
    }

    /// While the ear's Peep rides to the open island's (peepRidesEdge): whether it has arrived; nil when it isn't riding.
    private var peepRide: Bool?

    /// What the open island's Peep does: thinking while the left ear's Peep thinks (captures organised, a take
    /// transcribed), else idle — the ear's one-off clips (the hello, a done hop) are the ear's alone.
    var earPeepMood: PeepState {
        switch left.content {
        case .thinking, .peep(.thinking): return .thinking
        default: return .idle
        }
    }

    /// Peep in an ear pauses while the island can't be seen (its panel covered or off, the capsule gone).
    private func earsSeen() {
        let unseen = !(panel?.occlusionState.contains(.visible) ?? false) || !capsuleVisible
        for slot in [left, right] {
            for case let m as MascotLayer in slot.layer.sublayers ?? [] where m.unseen != unseen { m.unseen = unseen }
        }
    }

    /// The keys at the right ear's end. A shortcut shows its key alone ("V" of ⌥V); one with none set, nothing.
    private static var dictationCap: EarCap? { EarCap(key: Dictation.keyCap, tone: .mint) }
    private static var voiceCap: EarCap? { KeyCaps.split(hk(.voice)).last.map { EarCap(key: $0, tone: .white) } }
    private static var recordCap: EarCap? { KeyCaps.split(hk(.toggleRecord)).last.map { EarCap(key: $0, tone: .coral) } }

    func updateEars() {
        defer {
            // the menu-bar Peep reads the same state (talking, listening, thinking); it holds still while Peep is here
            MenuGlyph.shared.held = earShowsPeep
            MenuGlyph.shared.sync()
            earsSeen()
        }
        if let done = RecordingDone.text {
            // the take just ended: the dot and time turn into the ok check and its length for 1.6 s (IslandRecording)
            left.set(.finished(done))
            right.set(.none)
        } else if let rec = rec, rec.sessionStart.isValid {
            left.set(.recording(paused: rec.isPaused, time: Island.clock(rec.elapsed())))
            // the stills taken (⌥A, the island's button)
            // while the pen is latched (⌥D) it takes the clicks and Esc — or its key is held — the ear shows the pen
            let snaps = rec.snaps?.count ?? 0
            right.set(rec.penSticky || rec.inkOn ? .glyph(.pencil, pulse: false, lit: true) : snaps > 0 ? .count(icon: .snap, n: snaps, tint: nil)
                : rec.isPaused ? .none : .level(rec.micLevel), cap: Island.recordCap)
        } else if VoiceInput.shared.active {
            // one live meter at a time: the open island has the big waveform, so the ear shows the mic there
            // Peep listens (eye wide, swelling) with the wave beside it; open, the row under the ears has both
            left.set(open ? .glyph(.mic, pulse: false) : .peepLevel(.listening, VoiceInput.shared.levels))
            // the clock alone: Structured is the open island's chip (one mint thing), never a second mark here; a click
            // on the clock still toggles it (clicked(at:)). For the note's first seconds, how it ends instead ("⌥V to
            // finish"): closed, the ears showed only Peep, the wave and 0:02, and a first-time user had no way out
            let v = VoiceInput.shared
            let hint = !open && v.elapsed < Island.voiceHintSeconds
            right.set(hint ? .text(IslandContent.voiceEndHint(), mono: false) : .text(Island.clock(v.elapsed), mono: true), cap: hint ? nil : Island.voiceCap)
        } else if Dictation.shared.busy {
            // dictation never opens the island: ears only, so the app being typed into keeps the whole screen
            let fn = Island.dictationCap
            switch Dictation.shared.phase {
            case .listening where !Dictation.shared.micLive:
                // the mic is still starting (a Bluetooth headset takes ~1 s): Peep waits, not talking until audio
                // arrives, so the user knows when to start
                left.set(.peep(.idle))
                right.set(.dots, cap: fn)
            case .listening:
                // Peep talks: its beak follows your voice, the mirrored level beside it
                left.set(.peepLevel(.talking, Dictation.shared.levels))
                // the style chip: a list glyph while Structured, quotes while Verbatim, nothing for light (the default);
                // the translate glyph after it while the take is translated (docs/design/dictation-translate.md)
                // in the last minute the time left before the limit, in attention amber (not only a minus sign)
                let clock = Dictation.shared.earClock, ending = Dictation.shared.earCountdown
                let mark: BlurtIcon? = Dictation.shared.editListening ? .pencil : Dictation.shared.listeningStyle == .structured ? .list
                    : Dictation.shared.listeningStyle == .verbatim ? .quote : nil
                switch (mark, Dictation.shared.listeningTranslate) {
                case let (m?, true): right.set(.iconsText(m, .languages, clock, attn: ending), cap: fn)
                case let (m?, false): right.set(.iconText(m, clock, attn: ending), cap: fn)
                case (nil, true): right.set(.iconText(.languages, clock, attn: ending), cap: fn)
                case (nil, false): right.set(.text(clock, mono: true, attn: ending), cap: fn)
                }
            default:
                // transcribing, polishing: Peep thinks (its eye looks round)
                left.set(.peep(.thinking))
                right.set(.dots, cap: fn)
            }
        } else if let tp = testPeep, CACurrentMediaTime() < tp.until {
            let t = CACurrentMediaTime() - tp.since
            let voice = (0..<12).map { Island.testVoice(t - Double(11 - $0) * 0.05) }
            switch tp.state {
            case .talking: left.set(.peepLevel(.talking, voice)); right.set(.text(Island.clock(t + 4), mono: true), cap: Island.dictationCap)
            case .listening: left.set(.peepLevel(.listening, voice)); right.set(.text(Island.clock(t + 2), mono: true), cap: Island.voiceCap)
            case .thinking: _ = peepAcross(.thinking(n: 3))
            case .done: _ = peepAcross(.sorted(since: tp.since, ok: true, n: 5))
            case .error: _ = peepAcross(.sorted(since: tp.since, ok: false, n: 0))
            case .idle, .hello: left.set(.peep(tp.state)); right.set(.none)
            }
        } else if let tw = testWorking, CACurrentMediaTime() < tw.until, tw.until > 0 {
            left.set(.peep(.thinking))
            right.set(.dots, cap: Island.dictationCap)
        } else if Dictation.shared.sendQueued {
            // a double tap's Return waits for the paste to land (~0.6 s): sending, not idle
            left.set(.peep(.thinking))
            right.set(.dots, cap: Island.dictationCap)
        } else if let m = moment, CACurrentMediaTime() < momentUntil {
            // a done moment says itself where the user is looking, without growing the island into a toast: Peep's
            // peep and hop on the left, the ok check and the words on the right
            left.set(.peep(.done))
            right.set(.done(m.text))
        } else {
            moment = nil
            momentUntil = 0
            let processing = hatches.filter { $0.ended == nil }.reduce(0) { $0 + max(1, $1.captures.count) }
            var r: EarSlot.Content = .none
            if CACurrentMediaTime() < helloUntil {
                r = .hello
            } else if let h = hatches.first(where: { $0.ended != nil }), let end = h.ended {
                r = .sorted(since: end.at, ok: end.ok, n: end.items)
            } else if processing > 0 {
                r = .thinking(n: processing)
            } else if inboxNews {
                // news, not a backlog: what just landed, for a few seconds — the count lives in the menu bar and the
                // open island's Inbox row
                r = .news(newsCount)
            }
            // "Show the notch when idle" off: what stands (Peep thinking over a long organize, an agent waiting, the
            // cards' count) waits for the pointer; what ends by itself (the hello, the hop, "+n") still shows
            let quiet = quietAtRest
            if quiet {
                switch r {
                case .thinking: r = .none
                default: break
                }
            }
            let cardCount = quiet || !Capability.cards.isOn ? 0 : self.cardCount
            // the cards' count is one thing — their stack and the number together, never the stack on one side of
            // the notch and a bare "5" on the other. Peep and its news keep the left ear (where Peep talks and
            // listens): the count sits left when nothing else is there, else on the right
            if cardCount > 0 {
                switch r {
                case .none:
                    left.set(.cards(cardCount))
                    right.set(.none)
                default:            // Peep thinking and its count, its hop and "+n", the hello, the inbox's news
                    left.set(r)
                    right.set(.cards(cardCount))
                }
            } else if case .news(let n) = r {
                // a standing thing alone is told across the notch, as a live activity: its glyph left, its value
                // right — never one black slab hanging off one side of the notch
                left.set(.mark(.inbox))
                right.set(.text("+" + Loc.number(n), mono: true))
            } else if revealed, !open, case .none = r {
                // brought out by the pointer with "Show the notch when idle" off and nothing to say: Peep at rest in its
                // ear, as the idle island's own mark — never a bare black tab that read as a glitch (dogfood
                // 2026-11-21); resting on it opens the home row as usual
                left.set(.peep(.idle))
                right.set(.none)
            } else if peepAcross(r) {
                // Peep's moments are told across the notch too: Peep on the left (where it talks and listens), the
                // words or the count on the right — it never jumps from one side to the other between states
            } else {
                left.set(.none)
                right.set(r)
            }
        }
    }

    /// Each ear's content against the island's outer edge (IslandLayout.earOrigin): a glyph keeps one leading x and a
    /// number one trailing x through every state, instead of each width being centred in its ear.
    private func layoutEars(_ rect: CGRect, now: CFTimeInterval) {
        let y = geo.top + geo.row / 2
        // a toast during a live take (dictation, a voice note) widens the island under the ears: they ride out to its
        // corners as the open recording island's do, instead of floating mid-island beside a 480 pt line
        let wide = !open && drawer == nil && toastNow == nil && liveWide
        let liveToast = wide || !open && toastNow != nil && h.value > geo.row + 4 && (Dictation.shared.busy || VoiceInput.shared.active)
        if isRecording && (open || h.value > geo.row + 4) || liveToast {
            // the recording island open (and while it opens or closes): the ears ride the shape's edges, 14 pt in, so
            // the time stands over the pause circle and the right ear's glyph over Finish — one grid, as an expanded
            // Live Activity lines its regions up under the compact ears
            left.place(leading: CGPoint(x: rect.minX + IslandLayout.earInset, y: y), now: now)
            right.place(trailing: CGPoint(x: rect.maxX - IslandLayout.earInset, y: y), now: now)
        } else if geo.notch {
            let l = geo.cx - geo.notchW / 2, r = geo.cx + geo.notchW / 2
            // the outer edge: 56 pt out, or — while an ear grows wider for its content — the shape's edge as it springs
            // out (the content rides it rather than standing outside the black for a moment); each side measures by
            // its own content only (IslandLayout.earNeed / earReach: no glyph jumps because the other ear grew)
            let need = earNeed
            let earL = max(Island.earW, min(max(Island.earW, need.left), l - rect.minX))
            let earR = max(Island.earW, min(max(Island.earW, need.right), rect.maxX - r))
            let lo = IslandLayout.earReach(content: left.width, shape: earL), ro = IslandLayout.earReach(content: right.width, shape: earR)
            var lx = IslandLayout.earOrigin(.left, width: left.width, outer: l - lo, inner: l)
            var rx = IslandLayout.earOrigin(.right, width: right.width, outer: r + ro, inner: r)
            if open && drawer == nil && !content.usesRow {
                // the open island has a body under the ears (a voice note, a recording): the ears' content lines up with
                // its edges, as a live activity's leading and trailing regions share its body's (riding the edge out)
                lx = min(lx, rect.minX + IslandLayout.bodyInset - 2)       // (a 15 pt glyph's side bearing)
                rx = max(rx, rect.maxX - IslandLayout.bodyInset - right.width)
            }
            left.place(leading: CGPoint(x: peepRidesEdge(lx, rect), y: y), now: now)
            right.place(leading: CGPoint(x: rx, y: y), now: now)
        } else {
            let lx = IslandLayout.earOrigin(.left, width: left.width, outer: rect.minX, inner: nil)
            left.place(leading: CGPoint(x: peepRidesEdge(lx, rect), y: y), now: now)
            right.place(leading: CGPoint(x: IslandLayout.earOrigin(.right, width: right.width, outer: rect.maxX, inner: nil), y: y), now: now)
        }
        let e = earsWanted
        // ears only show while the shape is wide enough to hold them (each side its own)
        let half = Island.earW / 2
        let roomyL = geo.notch ? geo.cx - geo.notchW / 2 - rect.minX > half : w.value > 110
        let roomyR = geo.notch ? rect.maxX - (geo.cx + geo.notchW / 2) > half : w.value > 110
        left.layer.opacity = e.left && roomyL ? 1 : 0
        right.layer.opacity = e.right && roomyR ? 1 : 0
    }

    /// A voice note's closed right ear says how it ends for this long, then its clock.
    static let voiceHintSeconds: Double = 3

    /// How long a toast holds under a resting pointer before the island opens over it: a plain line 1.2 s; one with a
    /// button 4 s — the pointer on its way to "Show in Finder" is reading the line, and at 1.2 s the island took the
    /// button away before the click (2026-11-27 report). While the pointer is on one of its buttons it never goes.
    static func toastHoverHold(buttons: Bool) -> CFTimeInterval { buttons ? 4 : 1.2 }

    static func clock(_ t: Double) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: pointer

    /// Is the pointer (screen point) on one of the island's buttons (a toast's Show in Finder, Undo…)?
    private func pointerOnButton(_ screenPoint: NSPoint) -> Bool {
        guard let p = panel, let sup = content.superview else { return false }
        var v = content.hitTest(sup.convert(p.convertPoint(fromScreen: screenPoint), from: nil))
        while let x = v, x !== content {
            if x is IslandButton { return true }
            v = x.superview
        }
        return false
    }

    private func islandRect(margin: CGFloat) -> CGRect {
        CGRect(x: shapeMinX, y: geo.top, width: w.value, height: h.value).insetBy(dx: -margin, dy: -margin)
    }

    private func poll(_ now: CFTimeInterval) {
        guard let p = panel else { return }
        watchDrags(now)
        let m = NSEvent.mouseLocation
        let busyElsewhere = (NSApp.delegate as? App)?.picker != nil
        // follow the pointer to another screen while nothing is showing
        if !open && drawer == nil && toastNow == nil && !isRecording && !VoiceInput.shared.active && !Dictation.shared.busy, !dragActive,
           let s = pointerScreen(), s != screen {
            ensurePanel(on: s)
            return
        }
        let local = NSPoint(x: m.x - p.frame.minX, y: p.frame.maxY - m.y)
        let inside = islandRect(margin: geo.notch && !open ? 4 : 2).contains(local) && vis.value > 0.5
        // capsule screens, and a notch hidden at rest (app.island_idle): the hot zone brings it out
        if !geo.notch || !Island.showsAtRest || geo.rest != nil, !capsuleVisible || quietAtRest || (revealed && !inside && !open) {
            // a notch hidden at rest: only over where it comes out (wider, the pointer would sit beside the bare notch
            // it brought out, which then went again after 0.4 s and came back: a flicker)
            let half: CGFloat = geo.notch ? geo.notchW / 2 : 160
            let hot = abs(local.x - geo.cx) < half && m.y >= (screen?.frame.maxY ?? 0) - 8
            if hot && !busyElsewhere { hotSince = hotSince ?? now } else { hotSince = nil }
            if let h = hotSince, now - h >= 0.25, !revealed { revealed = true; hotSince = nil; refresh() }
        }
        if inside && !busyElsewhere {
            awaySince = nil
            sticky = false                    // the pointer has arrived: from now on, leaving closes it
            if hoverSince == nil { hoverSince = now; cardsCalled = false }
            // the cards come down with the island's detail, once the pointer has rested on it (not on a brush past)
            if !cardsCalled, pointerDwelled { cardsCalled = true; hanging.islandAttention() }
            // resting on the ear's count opens it a little later, so the count can still be clicked
            let dwell = earHit(local) ? 0.45 : CardReveal.dwell
            // a toast under the pointer holds (its clock stops, its button stays) — for a moment only: resting on the
            // island longer is asking for the island, so the toast goes and it opens (a toast held until it was clicked
            // left the island unusable, v1.0.4 report)
            // (with nothing to open — IslandHome.opens — a toast under the pointer just holds, as long as it is there)
            if !open, drawer == nil, !Dictation.shared.busy, canOpen, now - hoverSince! >= dwell {
                if toastNow == nil {
                    setOpen(true)
                } else if now - hoverSince! >= dwell + Island.toastHoverHold(buttons: toastNow?.actionTitle != nil),
                          !pointerOnButton(m) {
                    toastQ.dismissCurrent()
                    setOpen(true)
                }
            }
        } else {
            hoverSince = nil
            // the pointer went down onto the hanging cards: the island stays open over them
            let pinned = sticky || drawer == .switcher || confirmingDiscard || dragActive || external != nil || VoiceInput.shared.active
                || NoteBubble.shared.isOpen && NoteBubble.shared.mode == .recording && isRecording || hanging.holdsIsland
            if pinned {
                awaySince = nil                // (counting starts when it lets go, not from before)
            } else if open || revealed {
                awaySince = awaySince ?? now
                if now - awaySince! >= 0.4 {
                    awaySince = nil
                    if drawer == .drop { drawer = nil }
                    setOpen(false)
                    if revealed { revealed = false; refresh() }
                }
            }
        }
        let interactive = inside || drawer != nil || confirmingDiscard
        if p.ignoresMouseEvents == interactive { p.ignoresMouseEvents = !interactive }
    }

    /// `sticky`: opened by a key or a command, not by hovering — it stays until the pointer has come and gone (or Esc).
    /// A click outside the island: the open island and its switcher close — not while something needs it (a recording's
    /// discard question, a card being dragged, the hanging cards held, a pick still to answer).
    func clickedElsewhere() {
        guard open || drawer == .switcher, !confirmingDiscard, !dragActive, pick == nil, !hanging.holdsIsland else { return }
        emit(["event": "island_close", "why": "click_elsewhere"])
        if drawer == .switcher { closeSwitcher() }
        if open { setOpen(false) }
    }

    /// A dictation or a voice note starting: the open island folds away, so its ears (Peep, the waveform) show.
    func foldForActivity() {
        if drawer == .switcher { closeSwitcher() }
        if open { setOpen(false) }
    }

    func setOpen(_ on: Bool, sticky: Bool = false) {
        // nothing to open: neither Recording & Items nor Cards is on (IslandHome) — the notch stays the notch
        if on, !open, !canOpen { return }
        self.sticky = on && sticky
        if on { hanging.islandAttention() }    // opening it drops the cards too
        guard on != open else { return }
        open = on
        emit(["event": "island_open", "open": on, "wall": Date().timeIntervalSince1970])
        if !on {
            if confirmingDiscard { confirmDiscard(false, rebuild: false) }
            if drawer == .switcher { closeSwitcher() }
        }
        content.rebuild()
        hanging.islandMoved()
        wake()
    }

    func clicked(at p: NSPoint) {
        // while a dictation listens the island is its style chip: the click went to Dictation as `.islandClick` (its
        // left half, Peep's: `.islandTranslateClick`), through the key listener, which sees it first — here it opens nothing
        if Dictation.shared.phase == .listening {
            if DictationInsert.testMode {   // no listener in tests
                let t = CACurrentMediaTime()
                Dictation.shared.handle(p.x < shapeMinX + w.value / 2 ? .islandTranslateClick(time: t) : .islandClick(time: t))
            }
            return
        }
        // a voice note's right ear (its clock): Structured on or off
        if let r = rightEarRect, r.contains(p) { VoiceInput.shared.toggleStructured(via: "ear"); return }
        // the left ear's count: the cards come down and stay (until the pointer has come and gone, or Esc)
        if earHit(p) { hanging.reveal(via: "ear"); return }
        // a toast's body: a line without a button (a peck's "open the item") is its own button; one with a button acts
        // only through it — a click meant to open the island never runs an Undo, forgets a word or undoes a page step
        if let t = toastNow, let a = t.action,
           ToastQueue<Toast>.bodyClick(hasButton: t.actionTitle != nil, hasAction: true) == .act {
            a()
            toastQ.dismissCurrent()
            refresh()
            return
        }
        // a click on the collapsed island (or on a toast's line) opens it right away; the toast is held meanwhile
        if !open && drawer == nil { setOpen(true) }
    }

    // MARK: drawer: switcher (⌥O) and drop targets (a card dragged in)

    /// The switcher's pick form: where one thing already captured goes ("Filed to X · Change" after a recording or a
    /// filed card). The same rows, type to filter; choosing calls `choose` with a project id or "inbox" and leaves the
    /// current project as it is.
    struct Pick {
        let title: String
        /// where it went: a project id, or "inbox"
        let current: String
        let choose: (String) -> Void
    }
    private(set) var pick: Pick?

    func showPicker(_ p: Pick) {
        guard Capability.projectsShown else { return }
        showSwitcher()
        pick = p
        content.rebuild()
        wake()
        emit(["event": "island_pick", "current": p.current])
    }

    /// How many cards a drop on "Organize" would take: the dragged card's ⌘-click selection, else that one card.
    var dropCount: Int { hanging.dragging.map { hanging.withSelection($0.shot).count } ?? cardCount }

    func showSwitcher() {
        guard Capability.projectsShown else { return }       // projects are Recording & Items': no switcher without it
        ensurePanel(on: screenWithPointer())
        pick = nil
        drawer = .switcher
        content.query = ""
        content.rebuild()
        panel?.keyable = true
        panel?.makeKey()
        panel?.makeFirstResponder(view)
        panel?.ignoresMouseEvents = false
        wake()
    }

    func closeSwitcher() {
        guard drawer == .switcher else { return }
        drawer = nil
        pick = nil
        panel?.keyable = false
        panel?.resignKey()
        content.rebuild()
        wake()
    }

    func toggleSwitcher() { drawer == .switcher ? closeSwitcher() : showSwitcher() }

    func key(_ e: NSEvent) -> Bool {
        if drawer == .switcher { return content.key(e) }
        if confirmingDiscard, e.keyCode == 36 || e.keyCode == 76 { confirmDiscard(false); return true }     // ↩: Keep Recording
        if e.keyCode == 53 { setOpen(false); return true }
        return false
    }

    func dragBegan() { dragActive = true; dropped = false; wake() }

    // MARK: drops from other apps (v1.0.23)

    /// what another app's drag over the notch carries (nil: none over it)
    private(set) var external: DropIn?
    private var externalSince: CFTimeInterval?
    private var externalLeftAt: CFTimeInterval?
    private var externalUpAt: CFTimeInterval?
    /// the drawer's row last under another app's drag (the drop may come after the drawer has gone)
    private var externalTarget: IslandContent.Target?
    /// the drag pasteboard's change count while no button was down: a new drag changes it
    private var idleDragCount = NSPasteboard(name: .drag).changeCount
    private lazy var catcher: DropCatcher = { let c = DropCatcher(); c.catchView.island = self; return c }()

    /// Another app's drag of something the island takes (files, pictures, text) is under way: the catcher sits over
    /// the notch until the button comes up. Blurt's own drags (cards, rows) never count (they have their own way in).
    private func watchDrags(_ now: CFTimeInterval) {
        let pb = NSPasteboard(name: .drag)
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            idleDragCount = pb.changeCount
            // the button comes up before the drop reaches us (performDragOperation): the catcher and the drawer stay
            // half a second for it, then go
            if catcher.isVisible || external != nil && !externalTest {
                let up = externalUpAt ?? now
                externalUpAt = up
                if now - up >= 0.5 { endExternal() }
            }
            return
        }
        externalUpAt = nil
        // (with Cards off the notch takes nothing from other apps: what is dropped there hangs as cards)
        guard pb.changeCount != idleDragCount, !dragActive, hanging.dragging == nil, panel != nil, IslandHome.drop().hang else { return }
        if !catcher.isVisible {
            guard let types = pb.types, !DropIn.isOurs(pb), !Set(types).isDisjoint(with: DropIn.types) else { return }
            placeCatcher()
            catcher.orderFrontRegardless()
            emit(["event": "drop_watch", "types": types.prefix(6).map(\.rawValue)])
        }
        // resting on the notch for 250 ms opens the drawer (a drag only passing by on its way to the menu bar doesn't)
        if external != nil, drawer != .drop, let t = externalSince, now - t >= 0.25 {
            drawer = .drop
            content.rebuild()
            wake()
        }
        if let l = externalLeftAt, now - l >= 0.3 {
            externalLeftAt = nil
            external = nil
            externalSince = nil
            if drawer == .drop { drawer = nil; content.highlight(at: nil); content.rebuild(); wake() }
        }
        placeCatcher()
    }

    /// The catcher over the notch (+ 8 pt), over the drawer (+ 24 pt) once it is open.
    private func placeCatcher() {
        guard let p = panel else { return }
        let r = islandRect(margin: drawer == .drop ? 24 : 8)
        let f = NSRect(x: p.frame.minX + r.minX, y: p.frame.maxY - r.maxY, width: r.width, height: r.height)
        if catcher.frame != f { catcher.setFrame(f, display: false) }
    }

    private func endExternal() {
        catcher.orderOut(nil)
        let had = external != nil || drawer == .drop
        external = nil
        externalSince = nil
        externalLeftAt = nil
        externalUpAt = nil
        externalTarget = nil
        if had, !dragActive, drawer == .drop { drawer = nil; content.highlight(at: nil); content.rebuild(); wake() }
    }

    private func islandPoint(_ s: NSDraggingInfo) -> NSPoint? {
        guard let p = panel, let w = s.draggingDestinationWindow else { return nil }
        let screen = w.convertPoint(toScreen: s.draggingLocation)
        let local = NSPoint(x: screen.x - p.frame.minX, y: p.frame.maxY - screen.y)
        return view.convert(local, to: content)
    }

    /// Another app's drag over the catcher: what it carries (read once), the row under it; always a copy, never a
    /// move (a text view as the source would cut what was dragged).
    func externalOver(_ s: NSDraggingInfo) -> NSDragOperation {
        externalLeftAt = nil
        if external == nil {
            let d = DropIn.read(s.draggingPasteboard, decode: false)
            guard !d.isEmpty else { return [] }
            external = d
            externalSince = CACurrentMediaTime()
            wake()
        }
        if drawer == .drop, let pt = islandPoint(s) { externalTarget = content.highlight(at: pt) }
        return .copy
    }

    func externalLeft() { externalLeftAt = CACurrentMediaTime() }

    /// Tests: the drawer as it shows for another app's drag of `d` (no drag under way; `island close` ends it).
    private var externalTest = false
    func testExternal(_ d: DropIn) {
        externalTest = true
        external = d
        drawer = .drop
        content.rebuild()
        wake()
    }

    /// Let go of over the notch: hung as cards (the drawer's first row, or the notch before the drawer opened), or
    /// filed straight into the project under the pointer.
    func externalDrop(_ s: NSDraggingInfo) -> Bool {
        let target = drawer == .drop ? islandPoint(s).flatMap { content.highlight(at: $0) } ?? externalTarget : externalTarget
        let pb = s.draggingPasteboard
        let into: String?
        guard IslandHome.drop().hang else { endExternal(); return false }       // Cards off: nothing hangs
        switch target {
        case .project(let id)? where Capability.projectsShown: into = id
        case .inbox? where Capability.projectsShown: into = "inbox"
        case .locate?, .openFolder?, .more?: return false
        default: into = nil                                   // .hang, or the notch itself
        }
        emit(["event": "drop_external", "target": "\(String(describing: target))"])
        DropIn.read(pb, decode: true).resolved { d in
            guard !d.isEmpty else { return NSSound.beep() }
            snapper.hang(d, into: into)
        }
        endExternal()
        return true
    }

    /// The pointer of a card drag (screen coordinates): near the island, the drawer opens and takes the drop.
    func dragMoved(to s: NSPoint) {
        guard let p = panel else { return }
        let local = NSPoint(x: s.x - p.frame.minX, y: p.frame.maxY - s.y)
        let zone = drawer == .drop ? islandRect(margin: 24) : islandRect(margin: 70)
        // a card is only ever dropped on a project, Unassigned or Organize: without Recording & Items, no drawer
        if zone.contains(local), IslandHome.drop().projects {
            if drawer != .drop { drawer = .drop; content.rebuild(); wake() }
            if p.ignoresMouseEvents { p.ignoresMouseEvents = false }
            content.highlight(at: view.convert(local, to: content))
        } else if drawer == .drop {
            drawer = nil
            content.rebuild()
            wake()
        }
    }

    func dragOver(_ p: NSPoint?) -> NSDragOperation {
        guard let p = p, drawer == .drop else { content.highlight(at: nil); return [] }
        return content.highlight(at: view.convert(p, to: content)) != nil ? .move : []
    }

    func drop(_ pb: NSPasteboard, at p: NSPoint) -> Bool {
        let ss = Island.shots(from: pb)
        guard let target = content.highlight(at: view.convert(p, to: content)), !ss.isEmpty else { return false }
        dropped = true
        content.perform(target, shots: ss)
        return true
    }

    /// The drag is over: true when the island took the card.
    func dragEnded(at s: NSPoint) -> Bool {
        dragActive = false
        if !dropped, drawer == .drop, let p = panel, let shots = hanging.draggingShots, !shots.isEmpty {
            // the drop landed on us without a destination callback (rare): resolve it here
            let local = NSPoint(x: s.x - p.frame.minX, y: p.frame.maxY - s.y)
            if let t = content.highlight(at: view.convert(local, to: content)) { content.perform(t, shots: shots); dropped = true }
        }
        if drawer == .drop { drawer = nil }
        content.highlight(at: nil)
        content.rebuild()
        wake()
        return dropped
    }

    static func shot(fromPasteboard raw: String) -> Shot? { shots(fromTag: raw).first }

    /// The hanging cards a tag names ("<batch dir>\n<n>", one pair per card: CardDrag.tag), in its order.
    static func shots(fromTag raw: String) -> [Shot] {
        let parts = raw.split(separator: "\n").map(String.init)
        guard parts.count >= 2, parts.count % 2 == 0 else { return [] }
        return stride(from: 0, to: parts.count, by: 2).compactMap { i in
            Int(parts[i + 1]).flatMap { n in snapper.cards.first { $0.n == n && $0.batch?.dir.path == parts[i] } }
        }
    }

    /// The cards a drag carries — read from every item (the first may be a terminal's line, no tag), each card once.
    /// One card that is part of a ⌘-click selection brings the selection (a tile of the overview dragged alone).
    static func shots(from pb: NSPasteboard) -> [Shot] {
        var out: [Shot] = []
        for it in pb.pasteboardItems ?? [] {
            guard let raw = it.string(forType: capturePasteboardType) else { continue }
            for s in shots(fromTag: raw) where !out.contains(where: { $0 === s }) { out.append(s) }
        }
        return out.count == 1 ? hanging.withSelection(out[0]) : out
    }

    // MARK: inputs from the rest of the app

    func cardsChanged(_ n: Int) {
        guard n != cardCount else { return }
        cardCount = n
        refresh()
        NotificationCenter.default.post(name: .blurtCardsChanged, object: nil, userInfo: ["count": n])
    }

    var hangingCount: Int { cardCount }

    /// Esc for the cards: an island opened by a key or a command goes up with them.
    func closeIfSticky() { if open && sticky { setOpen(false) } }

    func revealCards() {
        guard Capability.cards.isOn else { return }
        guard cardCount > 0 else { hanging.reveal(via: "main_window"); return }    // (says there are none)
        setOpen(true, sticky: true)
        hanging.reveal(via: "main_window")
    }

    /// The island swallows something (a capture pulled in, a dropped card).
    func bump() {
        bumpStart = CACurrentMediaTime()
        wake()
    }

    func recordingChanged() {
        if !isRecording, confirmingDiscard { confirmDiscard(false, rebuild: false) }
        refresh()
    }

    /// Discard's question while recording. It takes the keyboard while it shows, as the switcher does (the panel is
    /// non-activating: the app being recorded stays in front): ↩ chooses Keep Recording — the default, the safe one —
    /// and Esc closes the island, which keeps it too.
    func confirmDiscard(_ on: Bool, rebuild: Bool = true) {
        confirmingDiscard = on
        if on {
            panel?.keyable = true
            panel?.makeKey()
            panel?.makeFirstResponder(view)
        } else if drawer != .switcher {
            panel?.keyable = false
            panel?.resignKey()
        }
        guard rebuild else { return }
        content.rebuild()
        wake()
    }
    var isConfirmingDiscard: Bool { confirmingDiscard }

    // MARK: toasts (K4: one quiet line that never takes focus — BlurtCore ToastQueue has the rules)

    func toast(_ text: String, actionTitle: String?, action: (() -> Void)?) {
        toast(Toast(text: text, actionTitle: actionTitle, action: action))
    }

    /// One line about `key` (a newer one about the same thing replaces it at once), optionally with the ok check.
    func toast(_ text: String, key: String?, icon: BlurtIcon? = nil, seconds: Double = 5,
               actionTitle: String? = nil, action: (() -> Void)? = nil) {
        var t = Toast(text: text, actionTitle: actionTitle, action: action)
        t.key = key
        t.icon = icon
        t.seconds = seconds
        toast(t)
    }

    func toast(_ t: Toast) {
        // a short done line with nothing to do about it ("Copied") is a moment in the ears, like "Sent": a toast's
        // 46 pt of black isn't spent on one word
        let ear = t.icon == .check && t.action == nil && t.art == nil && t.badge == nil && !t.overOpen && !t.isQuestion
            && !t.text.contains("\n") && !t.text.contains(" · ")
            && (t.text as NSString).size(withAttributes: [.font: EarSlot.font]).width <= Island.earMomentMaxText
        emit(["event": "island_toast", "text": t.text, "key": t.key ?? NSNull(), "passive": t.passive, "ear": ear])
        // the done line replaces its own "…ing" line also when it goes to the ears ("Translating…" stayed its 30 s
        // beside the finished translation)
        if ear, earMoment(t.text, lead: nil) {
            if let k = t.key { dropToasts(key: k) }
            return
        }
        let e = ToastQueue<Toast>.Entry(t, text: t.text, key: t.key, kind: t.passive ? .passive : .reply, seconds: t.seconds,
                                        actionable: t.action != nil, question: t.isQuestion)
        let shown = toastQ.current?.order
        let r = toastQ.post(e, now: CACurrentMediaTime(), canShowNow: canShowToast(t))
        if r == .shown || r == .replaced { t.onShown?() }
        if r != .queued || toastQ.current?.order != shown { content.rebuild() }
        wake()
    }

    /// The open island takes only the toasts meant to go over it (an Undo for what was just done on the cards, a
    /// question); the others wait until it closes.
    /// A take's "✓ 0:42" holds its 1.6 s before a toast (where it was filed) takes the island.
    /// No question and no passive line goes up while the user is talking (a style question popped up as a take
    /// started): they wait, and go stale if the take runs long.
    private func canShowToast(_ t: Toast) -> Bool {
        drawer == nil && (!open || t.overOpen || t.isQuestion) && (RecordingDone.text == nil || t.isQuestion)
            && (!listening || !(t.isQuestion || t.passive))
    }

    /// Forgets every toast about `key`, the one showing too (dictation's, when a new take starts).
    func dropToasts(key: String) {
        guard toastLive(key: key) else { return }
        toastQ.drop(key: key)
        content.rebuild()
        wake()
    }

    /// The "Sent" moment after a double tap (dictation): the keyboard on the left, the ok check and the word on the
    /// right for 1.6 s — no toast for one word; only the right ear widens for it (earNeed).
    func dictationSent() {
        MenuGlyph.shared.done()
        earMoment(Loc.t("dictation.toast.sent", table: "Dictation"), lead: .keyboard, seconds: 1.6)
        emit(["event": "island_sent"])
    }

    /// A short done state in the ears instead of a toast ("✓ Saved 0:42", "✓ Copied"): `lead` the source's glyph on
    /// the left (quiet), the ok check and `text` on the right. False when the ears are taken by something live (a
    /// recording, a voice note, a dictation): say it as a toast then.
    @discardableResult
    func earMoment(_ text: String, lead: BlurtIcon?, seconds: Double = 2.2) -> Bool {
        guard !isRecording, !VoiceInput.shared.active, !Dictation.shared.busy || lead == .keyboard else { return false }
        moment = (lead, text)
        momentUntil = CACurrentMediaTime() + seconds
        helloUntil = 0
        emit(["event": "island_moment", "text": text])
        refresh()
        return true
    }

    /// A take saved without processing: "✓ Saved 0:42" in the ears (the record glyph on the left), or — with the ears
    /// busy — the done toast.
    func doneMoment(_ ear: String, lead: BlurtIcon?, toast text: String) {
        MenuGlyph.shared.done()
        if earMoment(ear, lead: lead) { return }
        toast(text, key: nil, icon: .check)
    }

    /// The ears hold both sides after the work ended: dictation sending (a queued Return), a done moment ("Sent",
    /// "✓ Copied"), a take's ✓ and length (RecordingDone).
    private var dictationMoment: Bool { Dictation.shared.sendQueued || CACurrentMediaTime() < momentUntil || RecordingDone.text != nil }

    private func tickToasts(_ now: CFTimeInterval) {
        let before = toastQ.current?.order
        toastQ.tick(now: now, paused: hoverSince != nil, canShow: { [unowned self] e in self.canShowToast(e.payload) })
        if toastQ.current?.order != before {
            if let t = toastNow { emit(["event": "island_toast_shown", "text": t.text]); t.onShown?() }
            content.rebuild()
        }
    }
    var currentToast: Toast? { toastNow }
    /// Tests: what a click on the toast's line does — its leading edge, away from any button.
    func testClickToastLine() {
        clicked(at: NSPoint(x: shapeMinX + 24, y: geo.top + h.value - 23))
        emit(["event": "island_clicked", "open": open, "toast": toastNow?.text ?? NSNull()])
    }
    /// The toasts waiting, in the order they'd go up (tests).
    var waitingToasts: [String] { toastQ.waiting.map(\.text) }
    /// A toast with this key is showing or waiting to.
    func toastLive(key: String) -> Bool { toastQ.current?.key == key || toastQ.waiting.contains { $0.key == key } }

    // MARK: hatching (only for captures being processed — K7)

    /// Captures were handed to processing: Peep thinks in the ear now; the process job that picks them up takes it over.
    func expectProcess(session: URL, captures: [Int]) {
        if let h = hatches.first(where: { $0.session == session && $0.job == nil && $0.ended == nil }) {
            h.captures = Array(Set(h.captures + captures)).sorted()
        } else {
            hatches.append(Hatch(session: session, captures: captures))
        }
        refresh()
        // nothing picked it up: let it go quietly
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            guard let self = self else { return }
            self.hatches.removeAll { $0.job == nil && $0.ended == nil && CACurrentMediaTime() - $0.since > 110 }
            self.refresh()
        }
    }

    private func jobsChanged(_ changed: [Job]) {
        for j in changed where j.type == .process {
            guard let s = j.session else { continue }
            let h = hatches.first { $0.job == j.id }
                ?? hatches.first { $0.job == nil && canonicalPath($0.session) == canonicalPath(s)
                    && j.created > $0.born.addingTimeInterval(-2)       // not an older job of the same batch
                    && (j.captures.isEmpty || !Set(j.captures).isDisjoint(with: $0.captures)) }
            guard let hatch = h else { continue }
            hatch.job = j.id
            if !j.isActive, hatch.ended == nil {
                hatch.ended = (CACurrentMediaTime(), j.state == .done, j.items.count)
                // the hand-off / AI sort finished: Peep says it in the ear — a peep and a hop, or a head shake
                DispatchQueue.main.asyncAfter(deadline: .now() + (j.state == .done ? EarSlot.sortedSeconds + 1.4 : 5)) { [weak self] in
                    self?.hatches.removeAll { $0 === hatch }
                    self?.refreshReviewCount()
                    self?.refresh()
                }
            }
        }
        refresh()
    }

    /// The jobs at work — recordings being organized, cards being made into items: Recording & Items'.
    var activeJobs: [Job] { Capability.recording.isOn ? Array(JobStore.shared.active.prefix(3)) : [] }
    var toReview: Int { Capability.recording.isOn ? reviewCount : 0 }

    private func refreshReviewCount() {
        // items are Recording & Items': with it off the index isn't read at all (the 5 s timer does nothing)
        guard Capability.recording.isOn else { return }
        DispatchQueue.global(qos: .utility).async {
            let n = (try? IndexReader().count(ItemQuery(inbox: true, limit: 0))) ?? 0
            DispatchQueue.main.async { [weak self] in
                guard let self = self, Capability.recording.isOn else { return }
                defer { self.reviewLoaded = true }
                guard n != self.reviewCount else { return }
                // more than before (not the first count at launch): that many just landed — said for a moment; the
                // items a "Filed to X" just said are not news (the tray's "+1" read as "it went to the Inbox")
                if self.reviewLoaded, n > self.reviewCount {
                    let grew = n - self.reviewCount
                    let filed = CACurrentMediaTime() < self.filedUntil ? min(self.filedCredit, grew) : 0
                    self.filedCredit -= filed
                    if grew - filed > 0 { self.announceInbox(grew - filed) }
                    emit(["event": "island_inbox_grew", "n": grew, "filed": filed])
                }
                self.reviewCount = n
                self.refresh()
            }
        }
    }

    /// Items a "Filed to X" toast has just named (Snapper.announceFiled): the to-review count's next rise by them is
    /// not announced again as "+n" in the tray (for a while; a filing whose items never come leaves no credit behind).
    private var filedCredit = 0
    private var filedUntil: CFTimeInterval = 0
    func expectFiled(_ n: Int) {
        guard n > 0 else { return }
        filedCredit = CACurrentMediaTime() < filedUntil ? filedCredit + n : n
        filedUntil = CACurrentMediaTime() + 30
    }

    /// "+n" with the tray in the right ear for a few seconds (a second batch within them adds to it): the inbox grew.
    func announceInbox(_ n: Int) {
        guard n > 0, Capability.recording.isOn else { return }
        newsCount = inboxNews ? newsCount + n : n
        newsUntil = CACurrentMediaTime() + Island.newsSeconds
        emit(["event": "island_inbox_news", "n": newsCount])
        refresh()
    }
}

let island = Island()
extension Island { static var shared: Island { island } }
