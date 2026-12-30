// One key, drawn (docs/design/remote.md §What a key looks like): a face, and under its lower edge the wall it stands on, as on the Mac
// (KeyCapArt). Every key in the app is this drawing: the pages, the dock, the talk key, the computer keyboard, the keys at the sides in landscape,
// the row over the phone's keyboard, voice edit's buttons and the key editor. The wall comes out of the key's own height, so no key is larger or
// anywhere else than it was.
//
// Pressed, the face goes down onto its wall: 60 ms down, 110 back. What the computer holds down stays down: a modifier, the talk key while it
// listens. With Reduce Motion nothing moves, and the face's colour, the outline or the fill says it.
//
// Colour is only ever on a key, or on what a key is doing now: mint is dictation. The rest are greys.
import SwiftUI
import UIKit

enum KeyTone {
    /// every key
    case plain
    /// Return: the key that ends things, findable at a glance
    case strong
    /// Blurt's own on the computer: Snap, Copy Text, Translate, Cards … Not white: white was the brightest thing on the screen
    case blurt
    /// dictation: Speak, and Edit while it listens
    case mint
    /// a modifier locked down
    case latched
    /// on a card, which is about as light as a plain key's face
    case raised
    /// the one answer a card is waiting for
    case primary

    /// `pressed`: the face under a finger. A dark face goes lighter and a light one darker, so the words on it stay readable
    struct Paint { let face, pressed, wall, ink, small: UIColor }

    var paint: Paint {
        switch self {
        case .plain: Self.plainPaint
        case .strong: Self.strongPaint
        case .blurt: Self.blurtPaint
        case .mint: Self.mintPaint
        case .latched: Self.latchedPaint
        case .raised: Self.raisedPaint
        case .primary: Self.primaryPaint
        }
    }

    // words at least 4.5 : 1 on their face, pressed too, and marks 3 : 1 (KeyCapTests)
    private static let plainPaint = Paint(face: rgb(0x2D312F), pressed: rgb(0x4A4E4C), wall: rgb(0x181A19), ink: UIColor(white: 1, alpha: 0.95), small: UIColor(white: 1, alpha: 0.76))
    private static let strongPaint = Paint(face: rgb(0x555A57), pressed: rgb(0x656A67), wall: rgb(0x2D302F), ink: .white, small: UIColor(white: 1, alpha: 0.86))
    private static let blurtPaint = Paint(face: rgb(0x666E6A), pressed: rgb(0x565D5A), wall: rgb(0x3A3F3D), ink: .white, small: .white)
    // assets/color/tokens.json `key.mint`
    private static let mintPaint = Paint(face: Theme.mint, pressed: rgb(0x55C1A6), wall: rgb(0x36B295), ink: Theme.onMint, small: Theme.onMint)
    private static let latchedPaint = Paint(face: rgb(0xE0E3E1), pressed: rgb(0xC5C8C6), wall: rgb(0x9CA3A0), ink: rgb(0x10201C), small: rgb(0x10201C, 0.75))
    private static let raisedPaint = Paint(face: rgb(0x474C4A), pressed: rgb(0x5A5F5D), wall: rgb(0x181A19), ink: UIColor(white: 1, alpha: 0.95), small: UIColor(white: 1, alpha: 0.8))
    // `key.primary`, dark
    private static let primaryPaint = Paint(face: rgb(0xF2F4F3), pressed: rgb(0xD5D7D6), wall: rgb(0xA9B0AD), ink: rgb(0x10201C), small: rgb(0x10201C, 0.75))

    private static func rgb(_ v: Int, _ alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: alpha)
    }
}

/// The key's body. What's written on it goes into `face`, and goes down with it.
final class KeyCapView: UIView {
    let face = UIView()
    private let base = UIView()
    private(set) var tone = KeyTone.plain
    private var pressed = false, held = false, outlined = false
    var outline: CGFloat = 1.5
    /// nil: a pill's, half its height
    var radius: CGFloat? = Theme.keyRadius { didSet { setNeedsLayout() } }

    static let down = 0.06, back = 0.11

    /// The wall under a key `height` tall, face and wall together: 2.5 pt, less under a low one.
    static func wall(_ height: CGFloat, scale: CGFloat = UIScreen.main.scale) -> CGFloat {
        ((height < 30 ? 2 : 2.5) * scale).rounded() / scale
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        for v in [base, face] {
            v.layer.cornerCurve = .continuous
            addSubview(v)
        }
        face.clipsToBounds = true
        paint()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// `pressed`: under a finger. `held`: down with no finger on it, since the computer has it down. `outlined`: held for the next key only
    func show(_ tone: KeyTone, pressed: Bool = false, held: Bool = false, outlined: Bool = false) {
        let was = isDown
        self.tone = tone
        self.pressed = pressed
        self.held = held
        self.outlined = outlined
        paint()
        guard isDown != was else { return }
        guard window != nil else { return place() }
        UIView.animate(withDuration: isDown ? Self.down : Self.back, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut],
                       animations: place)
    }

    var isDown: Bool { pressed || held }

    private func paint() {
        let p = tone.paint
        face.backgroundColor = pressed ? p.pressed : p.face
        base.backgroundColor = p.wall
        face.layer.borderWidth = outlined ? outline : 0
        face.layer.borderColor = KeyTone.latched.paint.face.cgColor
    }

    private func place() {
        face.transform = isDown && !UIAccessibility.isReduceMotionEnabled ? CGAffineTransform(translationX: 0, y: Self.wall(bounds.height)) : .identity
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = Self.wall(bounds.height), size = CGSize(width: bounds.width, height: max(0, bounds.height - w)), r = radius ?? size.height / 2
        base.frame = CGRect(origin: CGPoint(x: 0, y: w), size: size)
        // by bounds and centre: the face may be down
        face.bounds = CGRect(origin: .zero, size: size)
        face.center = CGPoint(x: size.width / 2, y: size.height / 2)
        for v in [base, face] { v.layer.cornerRadius = min(r, size.height / 2) }
        place()
    }
}

extension KeySlot {
    /// Return's lighter grey, and Blurt's own. Record too: the talk key is the one key with a colour at rest
    var tone: KeyTone {
        switch action {
        case .blurt, .edit: .blurt
        case let .chord(c, _) where c.mods.isEmpty && c.key == "Return": .strong
        default: .plain
        }
    }
}

/// A key that is a button, with words or an icon set on it by UIKit: they go down with the face.
final class KeyButton: UIButton {
    private let cap = KeyCapView()
    /// nil: only the icon, no key round it
    var tone: KeyTone? { didSet { if tone != oldValue { press(); setNeedsLayout() } } }
    var outlined = false { didSet { if outlined != oldValue { press() } } }
    /// down with no finger on it (`KeyCapView.show`)
    var staysDown = false { didSet { if staysDown != oldValue { press() } } }
    var radius: CGFloat? { get { cap.radius } set { cap.radius = newValue } }

    override var isHighlighted: Bool { didSet { if isHighlighted != oldValue { press() } } }

    private func press() {
        cap.isHidden = tone == nil
        guard let tone else { return }
        cap.show(tone, pressed: isHighlighted, held: staysDown, outlined: outlined)
        if configuration != nil { return setNeedsUpdateConfiguration() }
        setNeedsLayout()
        guard window != nil else { return }
        UIView.animate(withDuration: cap.isDown ? KeyCapView.down : KeyCapView.back, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.layoutIfNeeded()
        }
    }

    /// From the button's middle to the face's, up or down.
    private var offset: CGFloat {
        guard tone != nil else { return 0 }
        let w = KeyCapView.wall(bounds.height)
        return cap.isDown && !UIAccessibility.isReduceMotionEnabled ? w / 2 : -w / 2
    }

    override func updateConfiguration() {
        super.updateConfiguration()
        guard var c = configuration, tone != nil else { return }
        // twice the way: the insets share it out over both sides
        c.contentInsets.top = max(0, offset * 2)
        c.contentInsets.bottom = max(0, -offset * 2)
        if c != configuration { configuration = c }
    }

    override func imageRect(forContentRect r: CGRect) -> CGRect { super.imageRect(forContentRect: r).offsetBy(dx: 0, dy: offset) }
    override func titleRect(forContentRect r: CGRect) -> CGRect { super.titleRect(forContentRect: r).offsetBy(dx: 0, dy: offset) }

    override func layoutSubviews() {
        if cap.superview == nil { insertSubview(cap, at: 0) }
        super.layoutSubviews()
        sendSubviewToBack(cap)
        cap.isHidden = tone == nil
        cap.frame = bounds
    }
}

/// The same key in the sheets, where nothing presses it: the key editor.
struct KeyCapBack: View {
    var tone = KeyTone.plain
    var radius: CGFloat = 10

    var body: some View {
        let p = tone.paint, shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        GeometryReader { g in
            let w = KeyCapView.wall(g.size.height)
            // a sheet is as dark as a plain key's wall: there the wall is darker, or it wouldn't be seen
            shape.fill(tone == .plain ? Color(white: 0.05) : Color(p.wall)).padding(.top, w)
            shape.fill(Color(p.face)).padding(.bottom, w)
        }
        .compositingGroup()     // made faint as one: the wall mustn't show through the face
    }
}
