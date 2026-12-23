// The talk key is the Mac's dictation key, in the corner by the thumb. It behaves as the key does there: tap to start and tap
// to stop, hold to talk, double tap to send. Mint while it listens, the only mint on the screen.
import BlurtRemoteKit
import UIKit

final class TalkBar: UIView {
    private let fillLayer = CALayer()
    private let levelLayer = LevelLayer()
    private let icon = UIImageView()
    private let label = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var phase = RemoteDictationPhase.idle
    private var down = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.talkRest
        layer.cornerRadius = Theme.keyRadius
        layer.cornerCurve = .continuous
        clipsToBounds = true
        fillLayer.backgroundColor = Theme.mint.cgColor
        fillLayer.opacity = 0
        layer.addSublayer(fillLayer)
        layer.addSublayer(levelLayer)
        icon.image = UIImage(systemName: "mic.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular))
        icon.contentMode = .center
        icon.tintColor = Theme.mint
        label.font = .systemFont(ofSize: 10, weight: .medium)
        label.textAlignment = .center
        label.textColor = Theme.mark
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        spinner.color = Theme.mark
        spinner.hidesWhenStopped = true
        for v in [icon, label, spinner] as [UIView] { addSubview(v) }
        isAccessibilityElement = true
        accessibilityTraits = .button
        show(.idle)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        fillLayer.frame = bounds
        let h = bounds.height
        // the mic and its word together in the middle, as on the keys beside it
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
        let on = p == .listening
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        fillLayer.opacity = on ? 1 : 0
        CATransaction.commit()
        icon.tintColor = on ? Theme.onMint : Theme.mint
        if !on { levelLayer.frame = .zero }
        label.textColor = on ? Theme.onMint : p == .unavailable ? Theme.faint : Theme.mark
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

    /// The level moves the fill a little, so a glance says the mic hears you.
    func level(_ l: Float) {
        guard phase == .listening else { return }
        levelLayer.show(l, in: bounds)
    }

    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) {
        if phase != .listening { backgroundColor = Theme.slabPressed }
        down = VoicePress.down(.talk)
        if !down { backgroundColor = Theme.talkRest }
    }

    private func up() {
        guard down else { return }
        down = false
        backgroundColor = Theme.talkRest
        VoicePress.up(.talk)
    }

    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { up() }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { up() }
}
