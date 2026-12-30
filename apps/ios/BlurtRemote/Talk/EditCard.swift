// Voice edit on the stage (docs/design/voice-edit.md §Where 修改 is on the phone): a dictation lands, and its words are here with Edit beside them. The words
// go after a while and the button stays, by itself. It's in one place through all of it, by the thumb: Edit, Done while it listens, at work, and
// Edit again beside what came of it, “3 changes” with Undo, or a line. Only the new text to be answered, with Apply and Discard, is without it.
//
// A slab like the toast's, so the words keep their contrast over the picture; they follow the system's text size as the status card's do.
import BlurtRemoteKit
import UIKit

final class EditCard: UIView, UITextViewDelegate {
    enum Shows: Equatable {
        case none
        /// the button, and no card around it
        case alone
        case typed(String)
        case listening(final: String, pending: String)
        /// what was said, while the computer still tells it
        case working(String)
        /// the change itself where it is known: “1 change” says too little
        case applied(Int, change: String? = nil)
        case preview(String)
        case line(String)
    }

    static var working: String { String(localized: "Editing") }
    static var say: String { String(localized: "Say what to change") }
    static var hint: String { String(localized: "Say what to change in the selected text or the text before the cursor.") }

    var onAnswer: ((RemoteBlurtCommand) -> Void)?
    private(set) var shows = Shows.none
    /// the computer's picture is under it, with what was done: a result is its check, Undo and Edit, and a line no wider than it is
    private var picture = false
    /// the buttons are off the picture (EditRail): only words are here, and nothing where the picture says enough
    private var railed = false
    private var bare: Bool { if picture, case .applied = shows { true } else { false } }
    private let label = UILabel()
    private let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)))
    private let title = UILabel()
    private let text = UITextView()
    /// the new text runs into it while there's more below: nobody should apply an ending they didn't know was there
    private let more = CAGradientLayer()
    /// measured: the text view's own contentSize is settled only later
    private var textHeight: CGFloat = 0
    let edit = EditButton()
    private let undo: KeyButton, apply: KeyButton, discard: KeyButton, cancel: KeyButton
    /// the thumb is at the left
    var lefty = false { didSet { if lefty != oldValue { setNeedsLayout() } } }

    static let maxWidth: CGFloat = 440
    /// `edge`: from the card's sides to its buttons; `above`: over and under words that have a row of their own
    private static let inset: CGFloat = 14, between: CGFloat = 12, buttonH: CGFloat = 44, mark: CGFloat = 28, edge: CGFloat = 8, above: CGFloat = 14
    /// Undo from Edit: at 8 pt people feared hitting the wrong one
    private static let apart: CGFloat = 16
    private static let lines = 3

    private static func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular, most: CGFloat, _ traits: UITraitCollection? = nil) -> UIFont {
        UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: size, weight: weight), maximumPointSize: most, compatibleWith: traits)
    }

    private static func button(_ t: String, tone: KeyTone) -> KeyButton {
        var c = UIButton.Configuration.plain()
        c.title = t
        c.baseForegroundColor = tone.paint.ink
        c.titleLineBreakMode = .byTruncatingTail
        c.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)       // the width is ours to say (`width(of:)`)
        c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
            var a = a
            a.font = font(15, .semibold, most: 20)
            return a
        }
        let b = KeyButton(configuration: c)
        b.radius = nil
        b.tone = tone
        return b
    }

    override init(frame: CGRect) {
        undo = Self.button(String(localized: "Undo"), tone: .raised)
        // the lightest key; mint would say it's listening
        apply = Self.button(String(localized: "Apply"), tone: .primary)
        discard = Self.button(String(localized: "edit.discard", defaultValue: "Discard"), tone: .raised)
        cancel = Self.button(String(localized: "Cancel"), tone: .raised)
        super.init(frame: frame)
        layer.cornerRadius = Theme.radius
        layer.cornerCurve = .continuous
        layer.borderColor = Theme.edge.cgColor
        isHidden = true
        label.numberOfLines = Self.lines
        label.textColor = Theme.mark
        title.textColor = Theme.caption
        text.backgroundColor = .clear
        text.textColor = Theme.mark
        text.isEditable = false
        text.isSelectable = false
        text.textContainerInset = .zero
        text.textContainer.lineFragmentPadding = 0
        text.indicatorStyle = .white
        text.delegate = self
        more.colors = [Theme.slab.withAlphaComponent(0).cgColor, Theme.slab.cgColor]
        check.tintColor = Theme.mint
        check.contentMode = .center
        for v in [label, check, title, text, edit, undo, apply, discard, cancel] as [UIView] { addSubview(v) }
        layer.addSublayer(more)
        for (b, c) in [(undo, RemoteBlurtCommand.editUndo), (apply, .editApply), (discard, .editDiscard), (cancel, .dictationCancel)] {
            b.addAction(UIAction { [weak self] _ in Haptics.tick(); self?.onAnswer?(c) }, for: .touchUpInside)
        }
        fonts()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func fonts() {
        label.font = Self.font(15, most: 22, traitCollection)
        title.font = Self.font(13, .medium, most: 18, traitCollection)
        text.font = Self.font(16, most: 23, traitCollection)
        edit.font = Self.font(15, .semibold, most: 20, traitCollection)
    }

    func show(_ s: Shows, picture on: Bool = false, rail: Bool = false) {
        let changed = s != shows || on != picture || rail != railed
        let was = shows
        shows = s
        picture = on
        railed = rail
        isHidden = s == .none || rail && (s == .alone || bare)
        edit.refresh()
        guard changed, s != .none else { return }
        let alone = s == .alone
        backgroundColor = alone ? .clear : Theme.slab
        layer.borderWidth = alone ? 0 : 1
        if case .listening = s { cancel.isHidden = false } else { cancel.isHidden = true }
        if case .applied = s { undo.isHidden = false; check.isHidden = false } else { undo.isHidden = true; check.isHidden = true }
        if case let .preview(t) = s {
            title.text = String(localized: "Rewrite · Not applied")
            text.text = t
            text.contentOffset = .zero
        }
        let preview = isPreview
        for v in [text, apply, discard] as [UIView] { v.isHidden = !preview }
        // at work the button has only room to turn: what's happening is said beside it, under what was said
        let working = { if case let .working(t) = s { !t.isEmpty } else { false } }()
        if working { title.text = Self.working }
        title.isHidden = !preview && (!working || rail)
        edit.isHidden = preview || rail
        if rail { for b in [undo, cancel] { b.isHidden = true } }
        label.isHidden = preview || alone || bare
        more.isHidden = !preview
        setNeedsLayout()
        // said once, not at every word heard
        if case .listening = s { if case .listening = was { return }; return speak(Self.say) }
        if case .typed = s { return }
        if s == was { return }
        if case .working = s { if case .working = was { return }; return speak(Self.working) }
        speak(spoken)
    }

    private func speak(_ t: String) { if !t.isEmpty { UIAccessibility.post(notification: .announcement, argument: t) } }

    private var spoken: String {
        switch shows {
        case .none, .alone: ""
        case let .typed(t), let .line(t): t
        case let .working(t): t.isEmpty ? Self.working : t
        case let .listening(f, p): f + p
        case let .applied(n, change): change ?? Self.changes(n)
        case let .preview(t): String(localized: "Rewrite · Not applied") + " " + t
        }
    }

    static func changes(_ n: Int) -> String { String(localized: "\(n) changes") }

    private var isPreview: Bool { if case .preview = shows { true } else { false } }

    /// The newest words, as many as the lines take: what was said first has been read. Settled words bright, the ones still being heard quieter.
    /// Measured, so it's never the label that cuts, which it would do at the newest end.
    static func newest(_ final: String, _ pending: String = "", width: CGFloat, size: CGFloat = 15, lines: Int = EditCard.lines) -> NSAttributedString {
        let font = UIFont.systemFont(ofSize: size), all = Array(final + pending), settled = final.count
        func from(_ cut: Int) -> NSAttributedString {
            let t = NSMutableAttributedString(string: cut > 0 ? "…" : "", attributes: [.foregroundColor: Theme.caption])
            t.append(NSAttributedString(string: String(all[min(cut, settled)..<settled]), attributes: [.foregroundColor: Theme.mark]))
            t.append(NSAttributedString(string: String(all[max(cut, settled)...]), attributes: [.foregroundColor: Theme.caption]))
            t.addAttribute(.font, value: font, range: NSRange(location: 0, length: t.length))
            return t
        }
        // not from the middle of a word, nor with the space before it
        func whole(_ n: Int) -> Int {
            guard n > 0 else { return 0 }
            func latin(_ c: Character) -> Bool { c.isASCII && !c.isWhitespace }
            var i = n
            if latin(all[n - 1]) { while i < all.count, latin(all[i]) { i += 1 } }
            while i < all.count, all[i].isWhitespace { i += 1 }
            return i < all.count ? i : n          // one endless word
        }
        func fits(_ cut: Int) -> Bool {
            ceil(from(cut).boundingRect(with: CGSize(width: width - 1, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, context: nil).height)
                <= ceil(font.lineHeight * CGFloat(lines)) + 1
        }
        // no line takes more than its width in the narrowest letters
        var low = max(0, all.count - Int(width / (size * 0.2)) * lines), high = all.count
        if fits(whole(low)) { return from(whole(low)) }
        while high - low > 1 {
            let mid = (low + high) / 2
            if fits(whole(mid)) { high = mid } else { low = mid }
        }
        return from(whole(high))
    }

    /// Cancel and Undo: no wider than Edit beside them, unless the word is.
    private func width(of b: KeyButton) -> CGFloat {
        let word = ceil(b.intrinsicContentSize.width) - 8
        return max(word + 12, min(edit.width, word + 28))
    }

    private func words(_ width: CGFloat) -> NSAttributedString {
        switch shows {
        case let .typed(t): Self.newest(t, width: width, size: label.font.pointSize, lines: label.numberOfLines)
        case let .listening(f, p) where (f + p).isEmpty: NSAttributedString(string: Self.say, attributes: [.foregroundColor: Theme.caption])
        case let .listening(f, p): Self.newest(f, p, width: width, size: label.font.pointSize, lines: label.numberOfLines)
        case let .working(t) where !t.isEmpty: Self.newest(t, width: width, size: label.font.pointSize, lines: label.numberOfLines)
        default: NSAttributedString(string: spoken, attributes: [.foregroundColor: Theme.mark])
        }
    }

    /// The words over the buttons, not beside them: what's being said needs the width, and Cancel is at the other end. What was changed, or
    /// a result's sentence, only where it has no room beside them (a long one, large text, a narrow phone).
    private func stacked(_ width: CGFloat) -> Bool {
        switch shows {
        case .listening: return true
        case let .working(t): return !t.isEmpty
        case .applied:
            if bare { return false }
            let room = width - Self.inset - Self.mark - Self.between - self.width(of: undo) - Self.apart - edit.width - Self.edge
            return (spoken as NSString).size(withAttributes: [.font: label.font!]).width + 1 > room
        case .line:
            let room = width - Self.inset - Self.between - edit.width - Self.edge
            let all = (spoken as NSString).boundingRect(with: CGSize(width: room, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, attributes: [.font: label.font!], context: nil)
            return ceil(all.height) > ceil(label.font.lineHeight * CGFloat(Self.lines)) + 1
        default: return false
        }
    }

    /// As wide as it may be in every state, so Edit doesn't move. `most`: the room there is, which only the new text takes. `gap`: what's free under
    /// the picture; the card covers no more of it than it must, so there are fewer lines where that's small.
    func size(width: CGFloat, most: CGFloat, gap: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        fonts()
        let width = min(width, Self.maxWidth), inner = width - Self.inset * 2
        if isPreview {
            let t = ceil(text.sizeThatFits(CGSize(width: inner, height: .greatestFiniteMagnitude)).height)
            let rest = Self.inset + ceil(title.font.lineHeight) + 8 + Self.between + Self.buttonH + Self.inset
            return CGSize(width: width, height: min(most, rest + t))
        }
        if railed {
            func high(_ lines: Int) -> CGFloat { ceil(label.font.lineHeight * CGFloat(lines)) + Self.above * 2 }
            var lines = Self.lines
            switch shows {
            case .listening, .working: while lines > 1, high(lines) > gap { lines -= 1 }
            default: break
            }
            label.numberOfLines = lines
            label.lineBreakMode = .byTruncatingTail
            label.attributedText = words(inner)
            let said = label.sizeThatFits(CGSize(width: inner, height: .greatestFiniteMagnitude))
            // a line takes no more than it needs; words being said would move as it grew
            let narrow: Bool = { if case .line = shows { true } else { false } }()
            return CGSize(width: narrow ? min(width, ceil(said.width) + Self.inset * 2) : width, height: ceil(said.height) + Self.above * 2)
        }
        if bare { return CGSize(width: Self.edge + Self.mark + self.width(of: undo) + Self.apart + edit.width + Self.edge, height: edit.height + Self.edge * 2) }
        let over = stacked(width), base = edit.height + Self.edge * 2, line = label.font.lineHeight
        func high(_ text: CGFloat) -> CGFloat { over ? base + Self.above / 2 + ceil(text) : max(base, ceil(text) + 16) }
        var lines = Self.lines
        // a result is a sentence to read to its end; somebody's own words needn't be all there
        switch shows {
        case .typed, .listening, .working: while lines > 1, high(line * CGFloat(lines)) > max(gap, base) { lines -= 1 }
        case .applied: lines = 1
        default: break
        }
        label.numberOfLines = lines
        let taken = over ? 0 : edit.width + Self.edge + Self.between - Self.inset + (undo.isHidden ? 0 : self.width(of: undo) + Self.apart)
        let room = inner - taken - (check.isHidden ? 0 : Self.mark)
        label.attributedText = words(room)
        // what it was and what it is now are at the two ends
        label.lineBreakMode = { if case .applied = shows { .byTruncatingMiddle } else { .byTruncatingTail } }()
        let said = label.sizeThatFits(CGSize(width: room, height: .greatestFiniteMagnitude))
        let narrow: Bool = { if picture, !over, case .line = shows { true } else { false } }()
        return CGSize(width: narrow ? min(width, taken + Self.inset * 2 + ceil(said.width)) : width, height: high(said.height))
    }

    /// Where the card goes when its corner by the thumb is at `corner`; the button by itself is where it was in the card.
    func place(_ s: CGSize, corner: CGPoint) {
        var r = CGRect(x: lefty ? corner.x : corner.x - s.width, y: corner.y - s.height, width: s.width, height: s.height)
        if shows == .alone {
            let b = buttonFrame(in: s)
            r = CGRect(x: lefty ? r.maxX - b.maxX : r.minX + b.minX, y: r.minY + b.minY, width: b.width, height: b.height)
        }
        frame = r
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds.insetBy(dx: Self.inset, dy: 0)
        if isPreview {
            let th = ceil(title.font.lineHeight), y = bounds.maxY - Self.inset - Self.buttonH
            title.textAlignment = .natural
            title.frame = CGRect(x: b.minX, y: Self.inset, width: b.width, height: th)
            let top = title.frame.maxY + 8
            text.frame = CGRect(x: b.minX, y: top, width: b.width, height: max(0, y - Self.between - top))
            textHeight = ceil(text.sizeThatFits(CGSize(width: b.width, height: .greatestFiniteMagnitude)).height)
            text.isScrollEnabled = textHeight > text.frame.height + 1
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let fade = min(36, text.frame.height / 3)
            more.frame = CGRect(x: b.minX, y: text.frame.maxY - fade, width: b.width, height: fade)
            CATransaction.commit()
            scrollViewDidScroll(text)
            let w = (b.width - 8) / 2
            discard.frame = side(CGRect(x: b.minX, y: y, width: w, height: Self.buttonH))
            apply.frame = side(CGRect(x: b.maxX - w, y: y, width: w, height: Self.buttonH))
            return
        }
        if railed { return label.frame = b }
        guard shows != .alone else { return edit.frame = bounds }
        edit.frame = side(buttonFrame(in: bounds.size))
        let row = side(edit.frame), uw = width(of: undo)
        undo.frame = side(CGRect(x: row.minX - Self.apart - uw, y: row.minY, width: uw, height: row.height))
        cancel.frame = side(CGRect(x: Self.edge, y: row.minY, width: width(of: cancel), height: row.height))
        if !title.isHidden {
            title.textAlignment = lefty ? .left : .right       // by what turns
            title.frame = side(CGRect(x: b.minX, y: row.minY, width: row.minX - 8 - b.minX, height: row.height))
        }
        if bare {
            let m = side(CGRect(x: Self.edge, y: 0, width: Self.mark, height: bounds.height))
            return check.frame = m
        }
        // the words: over the buttons, or beside them
        let over = stacked(bounds.width)
        let lead = check.isHidden ? 0 : Self.mark
        let end = over ? b.maxX : (undo.isHidden ? row.minX : row.minX - Self.apart - uw) - Self.between
        let h = over ? row.minY - Self.above : bounds.height
        // what's read runs from the left for either hand; left-handed the buttons are before it, so the words start past them
        let x = lefty && !over ? bounds.width - end : b.minX
        check.frame = CGRect(x: x - 2, y: (over ? Self.above / 2 : 0) + h / 2 - 12, width: 22, height: 24)
        label.frame = CGRect(x: x + lead, y: over ? Self.above / 2 : 0, width: end - b.minX - lead, height: h)
    }

    /// Mirrored where the thumb is at the left: the button is by it.
    private func side(_ r: CGRect) -> CGRect { lefty ? CGRect(x: bounds.width - r.maxX, y: r.minY, width: r.width, height: r.height) : r }

    /// The Edit button in a card this size: one place in every state, measured from the corner by the thumb. By itself it's all there is.
    private func buttonFrame(in s: CGSize) -> CGRect {
        CGRect(x: s.width - Self.edge - edit.width, y: s.height - Self.edge - edit.height, width: edit.width, height: edit.height)
    }

    var moreBelow: Float { more.opacity }

    func scrollViewDidScroll(_ s: UIScrollView) {
        let left = textHeight - s.contentOffset.y - s.bounds.height
        more.opacity = s.isScrollEnabled ? Float(max(0, min(1, left / 20))) : 0
    }

    override func point(inside p: CGPoint, with e: UIEvent?) -> Bool { shows == .alone ? edit.point(inside: p, with: e) : super.point(inside: p, with: e) }

    /// Only its buttons take touches, and the new text where it scrolls: the pad under the rest is still the pad.
    override func hitTest(_ p: CGPoint, with e: UIEvent?) -> UIView? {
        let v = super.hitTest(p, with: e)
        return v is UIControl || (isPreview && v != nil) ? v : nil
    }
}

/// On the phone's side with the picture on, the edit's buttons are off it: Edit where Find Pointer is, and over it, where Settings is, Undo or
/// Cancel while there's one to offer (founder, 2026-12-11). The rail has no other room: its gap is the island's.
@MainActor
final class EditRail {
    let edit = EditButton()
    let other = RailButton()
    private(set) var on = false
    private(set) var offers: RemoteBlurtCommand?
    var onAnswer: ((RemoteBlurtCommand) -> Void)?
    /// A button that has just come where another was takes no touch: that one was for the other.
    static let settles = 0.5

    init() {
        for b in [edit, other] as [UIControl] { b.isHidden = true }
        other.addAction(UIAction { [weak self] _ in
            guard let self, let c = offers else { return }
            Haptics.tick()
            onAnswer?(c)
        }, for: .touchUpInside)
    }

    /// Returns whether Find Pointer's and Settings' places are taken.
    func show(_ s: EditCard.Shows, rail: Bool, find: UIView, settings: UIView) -> (find: Bool, settings: Bool) {
        let now: Bool, offer: RemoteBlurtCommand?, idle: Bool
        switch s {
        case .none, .preview: (now, offer, idle) = (false, nil, false)
        case .alone, .typed, .line: (now, offer, idle) = (rail, nil, false)
        case .listening: (now, offer, idle) = (rail, .dictationCancel, false)
        // Cancel stays till the answer is here, when Undo takes its place: Settings would only flash between them
        case .working: (now, offer, idle) = (rail, .dictationCancel, true)
        case .applied: (now, offer, idle) = (rail, .editUndo, false)
        }
        let command = now ? offer : nil
        if now != on { settle([edit, find]) }
        if command != offers { settle([other, settings]) }
        on = now
        offers = command
        edit.isHidden = !now
        other.isHidden = command == nil
        if let command { other.title = command == .editUndo ? String(localized: "Undo") : String(localized: "Cancel") }
        other.isEnabled = !idle
        edit.talk = find.bounds.size
        edit.frame = find.frame
        other.frame = settings.frame
        edit.refresh()
        return (now, command != nil)
    }

    private func settle(_ views: [UIView]) {
        for v in views { v.isUserInteractionEnabled = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settles) { for v in views { v.isUserInteractionEnabled = true } }
    }
}

/// A word in the rail, as small as it takes to fit.
final class RailButton: UIControl {
    private let cap = KeyCapView(), label = UILabel()
    var title = "" { didSet { if title != oldValue { label.text = title; accessibilityLabel = title } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        label.baselineAdjustment = .alignCenters
        cap.radius = nil
        addSubview(cap)
        cap.face.addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
        paint()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func paint() {
        cap.show(.plain, pressed: isHighlighted)
        label.textColor = isEnabled ? KeyTone.plain.paint.ink : Theme.faint
    }
    override var isHighlighted: Bool { didSet { paint() } }
    override var isEnabled: Bool { didSet { paint(); accessibilityTraits = isEnabled ? .button : [.button, .notEnabled] } }

    override func layoutSubviews() {
        super.layoutSubviews()
        cap.frame = bounds
        cap.layoutIfNeeded()
        label.frame = cap.face.bounds.insetBy(dx: 4, dy: 0)
    }
}

/// Edit as a button: the same key as the picker's, down and up both told. While it listens it says what pressing it does, Done: “Listening” left
/// people unsure (docs/design/voice-edit.md). Never bigger than the talk key, which starts everything (founder, 2026-12-10: it was 112 pt to Talk's 72).
final class EditButton: UIControl {
    private let cap = KeyCapView(), icon = UIImageView(), label = UILabel(), levelLayer = LevelLayer()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var down = false
    /// see-through over the picture: darker, or a white page washes the word out
    var over = false { didSet { if over != oldValue { refresh() } } }
    private static var name: String { String(localized: "edit.key", defaultValue: "Edit") }
    private static var done: String { String(localized: "Done") }

    override init(frame: CGRect) {
        super.init(frame: frame)
        cap.radius = nil
        addSubview(cap)
        cap.face.layer.addSublayer(levelLayer)
        icon.image = KeyMarks.image("edit")
        icon.contentMode = .scaleAspectFit
        label.font = font
        for v in [icon, spinner, label] as [UIView] { cap.face.addSubview(v) }
        isAccessibilityElement = true
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// the words' size, where there's the width for it
    var font = UIFont.systemFont(ofSize: 15, weight: .semibold) { didSet { if font != oldValue { fit() } } }
    /// … and as they are
    var shown: UIFont { label.font }
    static let most = CGSize(width: 72, height: 44)
    /// the talk key's size
    var talk = most { didSet { if talk != oldValue { fit() } } }
    private static let mark: CGFloat = 18, beside: CGFloat = 3

    private func wide(_ t: String) -> CGFloat { ceil((t as NSString).size(withAttributes: [.font: label.font!]).width) }
    /// the longer of its words, as shown
    var word: CGFloat { max(wide(Self.name), wide(Self.done)) }
    private var large: Bool { font.pointSize > 15 }
    /// One width for both its words, so it doesn't move under the thumb. Past the talk key's only where large text needs it for the word.
    var width: CGFloat { max(min(Self.most.width, talk.width), large ? word + 12 : 0) }
    var height: CGFloat { min(Self.most.height, talk.height) }

    /// On an iPad's computer keyboard the talk key is one of the top row's, 35 × 40 at its narrowest: the words are smaller there.
    private func fit() {
        label.font = font
        while !large, label.font.pointSize > 11, word + 8 > width { label.font = label.font.withSize(label.font.pointSize - 0.5) }
        setNeedsLayout()
    }

    /// Drawn no taller than the talk key, and still 44 pt to a thumb.
    override func point(inside p: CGPoint, with e: UIEvent?) -> Bool {
        bounds.insetBy(dx: min(0, (bounds.width - 44) / 2), dy: min(0, (bounds.height - 44) / 2)).contains(p)
    }

    func refresh() {
        let l = Link.shared, on = l.edit.step == .listening, working = l.edit.step == .working
        let off = !on && !working && !l.canPress(.edit)
        // the picker's Edit key: Blurt's own, and mint and down while it listens, as the talk key
        let tone: KeyTone = on ? .mint : off || over ? .plain : .blurt
        cap.show(tone, pressed: down && !on, held: on)
        label.text = on ? Self.done : Self.name
        label.isHidden = working
        label.textColor = off ? Theme.faint : tone.paint.ink
        icon.tintColor = label.textColor
        spinner.color = label.textColor
        if working { spinner.startAnimating() } else { spinner.stopAnimating() }
        accessibilityLabel = working ? EditCard.working : label.text
        accessibilityValue = on ? String(localized: "Listening") : nil
        accessibilityHint = on || working ? nil : EditCard.hint
        accessibilityTraits = off || working ? [.button, .notEnabled] : .button
        if !on { levelLayer.show(0, in: cap.face.bounds) }
        setNeedsLayout()
    }

    func level(_ l: Float) { if Link.shared.edit.step == .listening { levelLayer.show(l, in: cap.face.bounds) } }

    override func layoutSubviews() {
        super.layoutSubviews()
        cap.frame = bounds
        cap.layoutIfNeeded()
        let h = cap.face.bounds.height
        let w = wide(label.text ?? ""), marked = w + Self.mark + Self.beside
        // the mark goes before the word is cut
        icon.isHidden = spinner.isAnimating || label.text != Self.name || marked + 16 > bounds.width
        let x = (bounds.width - (icon.isHidden ? w : marked)) / 2
        icon.frame = CGRect(x: x, y: 0, width: Self.mark, height: h)
        spinner.center = CGPoint(x: bounds.midX, y: h / 2)
        label.frame = CGRect(x: bounds.width - x - w, y: 0, width: w, height: h)
    }

    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) {
        down = VoicePress.down(.edit)
        refresh()
    }
    private func up() {
        guard down else { return }
        down = false
        VoicePress.up(.edit)
        refresh()
    }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { up() }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { up() }
    override func didMoveToWindow() { super.didMoveToWindow(); if window == nil { up() } }
}
