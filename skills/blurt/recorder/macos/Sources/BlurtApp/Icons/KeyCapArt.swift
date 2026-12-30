// One key, drawn (docs/design/system.md §2.7a): a face, a wall 2 pt under it and a hairline, as the keyboard on the
// website and in the setup assistant is built. Every key in the app is this drawing: the capture chrome's (KeyLine,
// KeyHint), the pages' and Settings' (KeyCaps, KeyCapsView, the shortcut recorder) and the island's.
//
// A key keeps its colour wherever it is shown: the dictation key is mint, the recording key coral, every other one
// plain. The colour is on the key itself, never on its modifiers (⌥ stays plain beside a coral R), and on nothing that
// isn't a key or what the key is doing now.
import AppKit
import SwiftUI
import BlurtCore

enum KeyTone: Equatable {
    /// `primary`: the one action of a view, a button with words on it (BrandButton); on black that is the `white` key
    case plain, white, primary, mint, coral, sky

    func paint(dark: Bool) -> BrandColor.Key.Paint {
        switch self {
        case .plain: return dark ? BrandColor.Key.plainDark : BrandColor.Key.plainLight
        case .white: return BrandColor.Key.white
        case .primary: return dark ? BrandColor.Key.primaryDark : BrandColor.Key.primaryLight
        case .mint: return BrandColor.Key.mint
        case .coral: return BrandColor.Key.coral
        case .sky: return BrandColor.Key.sky
        }
    }

    /// The tone of an action's key.
    static func of(_ a: HotAction) -> KeyTone { a == .toggleRecord ? .coral : .plain }

    /// Each cap's tone: only the last one, the key itself, has the action's.
    static func each(_ keys: [String], _ tone: KeyTone) -> [KeyTone] { keys.indices.map { $0 == keys.count - 1 ? tone : .plain } }
}

enum KeyCapArt {
    /// The wall under a key whose whole height (face and wall) is `height`.
    static func wall(_ height: CGFloat) -> CGFloat { height < 15 ? 1.5 : height < 30 ? 2 : (height * 0.09).rounded() }
    static func radius(_ height: CGFloat) -> CGFloat { ((height - wall(height)) * 0.29 * 2).rounded() / 2 }
    static func font(_ size: CGFloat) -> NSFont { .monospacedDigitSystemFont(ofSize: size, weight: .semibold) }
    /// As wide as it is high, wider for a named key ("space", "Right ⌘").
    static func width(_ key: String, size: CGFloat, height: CGFloat) -> CGFloat {
        max(height, ceil((key as NSString).size(withAttributes: [.font: font(size)]).width) + (size < 11 ? 9 : 10))
    }
    /// The hairline round face and wall: what keeps a white key's edge on a white page.
    static func rim(dark: Bool) -> NSColor {
        let k: CGFloat = BrandColor.increaseContrast ? 3 : 1
        return dark ? NSColor(white: 1, alpha: 0.1 * k) : NSColor(white: 0, alpha: 0.13 * k)
    }

    /// One key into the current context, `r` its whole box. `pressed`: the face down on its wall. `faded`: a key another
    /// copy of Blurt holds.
    static func draw(_ key: String, in r: NSRect, size: CGFloat, tone: KeyTone, dark: Bool, pressed: Bool = false, faded: Bool = false) {
        guard let ctx = NSGraphicsContext.current else { return }
        ctx.saveGraphicsState()
        defer { ctx.restoreGraphicsState() }
        if faded { ctx.cgContext.setAlpha(0.45); ctx.cgContext.beginTransparencyLayer(auxiliaryInfo: nil) }
        let p = tone.paint(dark: dark), face = body(in: r, paint: p, dark: dark, pressed: pressed)
        let a: [NSAttributedString.Key: Any] = [.font: font(size), .foregroundColor: p.ink]
        let s = (key as NSString).size(withAttributes: a)
        (key as NSString).draw(at: NSPoint(x: face.midX - s.width / 2, y: face.midY - s.height / 2), withAttributes: a)
        if faded { ctx.cgContext.endTransparencyLayer() }
    }

    /// The key without its letter, into the current context; returns the face, where the letter goes. `film`: over the
    /// face (the pointer).
    @discardableResult
    static func body(in r: NSRect, paint p: BrandColor.Key.Paint, dark: Bool, pressed: Bool = false, film: NSColor? = nil) -> NSRect {
        guard let ctx = NSGraphicsContext.current else { return r }
        let w = wall(r.height), rad = radius(r.height)
        // y grows downwards in a flipped view
        let down: CGFloat = ctx.isFlipped ? 1 : -1
        var face = NSRect(x: r.minX, y: ctx.isFlipped ? r.minY : r.minY + w, width: r.width, height: r.height - w)
        let base = face.offsetBy(dx: 0, dy: down * w)
        if pressed { face = face.offsetBy(dx: 0, dy: down * (w - 0.5)) }
        let whole = NSBezierPath(roundedRect: face.union(base), xRadius: rad, yRadius: rad)
        p.wall.setFill()
        whole.fill()
        p.face.setFill()
        let top = NSBezierPath(roundedRect: face, xRadius: rad, yRadius: rad)
        top.fill()
        if let film = film { film.setFill(); top.fill() }
        rim(dark: dark).setStroke()
        let edge = NSBezierPath(roundedRect: face.union(base).insetBy(dx: 0.25, dy: 0.25), xRadius: rad, yRadius: rad)
        edge.lineWidth = 0.5
        edge.stroke()
        return face
    }

    /// The pointer over a key with words: the face a step lighter (dark keys) or darker (white ones).
    static func hoverFilm(_ p: BrandColor.Key.Paint) -> NSColor {
        (p.face.usingColorSpace(.sRGB)?.brightnessComponent ?? 0) > 0.5 ? NSColor(white: 0, alpha: 0.05) : NSColor(white: 1, alpha: 0.1)
    }

    /// A key as a picture (the island's ears are layers).
    static func image(_ key: String, height: CGFloat, size: CGFloat, tone: KeyTone, dark: Bool = true, pressed: Bool = false) -> (image: CGImage, size: CGSize)? {
        let sz = CGSize(width: width(key, size: size, height: height), height: height)
        let img = renderImage(sz) { ctx in
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            draw(key, in: CGRect(origin: .zero, size: sz), size: size, tone: tone, dark: dark, pressed: pressed)
            NSGraphicsContext.restoreGraphicsState()
        }
        return img.map { ($0, sz) }
    }

    static func isDark(_ a: NSAppearance) -> Bool {
        a.bestMatch(from: [.darkAqua, .aqua, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua])
            .map { $0 == .darkAqua || $0 == .accessibilityHighContrastDarkAqua } ?? false
    }
}

/// A shortcut's keys, one key each (12 pt: 20 pt high; 11 pt: 19). `tone` is the key's own, on the last cap.
struct KeyCaps: View {
    let keys: [String]
    var size: CGFloat = 12
    var tone = KeyTone.plain
    var pressed = false
    @Environment(\.colorScheme) private var scheme

    init(_ keys: [String], size: CGFloat = 12, tone: KeyTone = .plain, pressed: Bool = false) {
        self.keys = keys; self.size = size; self.tone = tone; self.pressed = pressed
    }

    var body: some View {
        let height = size + 8, tones = KeyTone.each(keys, tone)
        HStack(spacing: Keycaps.gap) {
            ForEach(Array(keys.enumerated()), id: \.offset) { i, k in
                Canvas { ctx, box in
                    ctx.withCGContext { cg in
                        NSGraphicsContext.saveGraphicsState()
                        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
                        KeyCapArt.draw(k, in: CGRect(origin: .zero, size: box), size: size, tone: tones[i], dark: scheme == .dark, pressed: pressed)
                        NSGraphicsContext.restoreGraphicsState()
                    }
                }
                .frame(width: KeyCapArt.width(k, size: size, height: height), height: height)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(keys.joined(separator: " "))
    }

    /// A shortcut's label as caps: "⌃⌥R" → ["⌃", "⌥", "⇧", "R"]; the key after the modifiers is one cap ("F5", "Space").
    static func split(_ label: String) -> [String] {
        var caps: [String] = [], rest = ""
        for c in label.trimmingCharacters(in: .whitespaces) {
            if rest.isEmpty, "⌃⌥⇧⌘".contains(c) { caps.append(String(c)) } else { rest.append(c) }
        }
        return rest.isEmpty ? caps : caps + [rest]
    }
}

extension Hotkeys.Slot {
    var tone: KeyTone {
        switch self {
        case .action(let a): return KeyTone.of(a)
        case .dictationKey: return .mint
        case .cancelKey: return .plain
        }
    }
}
