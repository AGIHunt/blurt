// A key that listens, pressed: the talk key or Edit. The microphone's side of it is the same for both (docs/design/remote.md §Dictation,
// docs/design/voice-edit.md): opened on the way down so nothing said first is lost, and after a short tap kept open until the computer says the take
// is over (MicStream).
import BlurtRemoteKit
import UIKit

enum VoicePress {
    /// the microphone is off for this app, and that isn't something to fail at silently while looking at another screen
    static var onMicDenied: (() -> Void)?

    /// False: the press came to nothing, and there's no letting go to tell of.
    static func down(_ k: VoiceKey) -> Bool {
        guard Link.shared.canPress(k) else { return false }
        Haptics.grab()
        // the system's question takes the touch away: the first press asks, the next one talks
        if Prefs.shared.micOnPhone {
            // the public relay with a computer that can't hear Opus: no microphone on this path, and why
            if Link.shared.state == .connected, let why = Link.shared.voiceOffWords {
                Link.shared.notice = why
                return false
            }
            switch MicStream.shared.access {
            case .undetermined:
                MicStream.shared.ask()
                return false
            case .granted:
                if !MicStream.shared.start() {
                    Link.shared.send(.hud(String(localized: "iPhone microphone unavailable")))
                    return false
                }
            default:
                onMicDenied?()
                return false
            }
        }
        Link.shared.press(k, down: true)
        return true
    }

    static func up(_ k: VoiceKey) {
        Haptics.release()
        Link.shared.press(k, down: false)
        MicStream.shared.released()
    }
}

/// The light that moves with the voice, from the middle outward, like a level: a glance says the mic hears you.
final class LevelLayer: CAGradientLayer {
    override init() {
        super.init()
        colors = [UIColor(white: 1, alpha: 0).cgColor, UIColor(white: 1, alpha: 0.45).cgColor, UIColor(white: 1, alpha: 0).cgColor]
        startPoint = CGPoint(x: 0, y: 0.5)
        endPoint = CGPoint(x: 1, y: 0.5)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// 0…1 of the key it's in; 0 puts it out
    func show(_ l: Float, in b: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let w = b.width * CGFloat(max(0, min(1, l)))
        frame = CGRect(x: (b.width - w) / 2, y: 0, width: w, height: b.height)
        CATransaction.commit()
    }
}
