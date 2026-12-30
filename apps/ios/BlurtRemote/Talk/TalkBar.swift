// The talk key is the Mac's dictation key, in the corner by the thumb. It behaves as the key does there: tap to start and tap
// to stop, hold to talk, double tap to send. The one key with a colour at rest (KeyCap): mint, as the dictation key is on the computer. While it
// listens it stays down, and the voice's level moves in it.
import BlurtRemoteKit
import UIKit

final class TalkBar: UIView {
    private let cap = KeyCapView()
    private let levelLayer = LevelLayer()
    private let icon = UIImageView()
    private let label = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var phase = RemoteDictationPhase.idle
    private var down = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(cap)
        cap.face.layer.addSublayer(levelLayer)
        icon.image = UIImage(systemName: "mic.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular))
        icon.contentMode = .center
        label.font = .systemFont(ofSize: 10, weight: .medium)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        spinner.hidesWhenStopped = true
        for v in [icon, label, spinner] as [UIView] { cap.face.addSubview(v) }
        isAccessibilityElement = true
        accessibilityTraits = .button
        show(.idle)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        cap.frame = bounds
        cap.layoutIfNeeded()
        let h = cap.face.bounds.height
        // the mic and its word together in the middle of the face, as on the keys beside it
        let top = (h - 37) / 2
        icon.frame = CGRect(x: 0, y: top, width: bounds.width, height: 24)
        spinner.center = icon.center
        label.frame = CGRect(x: 2, y: top + 24, width: bounds.width - 4, height: 13)
    }

    /// `edit`: where a voice edit is. What listens then isn't this key's take, and there's no second one to start beside it; while the edit
    /// is being made this key is free again
    func show(_ d: RemoteDictationPhase, edit: EditTake.Step = .idle) {
        let p = edit == .listening || (edit == .working && d != .listening) ? .idle : d
        phase = p
        isUserInteractionEnabled = edit != .listening
        accessibilityTraits = edit == .listening ? [.button, .notEnabled] : .button
        paint()
        if p != .listening { levelLayer.frame = .zero }
        icon.isHidden = p == .transcribing || p == .polishing
        if p == .transcribing || p == .polishing { spinner.startAnimating() } else { spinner.stopAnimating() }
        label.text = switch p {
        case .listening: String(localized: "Listening")
        case .transcribing, .polishing: String(localized: "Writing")
        case .unavailable: String(localized: "Off")
        case .idle: String(localized: "Talk")
        }
        accessibilityLabel = label.text
        setNeedsLayout()
    }

    /// Off on the computer, it's a key like any other: mint would say it can be pressed.
    private func paint() {
        let on = phase == .listening, off = phase == .unavailable, tone = off ? KeyTone.plain : .mint
        cap.show(tone, pressed: down && !on, held: on)
        icon.tintColor = off ? tone.paint.small : tone.paint.ink
        label.textColor = icon.tintColor
        spinner.color = icon.tintColor
    }

    /// The level moves the fill a little, so a glance says the mic hears you.
    func level(_ l: Float) {
        guard phase == .listening else { return }
        levelLayer.show(l, in: cap.face.bounds)
    }

    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) {
        // down at once: opening the microphone takes a moment
        down = true
        paint()
        down = VoicePress.down(.talk)
        if !down { paint() }
    }

    private func up() {
        guard down else { return }
        down = false
        paint()
        VoicePress.up(.talk)
    }

    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { up() }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { up() }
}
