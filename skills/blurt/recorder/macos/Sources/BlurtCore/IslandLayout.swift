// The island's geometry rules that don't need AppKit (BlurtApp Capture/Island/Island.swift, IslandContent.swift,
// Ears.swift, HangingCards.swift and Capture/LiveTranscript.swift draw them).
//
//  • the ears (IslandLayout.earOrigin): each ear's content sits against the island's *outer* edge, `earInset` in, in
//    both shapes — the notch's ears and the capsule — so a glyph keeps one leading x and a number one trailing x
//    through listening, transcribing, polishing and idle (the dogfood found them centred in their 56 pt ear, so the
//    mint glyph jumped 12 pt at the stop tap). Content wider than the ear widens that ear (IslandLayout.earSpan:
//    both ears, so the shape stays centred on the notch) instead of giving up its inset — "✓ Sent" sat 4 pt from the
//    island's rounded corner while the clock beside it kept 14. The other ear's content stays where it was
//    (IslandLayout.earReach: measured from the notch by its own need), the extra black outside it — a glyph never
//    jumps because the ear across the notch grew.
//  • one grid for the open island (v0.9-island r2): every leading glyph — a row's icon, the project chip's, a toast's
//    status mark — is centred on `iconColumn` (26 pt in), and every line of text starts on `textColumn` (42 pt in),
//    so a row, the chip and a toast line up whatever they say.
//  • a toast (IslandLayout.toast): its content box is never narrower than the shape it shows in (the notch plus both
//    ears, or 260 pt on a capsule); the mark in the leading slot, the text on the text column, and an action button
//    ending `earInset` from the right edge, under the right ear's number. Nothing is centred: like a list row, a
//    toast's line starts at the same x every time.
//    A line too long for the open width wraps — up to three lines (`wraps`, `toastLines`, `toastHeight`) — instead of
//    ending in "…" mid-word: the lines that explain a failure are the long ones.
//  • the ears (IslandLayout.earNeed): each side as wide as its own content needs — a "✓ Sent" in the right ear never
//    widens the left one, whose keyboard keeps its place and its 56 pt.
//  • time left (IslandLayout.timeLeft): rounded up, so the clock and the time left always add up to the limit.
//  • the live-text panel (IslandLayout.liveWidth, livePanelWidth): the island's lower half, one black surface with it —
//    the island takes the panel's width when the take starts (its ears at the outer edges), and the words come out
//    from under it with no gap and no step in width. The width is the island's without a toast (one during a take
//    never re-wraps the words). Corners 20, under the open island 22.
//  • the live-text panel's lines (IslandLayout.liveLines): the last three while the take listens, newest at the
//    bottom; once its text has gone in (typed), from the top, up to eight — a Structured list keeps its heading and
//    its first item in view before a double tap sends it — and a fade on the last line when there is more.
//  • the live-text panel at the end of a take: it keeps the width its words were laid out at and stays on the
//    island's bottom edge (never re-placed below the cards that came down meanwhile); the lower half of an open
//    island (a voice note) goes when the island closes (IslandLayout.livePanelGoes), instead of narrowing and
//    dropping loose below the new card for a second.
//  • a snap's card (CardShape): 84 pt high, as wide as its picture wants within 84…150 pt; a picture too wide or
//    too tall for that is shown whole (letterboxed on the card's surface), never as a blown-up slice of its middle.
import CoreGraphics

public enum IslandLayout {
    public static let earWidth: CGFloat = 56
    /// The ears' content and a toast's button keep this far from the island's outer edges.
    public static let earInset: CGFloat = 14
    /// A toast's text starts here (the island rows' 18 pt side inset).
    public static let toastInset: CGFloat = 18
    /// A toast on a capsule (no notch) is at least this wide.
    public static let capsuleToastWidth: CGFloat = 260
    /// The open island's one icon column (the centre of every leading glyph) and text column.
    public static let iconColumn: CGFloat = 26
    public static let textColumn: CGFloat = 42
    /// The open voice / recording body's side edges: the ears' content lines up with them while it is open.
    public static let bodyInset: CGFloat = 18

    public enum Side { case left, right }

    /// Where an ear's content (`width` wide) starts, in the island's coordinates: `outer` is the island's outer edge
    /// on that side (its minX for the left ear, its maxX for the right), `inner` the notch's edge on that side (nil on
    /// a capsule: nothing to slide under).
    public static func earOrigin(_ side: Side, width: CGFloat, outer: CGFloat, inner: CGFloat?) -> CGFloat {
        // (only a shape narrower than its content — while the ear still grows to `earSpan` — gives up the inset)
        var inset = earInset
        if let n = inner {
            let room = abs(n - outer) - 2            // keep 2 pt clear of the notch
            inset = max(2, min(earInset, room - width))
        }
        return side == .left ? outer + inset : outer - inset - width
    }

    /// How wide an ear has to be for content `width` wide to keep `earInset` from the outer edge and 2 pt from the
    /// notch: the usual 56 pt, more for a wider one ("✓ 已发送", a Structured clock counting down).
    public static func earWidth(content width: CGFloat) -> CGFloat { max(earWidth, ceil(width) + earInset + 2) }

    /// Both ears' width beside a notch: the wider of the two needs, so the shape stays centred on the notch.
    public static func earSpan(left: CGFloat, right: CGFloat) -> CGFloat {
        max(earWidth(content: left), earWidth(content: right))
    }

    /// One ear's width beside the notch: 0 when it says nothing, else what its own content needs (the other side's
    /// content never widens it).
    public static func earNeed(content width: CGFloat, shown: Bool) -> CGFloat { shown ? earWidth(content: width) : 0 }

    /// The shape's centre offset from the notch's with ears `left` and `right` wide (each side its own).
    public static func earShift(left: CGFloat, right: CGFloat) -> CGFloat { (right - left) / 2 }

    /// Where something `width` wide starts to hang centred under the island's middle `mid`: on the pixel grid, and on the screen.
    public static func hangX(under mid: CGFloat, width: CGFloat, in screen: CGRect, scale: CGFloat) -> CGFloat {
        let k = max(1, scale)
        return min(max(((mid - width / 2) * k).rounded() / k, screen.minX), max(screen.minX, screen.maxX - width))
    }

    /// How far from the notch an ear's content measures its outer edge, while the shape's ear is `shape` wide (as it
    /// springs): its own need (`earWidth(content:)`), never more — so when the *other* ear widens ("✓ Sent", a clock
    /// past 9:59) this one's glyph stays where it was and the extra black is outside it; and never beyond the shape,
    /// so a growing ear's content rides the edge rather than standing outside the black.
    public static func earReach(content width: CGFloat, shape: CGFloat) -> CGFloat {
        max(earWidth, min(earWidth(content: width), shape))
    }

    /// A camera cutout less wide than this many times its own height is a punch hole, not a notch: the touch-screen
    /// MacBook Pro's hole is 59 × 40 pt (1.5), a 14" MacBook Pro's notch 185 × 32 pt (5.8). A ratio, not a width: in a
    /// Larger Text display mode everything is fewer points, and that notch is about 110 pt at 1024 × 663.
    public static let punchHoleMaxAspectRatio: CGFloat = 3
    /// The middle the ears keep clear of beside a punch hole while something is live. macOS draws its own island over
    /// the hole and grows it to about 140 pt while the microphone or camera is on (the indicator shows in it), so the
    /// ears stand where they would beside a 14" MacBook Pro's notch.
    public static let punchHoleLiveWidth: CGFloat = 185

    public struct Cutout: Equatable {
        /// The middle while the ears, a toast or the open island show.
        public var live: CGSize
        /// The middle at rest (nothing in the ears).
        public var rest: CGSize
        /// The island's top edge, down from the screen's: 0 flush with a notch; beside a punch hole the island floats
        /// as macOS's own does, a capsule from here to the unsafe band's bottom.
        public var top: CGFloat = 0
        public var floats: Bool { top > 0 }
    }

    /// The island's middle on a screen whose gap between the menu bar's two halves is `gap` wide, its unsafe band
    /// `safeTop` tall and its menu bar `menuBar` tall: a notch as it is, live or at rest. A punch hole: at rest only the
    /// hole (under macOS's own island, no drawn notch beside it); live `liveWidth` wide, a capsule floating as macOS's
    /// island does — from the menu bar's extra height (45 − 40 = 5 pt) down to the unsafe band's bottom — so the black
    /// lines up with macOS's grown island and the ears sit outside it, centred on the menu bar's row.
    public static func cutout(gap: CGFloat, safeTop: CGFloat, menuBar: CGFloat,
                              liveWidth: CGFloat = punchHoleLiveWidth) -> Cutout {
        let hole = CGSize(width: gap, height: safeTop)
        guard gap < safeTop * punchHoleMaxAspectRatio else { return Cutout(live: hole, rest: hole) }
        let top = max(1, menuBar - safeTop)
        return Cutout(live: CGSize(width: max(gap, liveWidth), height: max(1, safeTop - top)), rest: hole, top: top)
    }

    /// The narrowest a toast's shape is: the notch with both ears, or the capsule's minimum.
    public static func toastFloor(notchWidth: CGFloat?) -> CGFloat {
        notchWidth.map { $0 + 2 * earWidth } ?? capsuleToastWidth
    }

    public struct Toast: Equatable {
        /// The content box's width (= the shape's, between the floor and `maxWidth`).
        public var width: CGFloat
        /// Where the leading group (icon / badge, then the text) starts.
        public var leadX: CGFloat
        /// The text's width as drawn (cut short with "…" when the box is full).
        public var textWidth: CGFloat
        /// The action button's x (nil: no button).
        public var buttonX: CGFloat?
        /// The text doesn't fit on one line at the widest the shape goes: it wraps (`textWidth` is the wrap width;
        /// at most `toastMaxLines`, the row `toastHeight` high).
        public var wraps = false
    }

    /// A toast's row: 46 pt for one line, a line's height more for each further one.
    public static let toastLineHeight: CGFloat = 17
    /// Three: two cut the launch line's list of shortcuts mid-word ("…and ⌃⌥⇧⌘L w…"), the part that says what is wrong.
    public static let toastMaxLines = 3
    public static func toastHeight(lines: Int) -> CGFloat { 46 + CGFloat(min(max(1, lines), toastMaxLines) - 1) * toastLineHeight }
    /// How many lines a wrapped toast's text takes: `wrapped` its height laid out at the wrap width, `line` one line's.
    public static func toastLines(wrapped: CGFloat, line: CGFloat) -> Int {
        guard line > 0 else { return 1 }
        return min(toastMaxLines, max(1, Int(((wrapped - line) / toastLineHeight).rounded()) + 1))
    }

    /// `lead`: the leading slot's width (from `leadX` to the text); `art`: the slot holds the mascot (drawn from the
    /// left edge). Every toast has its slot filled — a status mark, the spinner, Peep — and nothing is centred:
    /// the text starts at `leadX + lead` whatever its length.
    public static func toast(text: CGFloat, lead: CGFloat = textColumn - toastInset, art: Bool = false, button: CGFloat?,
                             floor: CGFloat, maxWidth: CGFloat, buttonGap: CGFloat = 10) -> Toast {
        let right = button.map { earInset + $0 + buttonGap } ?? toastInset
        let leadX = art ? 0 : toastInset
        let want = leadX + lead + text + right
        let width = min(maxWidth, max(floor, want))
        let room = max(0, width - leadX - lead - right)
        return Toast(width: width, leadX: leadX, textWidth: min(text, room), buttonX: button.map { width - earInset - $0 },
                     wraps: text > room + 0.5)
    }

    /// The time left of a limit, in whole seconds rounded up (40 s cap, 37.6 s in: "0:03" beside the clock's "0:37").
    public static func timeLeft(limit: Double, elapsed: Double) -> Int {
        Int(max(0, limit - elapsed).rounded(.up))
    }

    /// The closed island's width while a take listens or something hangs joined under it (live words, ⌥T's card): one
    /// width from the first moment to the last word, so nothing grows sideways when the words come. The ears stand at
    /// its outer edges.
    /// Even, so both edges are on whole points about the screen's middle: the window with the words is placed on whole
    /// points, and half a point off showed as a step in the edge (2026-12-25).
    public static func liveWidth(notchWidth: CGFloat) -> CGFloat {
        2 * (max(livePanelMinWidth, notchWidth + 2 * liveEar) / 2).rounded(.up)
    }
    static let liveEar: CGFloat = 88

    /// The live-text panel's width: the island's own (its resting width, so the words don't re-wrap while it springs),
    /// never narrower than a line that holds a phrase.
    public static func livePanelWidth(islandWidth: CGFloat, open: Bool, screenWidth: CGFloat) -> CGFloat {
        min(open ? islandWidth : max(livePanelMinWidth, islandWidth), screenWidth - 32)
    }

    /// The narrowest the live panel is (a line has to hold a phrase).
    public static let livePanelMinWidth: CGFloat = 340

    /// The live panel's lines while listening: the last three, newest at the bottom.
    public static let liveListeningLines = 3
    /// …and once its text has gone in: from the top, up to this many.
    public static let liveTypedLines = 8

    /// Which of `total` laid-out lines show: while listening the last `liveListeningLines`; once typed the first
    /// `liveTypedLines`. `more`: lines are left out below the last one shown (it fades out).
    public static func liveLines(total: Int, typed: Bool) -> (range: Range<Int>, more: Bool) {
        guard total > 0 else { return (0..<0, false) }
        if typed { let n = min(total, liveTypedLines); return (0..<n, total > n) }
        return (max(0, total - liveListeningLines)..<total, false)
    }

    /// The live panel goes now, as the island moves: it hung under the open island (`laidOutOpen`: a voice note) and
    /// the island has closed (`open`) — the note is over and its card has the words.
    public static func livePanelGoes(laidOutOpen: Bool, open: Bool) -> Bool { laidOutOpen && !open }

    /// The live panel's corner radius: the open island's 22, else 20.
    public static func livePanelRadius(open: Bool) -> CGFloat { open ? 22 : 20 }

    /// The lit lower edge: how much of the wall shows under the island alone, and under the words.
    public static let edge: CGFloat = 3
    public static let panelEdge: CGFloat = 4
}

public enum CardShape {
    public static let height: CGFloat = 84
    public static let minWidth: CGFloat = 84
    public static let maxWidth: CGFloat = 150
    /// Aspect fill crops at most this much of the picture; beyond it the picture is shown whole.
    public static let maxCrop: CGFloat = 0.4

    public struct Fit: Equatable {
        public var size: CGSize
        /// true: the picture fills the card (a little of its edges cut); false: it is shown whole, centred on the
        /// card's surface.
        public var fills: Bool
    }

    /// A snap's card for a picture `pixels` big (nil: no picture yet — the classic 4:3 card).
    public static func shot(_ pixels: CGSize?) -> Fit {
        guard let p = pixels, p.width > 0, p.height > 0 else { return Fit(size: CGSize(width: 112, height: height), fills: true) }
        let aspect = p.width / p.height
        let w = min(maxWidth, max(minWidth, (height * aspect).rounded()))
        return Fit(size: CGSize(width: w, height: height), fills: fills(picture: p, box: CGSize(width: w, height: height)))
    }

    /// Whether `picture` may fill `box` (aspect fill), or must be shown whole (aspect fit): fill only while it cuts
    /// at most `maxCrop` of the picture.
    public static func fills(picture p: CGSize, box b: CGSize) -> Bool {
        guard p.width > 0, p.height > 0, b.width > 0, b.height > 0 else { return true }
        let a = p.width / p.height, c = b.width / b.height
        let kept = min(a / c, c / a)                 // the share of the picture that stays visible under aspect fill
        return 1 - kept <= maxCrop
    }
}
