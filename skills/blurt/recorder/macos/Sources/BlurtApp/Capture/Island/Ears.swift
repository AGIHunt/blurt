// What the island's ears show (Island.swift): a few small, live layers — a breathing record dot and the time (pause
// bars when paused), counts with one of our line glyphs (every count one way: the glyph at 60 %, white digits — the
// cards' stack, the stills' snap frame), "+3" with the inbox's tray for a few seconds when new captures
// land (news, never a standing backlog: the menu bar and the open island keep the count). A standing thing alone is
// told across the notch, as a live activity is: its glyph on the left, its value on the right (`mark` | `text`). The
// launch hello (Peep turns to you and blinks in the right ear, then goes), the mic level, a voice waveform, Peep
// thinking while captures are organised (then a peep and a hop when they are sorted), an alert marker, "Sent" with the
// ok check. Every glyph in the ears is the BlurtIcon line family at one weight —
// the dogfood found filled SF Symbols (tray.full.fill, rectangle.stack.fill, camera.fill) opposite dictation's line
// keyboard in the same 20 pt strip, the filled tray a blob at 11 pt. No implicit animations: a new state replaces the
// old at once, never drawn over it.
//
// The right ear ends with the key the state belongs to (EarCap: a mint fn, a white V, a coral R), the island's lower edge
// lit in the same colour (Island.edgeColor).
//
// Peep (the brand character, Icons/Mascot.swift; the dark-notch frames) is in the ear for what Blurt is doing: it talks
// while you dictate (its beak with your voice, the level beside it), listens to a voice note (the wave beside it),
// thinks while a take is transcribed or captures are organised (with the count), peeps and hops when something is done
// (sent, saved, sorted), shakes its head when sorting failed, and says hello at launch.
import AppKit
import BlurtCore
import QuartzCore

/// SF Symbol → CGImage in one colour, cached.
func symbolImage(_ name: String, size: CGFloat, weight: NSFont.Weight = .semibold, color: NSColor = .white) -> CGImage? {
    let key = "\(name)-\(size)-\(weight.rawValue)-\(color.description)" as NSString
    if let c = symbolCache.object(forKey: key) { return (c as! CGImage) }   // swiftlint:disable:this force_cast
    guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))) else { return nil }
    var r = NSRect(origin: .zero, size: base.size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(base.size.width * 2), pixelsHigh: Int(base.size.height * 2),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)
    rep?.size = base.size
    guard let rep = rep, let g = NSGraphicsContext(bitmapImageRep: rep) else { return base.cgImage(forProposedRect: &r, context: nil, hints: nil) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = g
    base.draw(in: r)
    NSGraphicsContext.restoreGraphicsState()
    guard let img = rep.cgImage else { return nil }
    symbolCache.setObject(img as AnyObject, forKey: key)
    return img
}
private let symbolCache = NSCache<NSString, AnyObject>()

extension Loc {
    /// A count in the interface locale's digits and grouping.
    static func number(_ n: Int) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        return f.string(from: n as NSNumber) ?? "\(n)"
    }
}

/// The key a state belongs to, as the ear shows it.
struct EarCap: Equatable {
    static let height: CGFloat = 18
    var key: String
    var tone: KeyTone
    /// held down now (dictation while its key is held)
    var pressed = false
}

final class EarSlot {
    enum Content: Equatable {
        case none
        case recording(paused: Bool, time: String)
        /// a count with one of our line glyphs; `tint` colours both (a quieter count: white at 60 %)
        case count(icon: BlurtIcon, n: Int, tint: NSColor?)
        /// the hanging cards waiting (the left ear): the cards' stack at 60 % and its count in white, as every count;
        /// no mint at rest (the clasp of the card just caught carries that)
        case cards(Int)
        /// a count's glyph alone (60 %): the leading half of a thing told across the notch (its value in the other ear)
        case mark(BlurtIcon)
        /// the launch hello: Peep turns to you and blinks in the ear, then goes (Island.hello)
        case hello
        /// Peep alone in a state (dictation's working ears: thinking; a done moment: done)
        case peep(PeepState)
        /// Peep and a live level beside it: talking + dictation's mirrored level (the beak with the voice), or
        /// listening + a voice note's wave
        case peepLevel(PeepState, [Float])
        case level(Float)
        case wave([Float])
        /// `attn`: in the attention colour (dictation's clock counting down to the 30-minute limit)
        case text(String, mono: Bool, attn: Bool = false)
        /// captures being organised: Peep thinking (its eye looks round) and how many
        case thinking(n: Int)
        /// the organising ended: a peep and a hop, then "+n" (ok), or a head shake and a droop (it failed)
        case sorted(since: CFTimeInterval, ok: Bool, n: Int)
        /// one of our icons, breathing while `pulse` (dictation: transcribing = keyboard, polishing = wand); `lit`: in
        /// mint, still (a recording's pen while it is on: "on", not a passive count)
        case glyph(BlurtIcon, pulse: Bool, lit: Bool = false)
        /// three dots taking turns: working on it
        case dots
        /// one of our icons before a short text: dictation's style chip with the clock (list = Structured)
        case iconText(BlurtIcon, String, attn: Bool = false)
        /// two of them before the text: Structured (or Verbatim) and Translate together, with the clock
        case iconsText(BlurtIcon, BlurtIcon, String, attn: Bool = false)
        /// the ok check before a short text: a moment that worked ("Sent", after a double tap)
        case done(String)
        /// new captures just landed in the inbox: the tray and "+n", for a few seconds (Island.inboxNews)
        case news(Int)
        /// a take that just ended (RecordingDone): the ok check on a filled disc where the red dot was, centred on the
        /// dot, and the take's length at the time's own x — nothing moves, the ear keeps its width
        case finished(String)

        /// Same kind of thing (so a changing number doesn't rebuild the layers)
        func sameKind(_ o: Content) -> Bool {
            switch (self, o) {
            case (.none, .none), (.recording, .recording), (.count, .count), (.cards, .cards), (.level, .level), (.wave, .wave), (.text, .text),
                 (.thinking, .thinking), (.sorted, .sorted), (.dots, .dots),
                 (.done, .done), (.news, .news), (.hello, .hello), (.finished, .finished): return true
            case (.mark(let a), .mark(let b)): return a == b
            case (.peep(let a), .peep(let b)): return a == b
            case (.peepLevel(let a, _), .peepLevel(let b, _)): return a == b
            case (.glyph(let a, _, let la), .glyph(let b, _, let lb)): return a == b && la == lb
            case (.iconText(let a, _, _), .iconText(let b, _, _)): return a == b
            case (.iconsText(let a, let a2, _, _), .iconsText(let b, let b2, _, _)): return a == b && a2 == b2
            default: return false
            }
        }
    }

    let layer = CALayer()
    private let icon = CALayer()
    /// the second glyph of `iconsText`
    private let icon2 = CALayer()
    /// The ear's number or word: a picture of the line drawn with font smoothing (BlurtCore TextImage), as the island's
    /// buttons draw their titles — a CATextLayer draws without it, and its digits came out lighter than the glyph beside them.
    private let label = CALayer()
    private let dot = CALayer()
    private let bars = CAShapeLayer()          // the working dots
    /// level bars (recording, voice note, dictation): the base gradient, vertical, seen through the bars
    private let level = CAGradientLayer()
    private let levelMask = CAShapeLayer()
    private let chick = MascotLayer()
    /// the key this state belongs to, after the content (the right ear: fn while dictation listens, R while recording)
    private let capLayer = CALayer()
    private(set) var cap: EarCap?
    /// The voice level Peep's beak follows while it talks (the newest of the levels the ear was given).
    private var liveLevel: Float = 0
    /// How long the done clip (a peep and a hop) takes, before "+n" is all that is left.
    static var sortedSeconds: Double { MascotLibrary.shared.clip(.done)?.duration ?? 1.4 }
    /// Peep's square in the ear: its body and beak at rest fill it (a little taller than the 20 pt row: the island
    /// is black above and below it).
    static let chickSize: CGFloat = 24
    private(set) var content: Content = .none
    private var since = CACurrentMediaTime()
    private(set) var width: CGFloat = 0
    /// 12 medium, tabular digits: semibold at 60–92 % white went muddy on the black (a weight that says "important"
    /// in a colour that says "quiet").
    static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    /// A count's glyph (cards, tray, snap): 13 pt, the family's floor (docs/design/system.md §2.6).
    static let countGlyph: CGFloat = 13
    /// Every count's glyph is this quiet, its digits white: two counts of the same kind never differ in colour.
    static let countGlyphColor = NSColor(white: 1, alpha: 0.6)
    /// The cards' stack is drawn a little heavier than the ears' 1.2: its thin lines read lighter than the numeral.
    static let cardsWeight: CGFloat = 1.45
    /// The launch hello: Peep turns to you and blinks (the hello clip), then it goes.
    static var helloSeconds: Double { (MascotLibrary.shared.clip(.hello)?.duration ?? 1.5) + 0.9 }   // and a moment to read "Blurt is ready"
    static let noActions: [String: CAAction] = ["contents": NSNull(), "string": NSNull(), "bounds": NSNull(), "position": NSNull(),
                                                "hidden": NSNull(), "opacity": NSNull(), "frame": NSNull(), "path": NSNull(),
                                                "transform": NSNull(), "backgroundColor": NSNull(), "foregroundColor": NSNull(),
                                                "anchorPoint": NSNull(), "sublayerTransform": NSNull(), "strokeColor": NSNull(),
                                                "fillColor": NSNull(), "lineWidth": NSNull()]

    init() {
        label.contentsScale = 2
        label.contentsGravity = .resize
        dot.cornerRadius = 4
        bars.fillColor = nil
        bars.lineCap = .round
        bars.lineWidth = 2.2
        // the island's layers are y-down (a flipped view): green at the top of the group
        BrandGradient.layer(BrandGradient.linearStops, .vertical, flipped: true, into: level)
        levelMask.fillColor = nil
        levelMask.strokeColor = NSColor.black.cgColor
        levelMask.lineCap = .round
        level.mask = levelMask
        for l in [icon, icon2, label, dot, bars, level, chick, capLayer] { layer.addSublayer(l); l.isHidden = true }
        // nothing changes by itself: a CATextLayer renders its new string at the next display pass, outside the
        // transaction that disabled actions, so its implicit 0.25 s "contents" fade drew the new number over the old
        // one ("15" over "0:02" right after a take)
        for l in [layer, icon, icon2, label, dot, bars, level, levelMask, chick, capLayer] { l.actions = EarSlot.noActions }
        for l in [icon, icon2] {
            l.contentsGravity = .resizeAspect
            l.contentsScale = 2
        }
        chick.backdrop = .dark                 // the island is always black
    }

    var animating: Bool {
        switch content {
        case .recording(let p, _): return !p && !reduceMotion
        case .wave, .level: return true
        case .thinking, .peep: return false          // Peep runs its own timer
        case .hello: return CACurrentMediaTime() - since < EarSlot.helloSeconds + 0.1
        case .sorted(let s, _, _): return CACurrentMediaTime() - s < EarSlot.sortedSeconds + 0.3
        case .peepLevel, .dots: return true
        case .glyph(_, let p, _): return p && !reduceMotion
        default: return false
        }
    }


    func set(_ c: Content, cap k: EarCap? = nil) {
        guard c != content || k != cap else { return }
        cap = k
        if !c.sameKind(content) { since = CACurrentMediaTime() }
        content = c
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [icon, icon2, label, dot, bars, level] {
            l.isHidden = true
            l.opacity = 1
            l.setAffineTransform(.identity)
        }
        dot.cornerRadius = 4
        dot.borderWidth = 0
        dot.contents = nil
        switch c {
        case .thinking, .sorted, .hello, .peep, .peepLevel: break
        default: chick.clear(); chick.isHidden = true; chick.contents = nil; chick.level = nil
        }
        var x: CGFloat = 0
        func text(_ s: String, color: NSColor = NSColor(white: 1, alpha: 0.92)) {
            guard let line = TextImage.line(s, font: EarSlot.font, color: color.cgColor, scale: 2) else {
                label.contents = nil
                return
            }
            label.contents = line.image
            // centred on the row by the digits' cap height, not the line box (the glyph beside it is centred so too)
            label.frame = CGRect(x: x, y: -(line.size.height / 2).rounded(), width: line.size.width, height: line.size.height)
            label.isHidden = false
            x += line.size.width - 1
        }
        // dictation's glyphs: mint while blurt works for you (transcribing, polishing: they pulse); white while it
        // listens — the gradient bars beside it are the one brand mark then — and quiet once it has stopped (Sent)
        func glyph(_ ic: BlurtIcon, _ size: CGFloat, color: NSColor = BrandColor.Island.fill) {
            // (record: the island's ring and dot at one stroke, as on its home)
            icon.contents = ic == .record ? IslandGlyph.record.cgImage(size: size, color: color.cgColor, weight: 1.1)
                : ic.cgImage(size: size, scale: 2, color: color.cgColor, weight: 1.1)
            icon.frame = CGRect(x: x, y: -size / 2, width: size, height: size)
            icon.isHidden = false
            x += size + 3
        }
        // a count's glyph: the line family at the ears' one weight (as `iconText` and `done`), in the count's colour
        func line(_ ic: BlurtIcon, color: NSColor, weight: CGFloat = 1.2) {
            let size = EarSlot.countGlyph
            icon.contents = ic.cgImage(size: size, scale: 2, color: color.cgColor, weight: weight)
            icon.frame = CGRect(x: x, y: -size / 2, width: size, height: size)
            icon.isHidden = false
            x += size + 3         // glyph and number read as one token (4 pt + the digits' side bearing read as two)
        }
        switch c {
        case .none: break
        case .recording(let paused, let time):
            if paused {
                // paused says so in shape too, not only in colour: the pause bars where the red dot was
                icon.contents = BlurtIcon.pauseFill.cgImage(size: 10, scale: 2, color: BrandColor.Island.attn.cgColor)
                icon.frame = CGRect(x: -1, y: -5, width: 10, height: 10)
                icon.isHidden = false
            } else {
                dot.backgroundColor = BrandColor.Island.rec.cgColor
                dot.frame = CGRect(x: 0, y: -4, width: 8, height: 8)
                dot.isHidden = false
            }
            x = EarSlot.timeX
            text(time, color: paused ? BrandColor.Island.attn : NSColor(white: 1, alpha: 0.95))
        case .count(let ic, let n, let tint):
            line(ic, color: tint ?? EarSlot.countGlyphColor)
            text(Loc.number(n), color: tint ?? NSColor(white: 1, alpha: 0.92))
        case .cards(let n):
            // the cards glyph a little heavier: at the ear's weight its thin stack read lighter than the numeral
            line(.cards, color: EarSlot.countGlyphColor, weight: EarSlot.cardsWeight)
            text(Loc.number(n))
        case .mark(let ic):
            line(ic, color: EarSlot.countGlyphColor, weight: ic == .cards ? EarSlot.cardsWeight : 1.2)
            x -= 3
        case .hello:
            placeChick()
            playChick(.hello)
            x = EarSlot.chickSize - 2
        case .peep(let st):
            placeChick()
            playChick(st)
            x = EarSlot.chickSize - 2
        case .peepLevel(let st, let v):
            placeChick()
            liveLevel = v.last ?? 0
            if st == .talking { chick.level = { [weak self] in self?.liveLevel ?? 0 } }
            playChick(st)
            x = EarSlot.chickSize + 1
            if st == .talking {
                drawMirror(v, from: x)
                x += 21
            } else {
                drawWave(v, from: x)
                x += 40
            }
        case .level(let v):
            drawLevel(v)
            x = EarSlot.levelW
        case .wave(let v):
            drawWave(v)
            x = 40
        case .text(let s, _, let attn):
            text(s, color: attn ? BrandColor.Island.attn : NSColor(white: 1, alpha: 0.92))
        case .thinking(let n):
            placeChick()
            playChick(.thinking)
            x = EarSlot.chickSize + 1
            text(Loc.number(n))
        case .sorted(_, let ok, let n):
            placeChick()
            playChick(ok ? .done : .error)
            if n > 0 {
                x = EarSlot.chickSize + 1
                text("+" + Loc.number(n), color: NSColor(white: 1, alpha: 0.95))
                label.opacity = 0
            } else {
                x = EarSlot.chickSize - 2
            }
        case .glyph(let ic, let pulse, let lit):
            glyph(ic, 15, color: pulse || lit ? BrandColor.Island.fill : NSColor(white: 1, alpha: 0.6))
            x -= 3
        case .dots:
            drawDots(t: 0)
            x = 20
        case .iconText(let ic, let s, let attn):
            icon.contents = ic.cgImage(size: 12, scale: 2, color: BrandColor.Island.fill.cgColor, weight: 1.2)
            icon.frame = CGRect(x: 0, y: -6, width: 12, height: 12)
            icon.isHidden = false
            x = 15
            text(s, color: attn ? BrandColor.Island.attn : NSColor(white: 1, alpha: 0.92))
        case .iconsText(let a, let b, let s, let attn):
            for (l, ic) in [(icon, a), (icon2, b)] {
                l.contents = ic.cgImage(size: 12, scale: 2, color: BrandColor.Island.fill.cgColor, weight: 1.2)
                l.frame = CGRect(x: x, y: -6, width: 12, height: 12)
                l.isHidden = false
                x += 15
            }
            text(s, color: attn ? BrandColor.Island.attn : NSColor(white: 1, alpha: 0.92))
        case .finished(let s):
            // the disc in the dot's place (centred where the dot's centre was), the check knocked out in black
            let d: CGFloat = 14
            dot.backgroundColor = BrandColor.Island.ok.cgColor
            dot.cornerRadius = d / 2
            dot.frame = CGRect(x: 4 - d / 2, y: -d / 2, width: d, height: d)
            dot.isHidden = false
            // the check is the disc's own contents (the dot layer sits above the icon layer)
            dot.contents = BlurtIcon.check.cgImage(size: 10, scale: 2, color: NSColor.black.cgColor, weight: 1.9)
            dot.contentsGravity = .center
            dot.contentsScale = 2
            x = EarSlot.timeX
            text(s, color: NSColor(white: 1, alpha: 0.95))
        case .done(let s):
            icon.contents = BlurtIcon.check.cgImage(size: 12, scale: 2, color: BrandColor.Island.ok.cgColor, weight: 1.3)
            icon.frame = CGRect(x: 0, y: -6, width: 12, height: 12)
            icon.isHidden = false
            x = 15
            text(s)
        case .news(let n):
            line(.inbox, color: EarSlot.countGlyphColor)
            text("+" + Loc.number(n), color: NSColor(white: 1, alpha: 0.92))
        }
        capLayer.isHidden = k == nil
        if let k = k, let pic = KeyCapArt.image(k.key, height: EarCap.height, size: 10.5, tone: k.tone, pressed: k.pressed) {
            if x > 0 { x += 8 }
            capLayer.contents = pic.image
            capLayer.frame = CGRect(x: x, y: -EarCap.height / 2, width: pic.size.width, height: pic.size.height)
            x += pic.size.width
        }
        width = x
        layer.bounds = CGRect(x: 0, y: -10, width: max(1, x), height: 20)
        CATransaction.commit()
    }

    /// The bars (`p`, ear coordinates, round-capped strokes of `width`) as the mask of one vertical base gradient over
    /// the whole 18 pt group box: each bar shows the slice at its height — short bars read mint, tall ones show green
    /// tips and azure feet (gradient.vertical).
    private func showLevel(_ p: CGPath, width lw: CGFloat) {
        let box = CGRect(x: 0, y: -EarSlot.levelBox / 2, width: max(1, p.boundingBoxOfPath.maxX + lw), height: EarSlot.levelBox)
        level.frame = box
        levelMask.frame = level.bounds
        var t = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        levelMask.path = p.copy(using: &t)
        levelMask.lineWidth = lw
        level.isHidden = false
    }
    static let levelBox: CGFloat = 18
    /// The recording time's x after the dot (and after the finished take's disc: the number never moves).
    static let timeX: CGFloat = 15
    /// The level's width as drawn (four 2.2 pt bars 5 pt apart): the ear's trailing edge is the last bar's, so the
    /// meter ends where the pencil, and the snap count end.
    static let levelW: CGFloat = 17

    /// Recording: the mic level (4 steps). Gradient too — blurt hears you — but no glow: red owns that moment. In
    /// silence the bars rest at clearly staggered heights (4 / 7 / 5 / 3) in white 30 %, so they still read as a meter
    /// and never as four mint dots (dictation's "working" dots) or a flat tick; the gradient comes in with the voice.
    /// Paused, the ear shows no meter at all (Island.updateEars): the mic isn't listening.
    private func drawLevel(_ v: Float) {
        let p = CGMutablePath()
        let rest: [CGFloat] = [4, 7, 5, 3]
        let heard = v >= 0.2
        for i in 0..<4 {
            let th = Float(i + 1) / 5
            let hh: CGFloat = v >= th ? CGFloat(5 + i * 3) : rest[i]
            let x = CGFloat(i) * 5 + 1
            p.move(to: CGPoint(x: x, y: -hh / 2)); p.addLine(to: CGPoint(x: x, y: hh / 2))
        }
        if heard { showLevel(p, width: 2.2); return }
        bars.path = p
        bars.lineWidth = 2.2
        bars.strokeColor = NSColor(white: 1, alpha: 0.3).cgColor
        bars.fillColor = nil
        bars.isHidden = false
    }

    /// The voice note's live waveform.
    private func drawWave(_ v: [Float], from x0: CGFloat = 0) {
        let p = CGMutablePath()
        let n = min(10, v.count)
        for (i, a) in v.suffix(n).enumerated() {
            let hh = max(3, CGFloat(a) * 16)
            let x = x0 + CGFloat(i) * 4 + 1
            p.move(to: CGPoint(x: x, y: -hh / 2)); p.addLine(to: CGPoint(x: x, y: hh / 2))
        }
        showLevel(p, width: 2)
    }

    /// Dictation's level: 5 bars mirrored around the centre line, newest in the middle-right; they settle to 2.5 pt
    /// dots in silence.
    private func drawMirror(_ v: [Float], from x0: CGFloat) {
        let p = CGMutablePath()
        let last = Array(v.suffix(5))
        for i in 0..<5 {
            let a = i < last.count ? CGFloat(last[i]) : 0
            let hh = max(2.5, a * 15)
            let x = x0 + CGFloat(i) * 4 + 1
            p.move(to: CGPoint(x: x, y: -hh / 2)); p.addLine(to: CGPoint(x: x, y: hh / 2))
        }
        showLevel(p, width: 2.2)
    }

    /// Three dots, each lifting in turn (static with Reduce Motion).
    private func drawDots(t: Double) {
        let p = CGMutablePath()
        for i in 0..<3 {
            let ph = reduceMotion ? 0 : max(0, sin((t * 2.2 - Double(i) * 0.22) * 2 * .pi))
            let y = -CGFloat(ph) * 3
            p.addEllipse(in: CGRect(x: 2 + CGFloat(i) * 6.5 - 1.5, y: y - 1.5, width: 3, height: 3))
        }
        bars.path = p
        bars.lineWidth = 1.2
        bars.strokeColor = NSColor(white: 1, alpha: 0.9).cgColor
        bars.fillColor = NSColor(white: 1, alpha: 0.9).cgColor
        bars.isHidden = false
    }

    /// The ear's layer at a point (y = the ears row's centre line).
    func place(center c: CGPoint, now: CFTimeInterval) { position(CGPoint(x: c.x - width / 2, y: c.y), now) }
    func place(leading p: CGPoint, now: CFTimeInterval) { position(p, now) }
    func place(trailing p: CGPoint, now: CFTimeInterval) { position(CGPoint(x: p.x - width, y: p.y), now) }

    private func position(_ origin: CGPoint, _ now: CFTimeInterval) {
        layer.anchorPoint = .zero
        layer.position = CGPoint(x: origin.x.rounded(), y: origin.y - 10)
        layer.bounds = CGRect(x: 0, y: -10, width: max(1, width), height: 20)
        let t = now - since
        let reduce = reduceMotion
        switch content {
        case .recording(let paused, _):
            // a shallow breath (1.6 s, never below 80 %: any frame still reads as live red), still when paused or
            // with Reduce Motion
            dot.opacity = paused || reduce ? 1 : Float(0.8 + 0.2 * (0.5 + 0.5 * cos(t * 2 * .pi / 1.6)))
        case .sorted(let s, let ok, _):
            if reduce || !ok {
                label.opacity = Float(min(1, (now - s) / 0.6))
                break
            }
            // a peep and a hop (the clip), then the count appears beside it
            let d = EarSlot.sortedSeconds
            let open = Ease.outCubic(CGFloat(max(0, ((now - s) - d * 0.6) / (d * 0.4))))
            label.opacity = Float(open)
            label.setAffineTransform(CGAffineTransform(scaleX: 0.7 + 0.3 * Ease.outBack(open), y: 0.7 + 0.3 * Ease.outBack(open)))
        case .glyph(_, let pulse, _):
            icon.opacity = pulse && !reduce ? Float(0.5 + 0.5 * (0.5 + 0.5 * cos(t * 2 * .pi * 0.9))) : 1
        case .hello:
            // in for the hello, then away: it fades and slips 6 pt out (Reduce Motion: the still Peep, then a fade)
            let k = CGFloat(max(0, min(1, (t - (EarSlot.helloSeconds - 0.3)) / 0.3)))
            chick.opacity = Float(1 - k)
            chick.setAffineTransform(reduce ? .identity : CGAffineTransform(translationX: 6 * Ease.outCubic(k), y: 0))
        case .dots:
            drawDots(t: t)
        default: break
        }
    }

    /// Plays a clip on Peep unless it already plays it (a loop keeps going; a one-shot plays once and rests).
    private func playChick(_ st: PeepState) {
        if st != .talking { chick.level = nil }
        if chick.clip != st || (st.loops && !chick.isPlaying && !reduceMotion) { chick.play(st) }
    }

    private func placeChick() {
        let z = EarSlot.chickSize
        chick.setAffineTransform(.identity)
        chick.frame = CGRect(x: -2, y: -z / 2 - 1, width: z, height: z)
        chick.isHidden = false
        chick.opacity = 1
    }
}
