// The one screen. UIKit, not SwiftUI, for exact geometry and touches that never wait for anything; the sheets around it are
// SwiftUI.
import BlurtRemoteKit
import Combine
import SwiftUI
import UIKit

final class PadWindow: UIWindow {
    private var lastOther = 0.0

    override func sendEvent(_ e: UIEvent) {
        super.sendEvent(e)
        guard let c = rootViewController as? PadViewController else { return }
        // a mouse, a trackpad or a keyboard on the iPad is use too, though no finger is down
        if e.type != .touches {
            let now = CACurrentMediaTime()
            guard e.type == .hover || e.type == .scroll || e.type == .presses, now - lastOther > 1 else { return }
            lastOther = now
            return c.touched()
        }
        c.touching = e.allTouches?.contains { $0.phase != .ended && $0.phase != .cancelled } ?? false
    }
}

final class PadViewController: UIViewController {
    private let pad = TrackpadView()
    /// big screens: the trackpad between the thumbs, under the keys' halves
    private let thumbPad = TrackpadView()
    /// the fold and the cameras, as UIKit reports them (iOS 27.1)
    private var surround = PadSurround.none
    /// the stage's size in pixels the stream was last told about
    private var askedPixels: CGSize?
    /// the stage and the thumb pad's outline, when they're one glass
    private let glassOutline = CAShapeLayer()
    #if DEBUG
    private var lastRoom = ""
    /// Pretend: a made-up desktop where the picture would be
    private let standIn = CALayer()
    #endif
    private let talk = TalkBar()
    private let list = KeyList()
    private var dockCells = (0..<Deck.dockCount).map { _ in KeyCell() }
    private let arrowCell = KeyCell()
    /// landscape: with the keys away there's still a picture to leave
    private let appsCell = KeyCell()
    private var allCells: [KeyCell] { dockCells + [arrowCell, appsCell] + list.cells + quickCells }
    private let strip = PageStrip()
    /// the computer keyboard, which keyboard it is, and on a big screen the shortcuts over it
    private let board = FullBoard()
    private let keyboardSwitch = KeyboardSwitch()
    private var quickCells = (0..<6).map { _ in KeyCell() }
    private var boardOpen = false
    private var boardNow: Bool { boardOpen && keyboardHeight == 0 && !fullNow }
    private let chips = UIStackView()
    private let keyboardButton = UIButton(type: .system)
    private let settingsButton = UIButton(type: .system)
    private let header = UILabel()
    /// the picture on and off, and with several displays, which one (DisplaySwitch.swift)
    private let screenButton = ScreenButton()
    private let findButton = UIButton(type: .system)
    /// files and the clipboard, both ways: the Transfer sheet (Files/TransferSheet.swift)
    private let transferButton = UIButton(type: .system)
    private weak var transferSheet: UIViewController?
    /// what Get Copied Items came to, with the sheet away
    private let toast = TransferToast()
    /// the mobile-data question on screen, closed if what it asks about goes
    private weak var mobileAlert: UIAlertController?
    private let drawerButton = UIButton(type: .system)
    /// landscape: the keys are out. Out for the trackpad, put away when there's a picture to see
    private var drawerOpen = true
    /// the pad has the Mac's shape and shows its screen
    private var showing = false
    /// where one finger scrolls, on the stage and on the pad between the thumbs; lit while it does
    private let edgeMark = EdgeMark()
    private let thumbEdgeMark = EdgeMark()
    /// the first time the picture comes on: two fingers scroll, and the zoom key with a pinch zooms the computer
    private let tip = UILabel()
    private let tipBack = UIView()
    /// full screen: the one way back, in words
    private let exitFull = UIButton(type: .system)
    /// not with the keyboard up, nor half folded: nothing goes across a fold in use
    private var fullNow: Bool { showing && Prefs.shared.fullScreen && keyboardHeight == 0 && !surround.foldActive }
    private let liveText = UILabel()
    /// over the picture, the words need something behind them
    private let liveBack = UIView()
    /// voice edit's words, in the live words' place (Talk/EditCard.swift)
    private let editCard = EditCard()
    /// … and its buttons off the picture, on the phone's side
    private let editRail = EditRail()
    /// what the pad says when the connection isn't simply there (StatusCard.swift)
    private let card = StatusCard()
    private var follower = StatusFollower()
    /// the empty pad, the first times: what it is and where the picture is. Gone once the pad is touched, for good once the picture's been on
    private let emptyHint = UILabel()
    private var padTouched = false
    private let dim = UIView()
    private let field = TypeField(frame: .zero, textContainer: nil)
    private let modRow = ModifierRow()

    private var deck = Deck.load(for: Link.shared.host)
    /// a finger is down anywhere: PadWindow says so
    var touching = false {
        didSet {
            guard touching != oldValue else { return }
            setNeedsUpdateOfSupportedInterfaceOrientations()
            if touching { touched() }
        }
    }
    private var keyboardHeight: CGFloat = 0
    private var turn = Prefs.shared.turn
    /// the key a cycle is running on, while it runs
    private weak var cycleKey: KeyCell?
    private var idle: Timer?
    private var pace: Timer?
    private var bag = Set<AnyCancellable>()
    private var layout: PadLayout?

    /// long enough that it never happens in use: this only protects a phone left on the desk
    private static let idleDim = 300.0
    private static let idlePace = 45.0

    override var prefersStatusBarHidden: Bool { true }
    /// iOS's own three-finger undo and copy gestures would take the touches from the pad
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }
    /// The sides, where the thumbs work; home and the notifications are one swipe away, people leave and come back all day (2026-11-26).
    /// Full screen, the computer's own bars are at every edge
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { showing && Prefs.shared.fullScreen ? .all : [.left, .right] }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        let allowed = Prefs.shared.turn.mask
        // leaning back mustn't rotate the screen under a thumb. Otherwise every way Info.plist allows (an iPad: all four)
        guard touching, let o = view.window?.windowScene?.interfaceOrientation else { return allowed }
        let now: UIInterfaceOrientationMask = switch o {
        case .portraitUpsideDown: .portraitUpsideDown
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        default: .portrait
        }
        return allowed.contains(now) ? now : allowed
    }

    /// The way the screen is to be turned changed (Settings, the screen button's map). An app that only does one way is turned that way
    /// whatever the phone's own rotation lock says, so that's all it takes; back to Auto, it goes the way the phone is held.
    private func turned() {
        let t = Prefs.shared.turn
        guard t != turn else { return }
        turn = t
        setNeedsUpdateOfSupportedInterfaceOrientations()
        presentedViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        guard t.applies, let s = view.window?.windowScene else { return }
        let to: UIInterfaceOrientationMask = switch (t, UIDevice.current.orientation) {
        case (.auto, .landscapeLeft): .landscapeRight      // the device's left is the interface's right
        case (.auto, .landscapeRight): .landscapeLeft
        case (.auto, _): .portrait
        default: t.mask
        }
        s.requestGeometryUpdate(.iOS(interfaceOrientations: to))
    }

    // MARK: a keyboard on the iPad

    override var canBecomeFirstResponder: Bool { true }

    private lazy var claimedKeys = HardwareKeys.commands(action: #selector(claimedKey(_:)))
    /// not while the system keyboard's field is typing: its arrows and Tab are its own
    override var keyCommands: [UIKeyCommand]? { field.isFirstResponder || presentedViewController != nil ? nil : claimedKeys }
    @objc private func claimedKey(_ c: UIKeyCommand) {
        touched()
        HardwareKeys.shared.command(c)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with e: UIPressesEvent?) {
        // what the system keyboard's field didn't take (a lone ⌘, say) mustn't be held on the computer while it types
        guard !field.isFirstResponder else { return super.pressesBegan(presses, with: e) }
        let rest = presses.filter { !HardwareKeys.shared.began($0) }
        if rest.count < presses.count { touched() }
        if !rest.isEmpty { super.pressesBegan(rest, with: e) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with e: UIPressesEvent?) {
        let rest = presses.filter { !HardwareKeys.shared.ended($0) }
        if !rest.isEmpty { super.pressesEnded(rest, with: e) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with e: UIPressesEvent?) {
        let rest = presses.filter { !HardwareKeys.shared.ended($0) }
        if !rest.isEmpty { super.pressesCancelled(rest, with: e) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.isMultipleTouchEnabled = true

        glassOutline.fillColor = nil
        glassOutline.strokeColor = Theme.hairline.cgColor
        glassOutline.lineWidth = 1
        glassOutline.isHidden = true
        view.addSubview(pad)
        view.addSubview(thumbPad)
        view.layer.addSublayer(glassOutline)
        thumbPad.isStage = false
        thumbPad.isHidden = true
        thumbPad.accessibilityLabel = String(localized: "Trackpad")
        thumbPad.stageMiddle = { [weak self] in
            guard let b = self?.pad.bounds else { return .zero }
            return CGPoint(x: b.midX, y: b.midY)
        }
        pad.layer.insertSublayer(ScreenStream.shared.stage, at: 0)
        #if DEBUG
        standIn.contentsGravity = .resize
        standIn.isHidden = true
        pad.layer.insertSublayer(standIn, at: 1)
        #endif
        for v in [header, liveBack, liveText, emptyHint, edgeMark, tipBack, card] as [UIView] { pad.addSubview(v) }
        tipBack.addSubview(tip)
        tipBack.backgroundColor = UIColor(white: 0, alpha: 0.72)
        tipBack.layer.cornerRadius = 12
        tipBack.layer.cornerCurve = .continuous
        tipBack.isUserInteractionEnabled = false
        tipBack.alpha = 0
        tip.font = .systemFont(ofSize: 14, weight: .medium)
        tip.textColor = .white
        tip.textAlignment = .center
        tip.numberOfLines = 0
        liveBack.backgroundColor = UIColor(white: 0, alpha: 0.72)
        liveBack.layer.cornerRadius = 12
        liveBack.layer.cornerCurve = .continuous
        liveBack.isUserInteractionEnabled = false
        thumbPad.addSubview(thumbEdgeMark)
        screenButton.layer.cornerRadius = Theme.keyRadius
        screenButton.onToggle = { [weak self] in self?.toggleScreen() }
        screenButton.onPick = { [weak self] c in self?.pickDisplay(c) }
        screenButton.mapPlace = { [weak self] size in self?.placeMap(size) }
        screenButton.fullScreen = Prefs.shared.fullScreen
        var exit = UIButton.Configuration.filled()
        exit.title = String(localized: "Exit Full Screen")
        exit.image = UIImage(systemName: "arrow.down.right.and.arrow.up.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        exit.imagePadding = 6
        exit.cornerStyle = .capsule
        exit.baseBackgroundColor = UIColor(white: 0, alpha: 0.62)
        exit.baseForegroundColor = .white
        exit.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
        exit.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
            var a = a
            a.font = .systemFont(ofSize: 14, weight: .medium)
            return a
        }
        exitFull.configuration = exit
        exitFull.isHidden = true
        exitFull.addAction(UIAction { [weak self] _ in self?.setFullScreen(false) }, for: .touchUpInside)
        view.addSubview(exitFull)
        drawerButton.setImage(UIImage(systemName: "square.grid.3x3", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)), for: .normal)
        drawerButton.tintColor = Theme.mark
        drawerButton.backgroundColor = Theme.slab
        drawerButton.layer.cornerRadius = Theme.keyRadius
        drawerButton.isHidden = true
        drawerButton.accessibilityLabel = String(localized: "Keys")
        drawerButton.addAction(UIAction { [weak self] _ in self?.toggleDrawer() }, for: .touchUpInside)
        header.font = .systemFont(ofSize: 12, weight: .medium)
        header.textColor = Theme.faint
        liveText.font = .systemFont(ofSize: 15, weight: .regular)
        liveText.textColor = Theme.mark
        liveText.numberOfLines = 3
        liveText.lineBreakMode = .byWordWrapping
        liveText.isUserInteractionEnabled = false
        card.onAction = { [weak self] in self?.cardAction(second: false) }
        card.onSecond = { [weak self] in self?.cardAction(second: true) }
        emptyHint.textAlignment = .center
        emptyHint.numberOfLines = 0
        emptyHint.isUserInteractionEnabled = false
        emptyHint.attributedText = Self.emptyHintText()
        emptyHint.isHidden = true

        view.addSubview(list)
        list.onCycle = { [weak self] on, c in self?.cycling(on, by: c) }
        list.onEdit = { [weak self] in self?.showEditor() }
        list.onSection = { [weak self] i in self?.strip.select(i) }
        for c in dockCells {
            view.addSubview(c)
            c.onCycle = { [weak self, weak c] on in self?.cycling(on, by: c) }
        }
        arrowCell.slot = KeySlot(.arrows, hint: String(localized: "Arrows"))
        view.addSubview(arrowCell)
        appsCell.slot = Deck.appsKey(for: Link.shared.host)
        appsCell.onCycle = { [weak self] on in self?.cycling(on, by: self?.appsCell) }
        view.addSubview(appsCell)
        view.addSubview(talk)
        view.addSubview(drawerButton)
        view.addSubview(screenButton)
        strip.onSelect = { [weak self] i in self?.tab(i) }
        view.addSubview(strip)
        view.addSubview(board)
        board.isHidden = true
        board.onKey = { [weak self] in self?.touched() }
        view.addSubview(keyboardSwitch)
        keyboardSwitch.isHidden = true
        keyboardSwitch.onPick = { [weak self] k in self?.keyboard(k) }
        for c in quickCells {
            view.addSubview(c)
            c.isHidden = true
            c.onCycle = { [weak self, weak c] on in self?.cycling(on, by: c) }
        }
        showQuick()
        chips.axis = .horizontal
        chips.distribution = .fillEqually
        chips.spacing = 6
        chips.isHidden = true
        view.addSubview(chips)
        chip(String(localized: "Cancel")) { Link.shared.answer(.dictationCancel) }
        chip(String(localized: "Structured")) { Link.shared.send(.blurt(.dictationStructured)) }
        chip(String(localized: "Translate")) { Link.shared.send(.blurt(.dictationTranslate)) }

        for (b, s) in [(keyboardButton, "keyboard"), (settingsButton, "slider.horizontal.3"), (findButton, "scope"), (transferButton, "arrow.up.arrow.down")] {
            // the two arrows are drawn edge to edge: smaller, a touch heavier, they sit in the row like the other icons (founder, 2026-11-26)
            let transfer = b === transferButton
            b.setImage(UIImage(systemName: s, withConfiguration: UIImage.SymbolConfiguration(pointSize: transfer ? 13 : 17, weight: transfer ? .medium : .regular)), for: .normal)
            b.tintColor = Theme.caption
            view.addSubview(b)
        }
        keyboardButton.accessibilityLabel = String(localized: "Keyboard")
        settingsButton.accessibilityLabel = String(localized: "Settings")
        findButton.accessibilityLabel = String(localized: "Find Pointer")
        transferButton.accessibilityLabel = String(localized: "Transfer")
        transferButton.addAction(UIAction { [weak self] _ in Haptics.tick(); self?.showTransfer() }, for: .touchUpInside)
        view.addSubview(editCard)
        editCard.onAnswer = { Link.shared.answer($0) }
        for b in [editRail.edit, editRail.other] as [UIView] { view.addSubview(b) }
        editRail.onAnswer = { Link.shared.answer($0) }
        view.addSubview(toast)
        toast.onPhotos = { [weak self] in self?.saveCopiedImage() }
        findButton.addAction(UIAction { _ in Haptics.tick(); Link.shared.send(.system(.findCursor)) }, for: .touchUpInside)
        keyboardButton.addAction(UIAction { [weak self] _ in self?.toggleKeyboard() }, for: .touchUpInside)
        settingsButton.addAction(UIAction { [weak self] _ in self?.showSettings() }, for: .touchUpInside)

        view.addSubview(field)
        field.frame = CGRect(x: -10, y: -10, width: 1, height: 1)
        modRow.order = { [weak self] in self?.deck.dock.compactMap { if case let .sticky(m) = $0.action { m } else { nil } } ?? [] }
        field.inputAccessoryView = modRow
        modRow.refresh()        // made before the computer in hand was known
        field.onSent = { [weak self] _ in self?.touched() }      // the keyboard's touches don't come through the window
        modRow.onClose = { [weak self] in self?.field.resignFirstResponder() }
        modRow.onComputer = { [weak self] in self?.keyboard(.computer) }

        dim.backgroundColor = .black
        dim.alpha = 0
        dim.isUserInteractionEnabled = false
        view.addSubview(dim)

        for p in [pad, thumbPad] {
            p.onViewEnd = { [weak self] in self?.viewSettled() }
            p.onHaptic = { h in
                switch h {
                case .tap: Haptics.tick()
                case .grab: Haptics.grab()
                case .release: Haptics.release()
                case .step: Haptics.step()
                }
            }
            p.onClick = { Sticky.shared.used() }
            // ⌘ on a Mac, Ctrl elsewhere, from the keys here or a keyboard on the iPad
            p.engine.computerZoomHeld = {
                let k: RemoteModifiers = Link.shared.host == .mac ? .command : .control
                return Sticky.shared.held.union(HardwareKeys.shared.sent).isSuperset(of: k)
            }
        }
        pad.onEdgeScroll = { [weak self] on in self?.edgeMark.lit = on }
        thumbPad.onEdgeScroll = { [weak self] on in self?.thumbEdgeMark.lit = on }
        pad.onTouch = { [weak self] in
            guard let self, !self.padTouched else { return }
            self.padTouched = true
            UIView.animate(withDuration: 0.3) { self.emptyHint.alpha = 0 } completion: { _ in self.status() }
        }
        Surroundings.watchHinge(view) { [weak self] in self?.view.setNeedsLayout() }
        VoicePress.onMicDenied = { [weak self] in self?.micDenied() }
        Sticky.shared.onChange = { [weak self] in
            self?.allCells.forEach { $0.refresh() }
            self?.modRow.refresh()
            self?.board.refresh()
            self?.keyboardSwitch.refresh()
        }
        applyPrefs()
        showDeck()
        observe()
        Haptics.prepare()
        NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] n in
            self?.keyboardChanged(n)
        }
        NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.becomeFirstResponder() }      // a keyboard on the iPad is the computer's again
            self?.keyboardHeight = 0
            self?.view.setNeedsLayout()
            UIView.animate(withDuration: 0.25) { self?.view.layoutIfNeeded() }
        }
        // turned end over end the size stays the same, but the Dynamic Island has changed sides
        NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.view.setNeedsLayout() }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.pad.letGo()
            self?.thumbPad.letGo()
            HardwareKeys.shared.letGo()
            self?.board.letGo()
            Sticky.shared.letGo()
            Sticky.shared.clear()
        }
        // left and come back to, the connection starts again: that's not a drop to tell the thumb about
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.follower = StatusFollower()
        }
        // the card's words follow the system's text size
        NotificationCenter.default.addObserver(forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.view.setNeedsLayout()
        }
        touched()
        #if DEBUG
        if Pretend.screen { setShowing(true) }
        if Pretend.board { boardOpen = true }
        DisplayTest.pad = self
        #endif
    }

    #if DEBUG
    /// DisplayTest: what a finger would do
    func testShowing(_ on: Bool) { setShowing(on) }
    func testMap(steps: Int?) { screenButton.pretendMap(steps: steps) }
    func testCloseMap(commit: Bool = false) { screenButton.pretendLift(commit: commit) }
    #endif

    private func chip(_ title: String, _ act: @escaping () -> Void) {
        var c = UIButton.Configuration.filled()
        c.title = title
        c.baseBackgroundColor = UIColor(white: 0, alpha: 0.72)
        c.baseForegroundColor = Theme.mint
        c.cornerStyle = .capsule
        c.contentInsets = .zero
        c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
            var a = a
            a.font = .systemFont(ofSize: 13, weight: .medium)
            return a
        }
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in Haptics.tick(); act() })
        chips.addArrangedSubview(b)
    }

    private func applyPrefs() {
        let p = Prefs.shared
        for t in [pad, thumbPad] {
            // closer in, the same stroke crosses less of the Mac's screen
            t.engine.curve = RemotePointerCurve().scaled(Float(p.pointerSpeed) / max(1, Float(ScreenStream.shared.port.zoom).squareRoot()))
            t.engine.scrollGain = 2.4 * CGFloat(p.scrollSpeed)
            t.showing = showing
        }
        pad.engine.touchMode = showing && p.tapWhereTouched
        thumbPad.engine.touchMode = false     // between the thumbs it's always a trackpad: the picture is out of reach
        view.setNeedsLayout()
    }

    private func observe() {
        let l = Link.shared
        l.onBack = { [weak self] in self?.showWanted() }
        // with a picture there to try it on: one that came on by itself and couldn't be had has no tip
        ScreenStream.shared.onFirstPicture = { [weak self] in
            guard let self, self.showing else { return }
            self.screenAsked = true     // it has been seen: if it stops, that's said
            self.tipOnce()
        }
        Publishers.CombineLatest3(l.$state, l.$current, l.$canControl).receive(on: RunLoop.main)
            .sink { [weak self] _, _, _ in DispatchQueue.main.async { self?.status() } }.store(in: &bag)
        // the picture comes on with the computer, from the first time, until the user turns it off
        l.$state.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] s in
            guard let self, s == .connected else { return }
            self.askUnsent()
            DispatchQueue.main.async { self.showWanted() }
        }.store(in: &bag)
        Publishers.CombineLatest(l.$macs, l.$current).receive(on: RunLoop.main).sink { [weak self] macs, current in
            self?.macMenu(macs, current)
        }.store(in: &bag)
        // another kind of computer: its own keys, named its way
        l.$host.removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] h in
            guard let self else { return }
            self.deck = Deck.load(for: h)
            self.appsCell.slot = Deck.appsKey(for: h)
            self.showQuick()
            self.showDeck()
            self.allCells.forEach { $0.refresh() }
            self.modRow.refresh()
        }.store(in: &bag)
        // the picture was of the Mac just left
        l.$current.map { $0?.deviceID }.removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.setShowing(false) }.store(in: &bag)
        Publishers.CombineLatest4(l.$waitingForMac, l.$digitsConfirmed, l.$pairFailed, l.$away).receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.status() }
        }.store(in: &bag)
        Publishers.CombineLatest4(l.$hostLocked, l.$meeting, l.$offline, l.$localDenied).receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.status() }
        }.store(in: &bag)
        l.$presence.receive(on: RunLoop.main).sink { [weak self] _ in DispatchQueue.main.async { self?.status() } }.store(in: &bag)
        Publishers.CombineLatest(l.$route, l.$displayAspect).receive(on: RunLoop.main).sink { [weak self] _, _ in
            DispatchQueue.main.async { self?.status() }
        }.store(in: &bag)
        l.$notice.compactMap { $0 }.receive(on: RunLoop.main).sink { [weak self] t in
            Link.shared.notice = nil
            let a = UIAlertController(title: Link.shared.current?.name, message: t, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            self?.present(a, animated: true)
        }.store(in: &bag)
        l.$screenError.receive(on: RunLoop.main).sink { [weak self] e in
            guard let self else { return }
            // gone (the busy picture came): the card goes with it
            guard let e else { return self.status() }
            // the public relay's picture is full: it stays on, and comes by itself once there's room
            if e == RemotePublicRelay.busy { return self.status() }
            // the computer doesn't show its screen: don't ask again by itself next time
            if e == "off" || e == "permission" {
                // one that came on by itself and was refused says nothing about the other computers
                if self.screenAsked { Prefs.shared.screenWanted = false } else if let id = Link.shared.current?.id { self.noScreenThere.insert(id) }
            }
            self.setShowing(false)
            self.status()
        }.store(in: &bag)
        l.$offered.receive(on: RunLoop.main).sink { [weak self] p in
            if let p { self?.confirmPairing(p) }
        }.store(in: &bag)
        Publishers.CombineLatest(l.$dictation, l.$edit).receive(on: RunLoop.main).sink { [weak self] _, _ in
            DispatchQueue.main.async { self?.voiceChanged() }
        }.store(in: &bag)
        // a computer that can't: a deck's Edit key looks it
        l.$lacksEdit.removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.voiceChanged() }
        }.store(in: &bag)
        Publishers.CombineLatest(l.$liveFinal, l.$live).receive(on: RunLoop.main).sink { [weak self] f, p in
            guard let self else { return }
            // the newest words: three lines' worth from the end
            let room = max(40, Int(min(self.pad.bounds.width - 32, 420) / 14.5) * 3 - 2)
            let cut = max(0, f.count + p.count - room)
            let t = NSMutableAttributedString(string: cut > 0 ? "…" : "", attributes: [.foregroundColor: Theme.caption])
            t.append(NSAttributedString(string: String(f.dropFirst(cut)), attributes: [.foregroundColor: Theme.mark]))
            t.append(NSAttributedString(string: String(p.dropFirst(max(0, cut - f.count))), attributes: [.foregroundColor: Theme.caption]))
            self.liveText.attributedText = t
            self.view.setNeedsLayout()
            self.touched()
        }.store(in: &bag)
        l.$legends.receive(on: RunLoop.main).sink { [weak self] _ in DispatchQueue.main.async { self?.board.refresh() } }.store(in: &bag)
        l.$level.receive(on: RunLoop.main).sink { [weak self] v in
            self?.talk.level(v)
            self?.editCells.forEach { $0.level(v) }
            self?.editCard.edit.level(v)
            self?.editRail.edit.level(v)
        }.store(in: &bag)
        Publishers.CombineLatest3(l.$displays, l.$shownDisplay, l.$pinnedDisplay).receive(on: RunLoop.main).sink { [weak self] d, s, p in
            self?.screenButton.update(displays: d, shown: s, pinned: p)
        }.store(in: &bag)
        let tr = Transfers.shared
        tr.$said.receive(on: RunLoop.main).sink { [weak self] s in
            guard let self else { return }
            // the sheet shows it under its button
            guard let s, self.transferSheet == nil else { return }
            self.toast.show(s)
            self.view.setNeedsLayout()
        }.store(in: &bag)
        tr.$asking.receive(on: RunLoop.main).sink { [weak self] a in
            guard let self else { return }
            if let a { return self.askMobileData(a) }
            // the computer gave up on what was asked about, or the session went: the question goes too
            if let c = self.mobileAlert, c.presentingViewController != nil, !c.isBeingDismissed { c.dismiss(animated: true) }
            self.mobileAlert = nil
        }.store(in: &bag)
        // lit while something goes or waits
        tr.$rows.map { $0.contains { !$0.isOver } }.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] busy in
            self?.transferButton.tintColor = busy ? Theme.mint : Theme.caption
        }.store(in: &bag)
        Prefs.shared.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in
            DispatchQueue.main.async {
                self?.applyPrefs()
                self?.turned()
            }
        }.store(in: &bag)
    }

    private var editCells: [KeyCell] { allCells.filter(\.isEdit) }

    /// A take started or ended, or an edit has something to say: the two keys that listen, the chips over the words, the card in their place.
    private func voiceChanged() {
        let l = Link.shared
        talk.show(l.dictation, edit: l.edit.step)
        // what's said to an edit is an instruction: there's nothing to structure or translate, and its Cancel is in the card
        chips.isHidden = l.dictation != .listening || l.edit.step == .listening
        editCells.forEach { $0.refresh() }
        view.setNeedsLayout()
        status()
    }

    /// What of a voice edit is on the stage, in the words' place.
    private func editShows() -> EditCard.Shows {
        let l = Link.shared
        if l.edit.step == .listening { return .listening(final: l.liveFinal, pending: l.live) }
        // another take's words have the place
        if l.dictation == .listening { return .none }
        if l.edit.step == .working { return .working(l.liveFinal + l.live) }
        return switch l.edit.said {
        case nil: l.edit.alone ? .alone : .none
        // the picture shows the words themselves, and that they're back: the card said them again, over it (founder, 2026-12-11)
        case .typed? where showing, .undone? where showing: .alone
        case let .typed(t)?: .typed(t)
        case let .applied(n, change)?: .applied(n, change: change)
        case let .preview(t)?: .preview(t)
        case .copied?: .line(String(localized: "Can’t edit here. The edited text was copied on your computer."))
        case .undone?: .line(String(localized: "Undone"))
        case .nothing?: .line(String(localized: "Nothing changed"))
        case let .failed(why)?: .line(why ?? String(localized: "Couldn’t edit the text. Try again."))
        }
    }

    /// What the pad says, in the few states where it should say anything: which words for which state is LinkStatus.swift's, the same
    /// on Android. Connected and working it's the computer's name, small, in the corner; anything else is the card in the middle.
    private func status() {
        let l = Link.shared
        let phase: LinkStatus.Phase = switch l.state {
        case .unpaired: .unpaired
        case .connecting: .connecting
        case .unreachable: .unreachable
        case .connected: .connected
        case .forgotten: .forgotten
        case .replaced: .replaced
        case .ended: .ended
        }
        let cue = follower.see(phase, computer: l.current?.id, inUse: UIApplication.shared.applicationState != .background)
        var banner = StatusBanner.of(LinkStatus(phase: phase, dropped: follower.dropped, hasRelay: l.current?.relayAddress != nil,
                                                otherComputers: l.macs.count > 1, canControl: l.canControl, screenError: l.screenError,
                                                screenAsked: screenAsked, showing: showing, locked: l.hostLocked, meeting: l.meeting, offline: l.offline,
                                                localDenied: l.localDenied,
                                                presence: l.presence.flatMap { $0.host ? nil : $0.asleep != nil ? .asleep : $0.seen != nil ? .lastOnline : nil },
                                                waiting: l.waitingForMac, digitsConfirmed: l.digitsConfirmed, pairFailed: l.pairFailed != nil,
                                                pairRetry: l.pairFailed?.canRetry == true, away: l.away))
        var ready = l.state == .connected
        #if DEBUG
        if Pretend.connected { banner = nil; ready = true }
        #endif
        let name = l.current?.title
        func say(_ line: StatusBanner.Line) -> String { Words.status(line, host: l.host, name: name, check: l.pairCheck, failed: l.pairFailed, since: l.presence?.asleep ?? l.presence?.seen) }
        shownBanner = banner
        let words = banner.map { StatusCard.Words(title: say($0.title), detail: $0.detail.map(say), action: $0.action.map { Words.status($0) }, second: $0.second.map { Words.status($0) }) }
        let changed = card.show(banner?.mark, words)
        // the pad is one thing to VoiceOver ("Trackpad"), which hides what's in it: while the card is up, its words and buttons are the things
        pad.isAccessibilityElement = banner == nil
        // the thumb and VoiceOver hear of it too: the connection went, it's back, or the card says something new
        switch cue {
        case .dropped: Haptics.release()
        case .back:
            Haptics.grab()
            UIAccessibility.post(notification: .announcement, argument: String(localized: "Connected to \(name ?? String(localized: "the computer"))"))
        case nil: break
        }
        if changed, let words { UIAccessibility.post(notification: .announcement, argument: words.spoken) }
        emptyHint.isHidden = !(ready && banner == nil && !showing && !padTouched && !Prefs.shared.screenFound)
        let via: String? = switch l.route {
        case .relay: l.onPublicService ? String(localized: "\(name ?? "") · Public connection service") : String(localized: "\(name ?? "") · Own relay")
        case .direct: String(localized: "\(name ?? "") · Direct")
        case .overlay: l.overlayIsTailscale ? String(localized: "\(name ?? "") · Tailscale") : String(localized: "\(name ?? "") · Virtual network")
        case .local: name
        }
        header.text = l.state == .connected && !showing ? via : nil
        canTalk = ready
        talk.alpha = talkAlpha
        if cycleKey == nil { allCells.forEach { $0.alpha = ready ? 1 : 0.35 } }
        view.setNeedsLayout()
    }

    private var shownBanner: StatusBanner?

    /// The picture that comes on with the computer. Never while the app is out of sight (a pairing allowed meanwhile): then on the way back.
    private func showWanted() {
        let l = Link.shared
        guard l.state == .connected, !l.parked, Prefs.shared.screenWanted, !showing, !noScreenThere.contains(l.current?.id ?? ""),
              ProcessInfo.processInfo.environment["BLURT_SCREEN_TEST"] == nil else { return }
        screenAsked = false
        setShowing(true)
    }
    /// the picture was asked for by the user, not come on by itself: a computer that won't show it is then said
    private var screenAsked = false
    /// computers that wouldn't show their screen when it came on by itself, this run
    private var noScreenThere: Set<String> = []
    private var canTalk = false
    private var talkAlpha: CGFloat { !canTalk || Link.shared.edit.step == .listening ? 0.35 : showing && Prefs.shared.fullScreen ? 0.8 : 1 }

    /// What was typed with no session is asked about once there is one: it isn't lost, and doesn't land by itself wherever the caret is now.
    private func askUnsent() {
        let t = Link.shared.unsent
        guard !t.isEmpty else { return }
        let a = UIAlertController(title: String(localized: "Send what you typed while disconnected?"), message: String(t.suffix(300)), preferredStyle: .alert)
        a.addAction(UIAlertAction(title: String(localized: "Discard"), style: .cancel) { _ in Link.shared.dropUnsent() })
        a.addAction(UIAlertAction(title: String(localized: "Send"), style: .default) { _ in Link.shared.sendUnsent() })
        var top: UIViewController = self
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        guard !(top is UIAlertController) else { return }
        top.present(a, animated: true)
    }

    private func cardAction(second: Bool) {
        guard let a = second ? shownBanner?.second : shownBanner?.action else { return }
        Haptics.tick()
        switch a {
        case .retry: Link.shared.tryAgain()
        case .scan: showPairing()
        case .another: showSettings()
        case .takeOver, .reconnect: Link.shared.takeBack()
        case .dismiss: Link.shared.dismissPairFailure()
        case .pair: Link.shared.confirmDigits()
        case .cancelPairing: Link.shared.cancelJoin()
        case .showScreen: toggleScreen()
        case .openSettings: if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
        }
    }

    private func confirmPairing(_ p: RemotePairing) {
        let a = UIAlertController(title: String(localized: "Pair with \(p.macName)?"),
                                  message: Link.shared.macs.contains { $0.id == p.macID } ? String(localized: "This iPhone is already paired with this computer. This replaces that pairing.")
                                      : String(localized: "This computer will receive what you type and say here. Only pair with your own computer."), preferredStyle: .alert)
        a.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in Link.shared.offered = nil })
        a.addAction(UIAlertAction(title: String(localized: "Pair"), style: .default) { _ in
            Link.shared.offered = nil
            Link.shared.pair(p)
        })
        // from whatever is on top (Settings, perhaps), past a sheet on its way out
        var top: UIViewController = self
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        top.present(a, animated: true)
    }

    // MARK: the Mac's screen

    private func toggleScreen() {
        // the measured run has the stream to itself
        guard ProcessInfo.processInfo.environment["BLURT_SCREEN_TEST"] == nil else { return }
        Haptics.tick()
        Link.shared.screenError = nil
        screenAsked = true
        setShowing(!showing)
        remember()
    }

    /// Full screen on: the picture comes on too, as choosing a display does. Off: the keys come back around it.
    private func setFullScreen(_ on: Bool) {
        Haptics.tick()
        Prefs.shared.fullScreen = on
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        screenButton.fullScreen = on
        if on, !showing {
            screenAsked = true
            Link.shared.screenError = nil
            setShowing(true)
            remember()
        }
        view.setNeedsLayout()
        UIView.animate(withDuration: 0.25) { self.view.layoutIfNeeded() }
    }

    /// What the user chose, kept for next time.
    private func remember() {
        Prefs.shared.screenWanted = showing
        if showing { Prefs.shared.screenFound = true }
    }

    /// From the screen button: another display, or following the pointer again. The picture comes on if it was off: choosing what to see is
    /// asking to see it.
    private func pickDisplay(_ c: DisplayChoice) {
        if c == .fullScreen { return setFullScreen(!Prefs.shared.fullScreen) }
        if c == .turn {
            Prefs.shared.turn = view.bounds.width > view.bounds.height ? .portrait : .landscape
            return
        }
        Link.shared.screenError = nil
        screenAsked = true
        Link.shared.showDisplay(c.id)
        if !showing { setShowing(true) }
        remember()
    }

    /// The map of the displays: in the keys' place, the rows under the top row, never over the picture; on a big screen, the half the button
    /// is in. Landscape has no keys under the button: beside it, towards the middle.
    private func placeMap(_ size: CGSize) -> (UIView, CGRect)? {
        let b = screenButton.frame, v = view.bounds, m: CGFloat = 8
        guard let l = layout else { return nil }
        // the keys' place for the arrangement; Full Screen alone is one row, beside the button
        if l.mode != .landscape, !list.isHidden, l.list.height >= 150, size.height > DisplayMap.followHeight + DisplayMap.pad * 2 {
            var r = l.list
            if l.mode == .big, let half = l.halves.first(where: { $0.minX <= b.midX && b.midX <= $0.maxX }) {
                r = CGRect(x: half.minX, y: l.list.minY, width: half.width, height: l.list.height)
            }
            return (view, r)
        }
        var r = CGRect(origin: .zero, size: size)
        if l.mode == .landscape {
            r.origin.x = b.midX < v.midX ? b.maxX + m : b.minX - m - size.width
            r.origin.y = min(max(b.midY - size.height / 2, m), v.height - m - size.height)
        } else {
            r.origin.x = min(max(b.midX - size.width / 2, m), v.width - m - size.width)
            r.origin.y = b.maxY + 6 + size.height <= v.height - m ? b.maxY + 6 : b.minY - 6 - size.height
        }
        return (view, r)
    }

    /// Once, the first time the picture is on: the two things a hand tries on a picture and doesn't find.
    private func tipOnce() {
        guard !Prefs.shared.pictureTipShown else { return }
        Prefs.shared.pictureTipShown = true
        tip.text = Link.shared.host == .mac ? String(localized: "Two fingers scroll · Pinch with ⌘ held zooms the Mac")
            : String(localized: "Two fingers scroll · Pinch with Ctrl held zooms the computer")
        view.setNeedsLayout()
        UIView.animate(withDuration: 0.25) { self.tipBack.alpha = 1 } completion: { _ in
            UIView.animate(withDuration: 0.4, delay: 4.5, options: [.allowUserInteraction]) { self.tipBack.alpha = 0 }
        }
    }

    private func setShowing(_ on: Bool) {
        guard on != showing else { return }
        if !on { screenButton.closeMap() }
        showing = on
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        drawerOpen = !on
        keysPutAway()
        pad.engine.pinchZoomsView = on
        thumbPad.engine.pinchZoomsView = on
        pad.backgroundColor = on ? .black : Theme.glass
        // a rounded corner on the picture is a piece of the screen not seen
        pad.layer.cornerRadius = on ? 6 : 22
        pad.layer.borderWidth = on ? 0 : 1
        ScreenStream.shared.resetView()
        applyPrefs()
        if on { ScreenStream.shared.start() } else { ScreenStream.shared.stop() }
        edgeMark.overPicture = on
        if !on {
            tipBack.layer.removeAllAnimations()
            tipBack.alpha = 0
        }
        status()
        view.setNeedsLayout()
        UIView.animate(withDuration: 0.22) { self.view.layoutIfNeeded() }
    }

    private func toggleDrawer() {
        if boardNow { return keyboard(.text) }
        Haptics.tick()
        drawerOpen.toggle()
        keysPutAway()
        view.setNeedsLayout()
        UIView.animate(withDuration: 0.22) { self.view.layoutIfNeeded() }
    }

    /// Landscape, the keys put away: the modifiers went with them, so none stays held on the Mac out of sight. (Big screens keep the dock out.)
    private func keysPutAway() {
        guard !drawerOpen, PadLayout.mode(for: view.bounds.size) == .landscape, !Sticky.shared.held.isEmpty else { return }
        Sticky.shared.release(Sticky.shared.held)
    }

    /// The fingers lifted: pointer speed follows how close the view now is.
    private func viewSettled() {
        applyPrefs()
    }

    private func micDenied() {
        let a = UIAlertController(title: String(localized: "Microphone Access Is Off"),
                                  message: Words.micDenied(Link.shared.host), preferredStyle: .alert)
        a.addAction(UIAlertAction(title: Words.useComputerMic(Link.shared.host), style: .default) { _ in
            Prefs.shared.micOnPhone = false
            Link.shared.send(.setMicOnPhone(false))
        })
        a.addAction(UIAlertAction(title: String(localized: "Open Settings"), style: .default) { _ in
            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
        })
        a.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(a, animated: true)
    }

    #if DEBUG
    /// The made-up desktop where ViewPort puts the picture: fitted near the keys when whole, and zoomed and moved as the real one is,
    /// so pinching, moving and coasting can be tried with no computer.
    private func placeStandIn() {
        let v = ScreenStream.shared.port.rect, b = pad.bounds
        guard v.width > 0, v.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if standIn.contents == nil { standIn.contents = Pretend.desktop(aspect: Link.shared.displayAspect).cgImage }
        standIn.frame = CGRect(x: -v.minX / v.width * b.width, y: -v.minY / v.height * b.height, width: b.width / v.width, height: b.height / v.height)
        standIn.isHidden = !showing
        CATransaction.commit()
    }
    #endif

    // MARK: layout

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        surround = Surroundings.read(view)
        #if DEBUG
        if let s = Pretend.surround { surround = s }
        let room = Surroundings.describe(view)
        if room != lastRoom { lastRoom = room; NSLog("BLURT_ROOM %@", room) }
        #endif
        let size = view.bounds.size
        // which end has the camera, on its side: where UIKit says the camera is; before iOS 27.1, from the way the phone is turned
        // (UIKit's landscapeRight has the home side on the right, so the island on the left)
        var islandLeft = view.window?.windowScene?.interfaceOrientation == .landscapeRight
        if let c = surround.occlusions.first(where: { $0.midX < size.width * 0.3 || $0.midX > size.width * 0.7 }) {
            islandLeft = c.midX < size.width / 2
        }
        let l = PadLayout(size: size, safe: Self.safeInsets(view), lefty: Prefs.shared.lefty, islandLeft: islandLeft, drawerOpen: drawerOpen,
                          surround: surround, aspect: Link.shared.displayAspect, showing: showing, board: boardNow)
        layout = l
        let typing = keyboardHeight > 0
        var padFrame = l.pad
        let full = fullNow
        if full { padFrame = view.bounds }
        if typing {
            let top = l.landscape ? max(view.safeAreaInsets.top, 8) : l.pad.minY
            padFrame = CGRect(x: l.landscape ? max(view.safeAreaInsets.left, 12) : l.pad.minX, y: top,
                              width: l.landscape ? view.bounds.width - max(view.safeAreaInsets.left, 12) * 2 : l.pad.width,
                              height: view.bounds.height - keyboardHeight - top - 8)
        }
        pad.frame = padFrame
        thumbPad.isHidden = typing || l.thumbPad == nil
        // with no picture the stage and the pad between the thumbs are one glass: joined, one outline, so it reads as one trackpad
        // reaching down to the thumbs. With the picture they're two things, a screen and a trackpad
        let joined = !typing && !showing && l.mode == .big && l.halves.count == 2 && !(surround.laptop) && l.thumbPad != nil
        if joined, let t = l.thumbPad {
            thumbPad.frame = CGRect(x: t.minX, y: padFrame.maxY, width: t.width, height: t.maxY - padFrame.maxY)
            // the thumb pad's rounded top tucked inside the stage, so the two meet in square inner corners
            let reach = CGRect(x: t.minX, y: padFrame.maxY - 30, width: t.width, height: t.maxY - padFrame.maxY + 30)
            glassOutline.path = UIBezierPath(roundedRect: padFrame, cornerRadius: 22).cgPath.union(UIBezierPath(roundedRect: reach, cornerRadius: 22).cgPath)
        } else {
            thumbPad.frame = l.thumbPad ?? .zero
        }
        glassOutline.isHidden = !joined
        thumbPad.layer.borderWidth = joined ? 0 : 1
        thumbPad.layer.maskedCorners = joined ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        if !showing { pad.layer.borderWidth = joined ? 0 : 1 }
        thumbPad.engine.scrollEdge = l.thumbScrollEdge
        talk.frame = l.talk
        talk.isHidden = typing
        let railed = l.rail != nil
        let onBoard = l.board != nil && boardNow
        let keysOut = !typing && l.keysOut && !onBoard
        list.isHidden = !keysOut
        board.isHidden = !onBoard
        pad.bandsArePad = onBoard && l.board?.bandsArePad == true
        // the whole dock stays with the phone's, and goes with the big screen's, which has those keys itself
        let bigBoard = onBoard && l.mode == .big && !(l.board?.quick.isEmpty ?? true)
        if onBoard, let b = l.board {
            board.frame = b.frame
            board.arrange(tier: b.tier, heights: b.heights, host: RemoteHost.shown)
            view.insertSubview(talk, aboveSubview: board)
        }
        for (i, c) in quickCells.enumerated() {
            c.isHidden = !bigBoard || i >= (l.board?.quick.count ?? 0)
            if !c.isHidden { c.frame = l.board!.quick[i] }
        }
        keyboardSwitch.isHidden = !onBoard || l.strip.isEmpty || l.mode == .landscape
        keyboardSwitch.frame = l.strip
        list.frame = l.list
        list.arrange(key: l.keySize, gap: PadLayout.gap, tallest: l.mode != .portrait ? KeyList.tallest : nil, split: l.listSplit)
        for (i, c) in dockCells.enumerated() {
            c.isHidden = typing || bigBoard || !(keysOut || PadLayout.staysOut(i) || l.mode == .big || (onBoard && l.mode == .portrait))
            if l.dock.indices.contains(i) { c.frame = l.dock[i] }
        }
        arrowCell.isHidden = typing || bigBoard
        if !l.arrowKey.isEmpty { arrowCell.frame = l.arrowKey }
        appsCell.isHidden = typing || l.appsKey.isEmpty
        appsCell.frame = l.appsKey
        var edgeInset: CGFloat = 0
        // the keyboard may have changed it
        pad.engine.scrollEdge = typing ? PadLayout.scrollEdge(width: padFrame.width, left: l.scrollsLeft) : l.scrollEdge
        pad.engine.scrollEdgeY = typing ? nil : l.scrollEdgeY
        drawerButton.frame = l.drawerButton
        drawerButton.isHidden = !railed || typing
        // open is how it starts: a dark key like the rest, the grid filled while the keys are out. Lit white it outshone everything
        drawerButton.tintColor = drawerOpen ? Theme.mark : Theme.caption
        drawerButton.backgroundColor = Theme.slab
        // with the computer keyboard out, its place is the way to the other keyboard
        drawerButton.accessibilityLabel = onBoard ? String(localized: "keyboard.text", defaultValue: "Text") : String(localized: "Keys")
        drawerButton.setImage(UIImage(systemName: onBoard ? "character.cursor.ibeam" : drawerOpen ? "square.grid.3x3.fill" : "square.grid.3x3",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)), for: .normal)
        screenButton.frame = l.screenButton
        screenButton.isHidden = typing
        screenButton.paint(showing: showing, railed: railed)
        screenButton.turnsTo = ScreenTurn.auto.applies ? (size.width > size.height ? .portrait : .landscape) : nil
        transferButton.frame = l.transferButton
        transferButton.isHidden = typing || l.transferButton.isEmpty
        for b in [keyboardButton, settingsButton, findButton, transferButton] {
            b.layer.cornerRadius = Theme.keyRadius
            b.backgroundColor = railed ? Theme.slab : .clear
        }
        view.bringSubviewToFront(dim)
        strip.frame = l.strip
        // big screens: the tabs stay with the keys put away, and bring them back
        strip.isHidden = typing || onBoard || !(keysOut || (l.mode == .big && !l.strip.isEmpty))
        strip.showsSelection = keysOut
        keyboardButton.frame = l.keyboardButton
        settingsButton.frame = l.settingsButton
        findButton.frame = l.findButton
        keyboardButton.isHidden = typing
        settingsButton.isHidden = typing
        findButton.isHidden = typing || l.findButton.isEmpty
        dim.frame = view.bounds
        // full screen: everything but the picture goes, and the talk key stays over it, small and see-through, by the thumb
        exitFull.isHidden = !full
        talk.alpha = talkAlpha
        if full {
            for v in [board, keyboardSwitch, thumbPad, list, arrowCell, appsCell, drawerButton, screenButton, transferButton, strip, keyboardButton, settingsButton, findButton] as [UIView] {
                v.isHidden = true
            }
            (dockCells + quickCells).forEach { $0.isHidden = true }
            glassOutline.isHidden = true
            screenButton.closeMap()
            // the keys that showed a ⌘ held are gone: nothing stays held unseen
            if !Sticky.shared.held.isEmpty || Sticky.shared.altGr { Sticky.shared.letGo() }
            let s = view.safeAreaInsets, m: CGFloat = 12, k: CGFloat = 60, b = view.bounds, lefty = Prefs.shared.lefty
            talk.isHidden = false
            talk.frame = CGRect(x: lefty ? max(s.left, m) : b.width - max(s.right, m) - k, y: b.height - max(s.bottom, m) - k, width: k, height: k)
            let e = exitFull.sizeThatFits(CGSize(width: b.width, height: 44))
            exitFull.frame = CGRect(x: lefty ? b.width - max(s.right, m) - e.width : max(s.left, m), y: max(s.top, m), width: e.width, height: e.height)
            view.insertSubview(talk, belowSubview: dim)
            view.insertSubview(exitFull, belowSubview: dim)
            edgeInset = lefty ? s.left : s.right
            pad.engine.scrollEdge = PadLayout.scrollEdge(width: padFrame.width, left: lefty, inset: edgeInset)
            pad.engine.scrollEdgeY = nil
        }

        ScreenStream.shared.layout(pad.bounds, alignY: full ? 0.5 : l.stageAlignY)
        ScreenStream.shared.fillWidth(onBoard && l.mode == .landscape && showing)
        #if DEBUG
        if Pretend.screen {
            ScreenStream.shared.standsIn = true
            ScreenStream.shared.onPlaced = { [weak self] in self?.placeStandIn() }
            placeStandIn()
        }
        #endif
        // the output follows the stage (not the keyboard's moment), asked again only when it changes by more than a little
        // with several displays, enough for any of them: a switch then needs no new stream, only another display in the same one
        let aspects = Link.shared.displays.map { $0.width / max($0.height, 1) }.filter { $0 > 0 }
        let want = (aspects.isEmpty ? [Link.shared.displayAspect] : aspects)
            .map { PadLayout.outputPixels(stage: full ? padFrame.size : l.pad.size, aspect: $0, scale: traitCollection.displayScale) }
            .reduce(CGSize.zero) { CGSize(width: max($0.width, $1.width), height: max($0.height, $1.height)) }
        if want.width > 0, askedPixels.map({ abs($0.width - want.width) > $0.width * 0.08 || abs($0.height - want.height) > $0.height * 0.08 }) ?? true {
            askedPixels = want
            ScreenStream.shared.stagePixels = want
        }

        // what's said on the stage stays clear of the fold, on the thumb's side
        let hint = typing || full ? pad.bounds : l.hintArea
        let chipsW = min(hint.width - 16, 300)
        chips.frame = CGRect(x: padFrame.minX + hint.midX - chipsW / 2, y: padFrame.minY + hint.maxY - 8 - 32, width: chipsW, height: 32)
        let edge = pad.engine.scrollEdge ?? (0...0), ys = pad.engine.scrollEdgeY ?? (0...pad.bounds.height)
        edgeMark.frame = PadLayout.edgeMark(edge, y: ys, width: pad.bounds.width, inset: edgeInset)
        if let t = thumbPad.engine.scrollEdge { thumbEdgeMark.frame = PadLayout.edgeMark(t, y: 0...max(0, thumbPad.bounds.height), width: thumbPad.bounds.width) }
        thumbEdgeMark.isHidden = thumbPad.engine.scrollEdge == nil
        let tipW = min(hint.width - 32, 420)
        let tipFit = ceil(tip.sizeThatFits(CGSize(width: tipW - 24, height: .greatestFiniteMagnitude)).height)
        tipBack.frame = CGRect(x: hint.midX - tipW / 2, y: hint.minY + 16, width: tipW, height: tipFit + 16)
        tip.frame = tipBack.bounds.insetBy(dx: 12, dy: 8)
        let inset = hint.insetBy(dx: 16, dy: 12)
        header.frame = CGRect(x: 16, y: 12, width: pad.bounds.width - 32, height: 16)
        // above the chips, nearest the thumb; the newest words stay in view
        let wordsW = min(hint.width - 32, 420)
        let chipsTop = hint.maxY - 8 - 32 - 8
        let fit = ceil(liveText.sizeThatFits(CGSize(width: wordsW, height: .greatestFiniteMagnitude)).height)
        let hasWords = !(liveText.text ?? "").isEmpty
        liveText.frame = CGRect(x: hint.midX - wordsW / 2, y: chipsTop - 6 - fit, width: wordsW, height: fit)
        liveBack.frame = liveText.frame.insetBy(dx: -10, dy: -6)
        // a voice edit has the card instead (EditCard), by the thumb
        let rail = l.landscape && showing && !typing && !full && !l.findButton.isEmpty
        Link.shared.pictureOn = showing && !rail
        editCard.show(editShows(), picture: showing, rail: rail)
        let taken = editRail.show(editCard.shows, rail: rail, find: findButton, settings: settingsButton)
        if taken.find { findButton.isHidden = true }
        if taken.settings { settingsButton.isHidden = true }
        liveText.isHidden = ![.none, .alone].contains(editCard.shows)
        liveBack.isHidden = !hasWords || liveText.isHidden
        if editCard.shows != .none {
            // the thumb is where the talk key is: on its side that's the end away from the island, whichever hand
            var left = typing ? Prefs.shared.lefty : talk.frame.midX < padFrame.minX + hint.midX
            // the phone on its side with the picture on: at the right, whichever way round, where a thumb is too. What's being written starts at the
            // left, and the card was over the start of it (founder, 2026-12-11). Its buttons are in the rail (EditRail)
            if l.landscape, showing, !typing, !full { left = false }
            editCard.lefty = left
            editCard.edit.talk = talk.frame.isEmpty ? EditButton.most : talk.frame.size
            let top = padFrame.minY + hint.minY + 8, w = min(hint.width - 16, EditCard.maxWidth)
            var corner = CGPoint(x: padFrame.minX + (left ? hint.minX + 8 : hint.maxX - 8), y: padFrame.minY + hint.maxY - 8)
            // full screen, the talk key is over the picture's corner
            let across = left ? corner.x...(corner.x + w) : (corner.x - w)...corner.x
            if full, talk.frame.minX < across.upperBound + 8, talk.frame.maxX > across.lowerBound - 8 { corner.y = min(corner.y, talk.frame.minY - 8) }
            let foot = showing ? padFrame.minY + ScreenStream.shared.pictureFoot : 0
            editCard.place(editCard.size(width: w, most: corner.y - top, gap: corner.y - foot), corner: corner)
            // by itself over the picture it lets it through, as the talk key does in full screen
            let over = editCard.shows == .alone && showing && editCard.frame.minY < foot
            editCard.alpha = over ? 0.8 : 1
            editCard.edit.over = over
        }
        // in the middle of what's clear, a little above it as the eye expects; a pad too short for it keeps its top
        let cardW = min(inset.width, StatusCard.maxWidth)
        let cardH = min(card.height(width: cardW), inset.height)
        card.frame = CGRect(x: hint.midX - cardW / 2, y: max(inset.minY, hint.midY - cardH / 2 - min(20, (inset.height - cardH) / 2)), width: cardW, height: cardH)
        let hintSize = emptyHint.sizeThatFits(CGSize(width: inset.width - 16, height: .greatestFiniteMagnitude))
        emptyHint.frame = CGRect(x: hint.midX - hintSize.width / 2, y: hint.midY - hintSize.height / 2, width: hintSize.width, height: hintSize.height)
        emptyHint.isHidden = emptyHint.isHidden || typing
        // the toast at the top of what's clear on the stage, over the picture or the keyboard's room alike
        let toastW = min(hint.width - 24, 380)
        toast.frame = CGRect(x: padFrame.minX + hint.midX - toastW / 2, y: padFrame.minY + hint.minY + 12, width: toastW, height: toast.height(width: toastW))
        view.bringSubviewToFront(editCard)
        view.bringSubviewToFront(toast)
        view.bringSubviewToFront(dim)
    }

    /// The safe area, and on iPadOS 26 a window's controls too: the stage's top corner stays clear of them.
    private static func safeInsets(_ v: UIView) -> UIEdgeInsets {
        var s = v.safeAreaInsets
        if #available(iOS 26.0, *) {
            let w = v.edgeInsets(for: .safeArea(cornerAdaptation: .vertical))
            s.top = max(s.top, w.top)
        }
        #if DEBUG
        if let p = Pretend.safe { s = p }
        #endif
        return s
    }

    /// Two quiet lines: what the pad does, and the screen button drawn as it looks in the keys.
    private static func emptyHintText() -> NSAttributedString {
        let font = UIFont.systemFont(ofSize: 15), color = Theme.faint
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        p.lineSpacing = 6
        let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: p]
        let t = NSMutableAttributedString(string: String(localized: "Slide here to move the pointer") + "\n", attributes: a)
        let parts = String(localized: "Tap %@ to show the screen").components(separatedBy: "%@")
        t.append(NSAttributedString(string: parts.first ?? "", attributes: a))
        let icon = NSTextAttachment()
        icon.image = UIImage(systemName: "display", withConfiguration: UIImage.SymbolConfiguration(font: font))?
            .withTintColor(color, renderingMode: .alwaysOriginal)
        let i = NSMutableAttributedString(attachment: icon)
        i.addAttributes(a, range: NSRange(location: 0, length: i.length))
        t.append(i)
        t.append(NSAttributedString(string: parts.dropFirst().joined(), attributes: a))
        return t
    }

    /// A turn, a window resized, the Duo opened or closed: the same session goes on. Touches in flight end cleanly (a drag lets go,
    /// a scroll ends); latched modifiers stay held; the zoomed view keeps its middle (ViewPort.reshape). The keys go back to how they
    /// start only when the layout changes kind, not at every step of a window being dragged bigger.
    override func viewWillTransition(to size: CGSize, with c: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: c)
        if PadLayout.mode(for: size) != PadLayout.mode(for: view.bounds.size) { drawerOpen = !showing }
        pad.letGo()
        thumbPad.letGo()
        board.letGo()
        if boardOpen { Sticky.shared.letGo() }
    }

    // MARK: keys

    /// a big screen opens as it was left; a phone never with the computer keyboard out
    private func restoreBoard() {
        if !boardOpen, Prefs.shared.boardOpen, PadLayout.mode(for: view.bounds.size) == .big { boardOpen = true; view.setNeedsLayout() }
    }

    private func showDeck() {
        list.show(deck.sections)
        strip.show(names: deck.sections.map(\.name), page: list.section)
        for (i, c) in dockCells.enumerated() { c.slot = deck.dock[i] }
        // esc, ⌫ and ↩ go by the thumb in landscape wherever this dock has them
        PadLayout.thumbSlots = Deck.thumbSlots(deck.dock)
        PadLayout.dockKeys = Deck.dockKeys(deck.dock)
        view.setNeedsLayout()
        status()
    }

    /// A tab. On a big screen with the keys put away it brings them back at that page; the page already showing puts them away.
    private func tab(_ n: Int) {
        guard let l = layout, l.mode == .big, l.drawerMatters else { return go(n) }
        if !drawerOpen {
            drawerOpen = true
            go(n)
            view.setNeedsLayout()
            UIView.animate(withDuration: 0.22) { self.view.layoutIfNeeded() }
        } else if n == list.section {
            toggleDrawer()
        } else {
            go(n)
        }
    }

    private func go(_ n: Int) {
        list.scroll(toSection: n)
        strip.select(n)
        Haptics.step()
    }

    /// A slide across the keys while a cycle key is held: the rest are out of play, and look it.
    private func cycling(_ on: Bool, by c: KeyCell?) {
        cycleKey = on ? c : nil
        let rest: CGFloat = on ? 0.3 : Link.shared.state == .connected ? 1 : 0.35
        for x in allCells where x !== c {
            x.isUserInteractionEnabled = !on
            x.alpha = rest
        }
    }

    // MARK: touches, dimming

    /// The screen dims when nothing happens and comes back with any touch, which still does its job.
    func touched() {
        // back from a sheet: a keyboard on the iPad is the computer's again
        if !isFirstResponder, !field.isFirstResponder, presentedViewController == nil { becomeFirstResponder() }
        ScreenStream.shared.setIdle(false)
        watchIdle()
        if dim.alpha > 0 { UIView.animate(withDuration: 0.15) { self.dim.alpha = 0 } }
        idle?.invalidate()
        idle = Timer.scheduledTimer(withTimeInterval: Self.idleDim, repeats: false) { [weak self] _ in
            guard let self else { return }
            // never while typing or talking
            guard self.keyboardHeight == 0, Link.shared.dictation == .idle else { return self.touched() }
            UIView.animate(withDuration: 0.6) { self.dim.alpha = 0.6 }
        }
    }

    /// Nobody's touching it: over the mobile network, the picture slows down until someone does.
    private func watchIdle() {
        pace?.invalidate()
        pace = Timer.scheduledTimer(withTimeInterval: Self.idlePace, repeats: false) { [weak self] _ in
            guard let self else { return }
            guard !self.touching, self.keyboardHeight == 0, Link.shared.dictation == .idle else { return self.watchIdle() }
            ScreenStream.shared.setIdle(true)
        }
    }

    // MARK: keyboard

    private func toggleKeyboard() {
        Haptics.tick()
        if field.isFirstResponder { field.resignFirstResponder() }
        else if boardOpen { setBoard(false) }
        else { keyboard(Prefs.shared.keyboardKind) }
    }

    /// One of the two keyboards: the phone's own, for text, or the computer's keys.
    private func keyboard(_ k: KeyboardKind) {
        Prefs.shared.keyboardKind = k
        if k == .computer {
            field.resignFirstResponder()
            setBoard(true)
        } else {
            setBoard(false)
            field.becomeFirstResponder()
        }
    }

    private func setBoard(_ on: Bool) {
        Prefs.shared.boardOpen = on
        guard on != boardOpen else { return }
        boardOpen = on
        if !on { board.letGo() }
        Sticky.shared.letGo()
        screenButton.closeMap()
        view.setNeedsLayout()
        UIView.animate(withDuration: 0.22) { self.view.layoutIfNeeded() }
    }

    /// Over a big screen's: the apps key, and what hands do most.
    private func showQuick() {
        let h = Link.shared.host, m: RemoteModifiers = h == .mac ? .command : .control
        let keys = [Deck.appsKey(for: h)] + [("C", m), ("V", m), ("X", m), ("Z", m)].map { KeySlot(.chord(RemoteChord($0.1, $0.0), cycle: false)) }
            + [KeySlot(.chord(h == .windows ? RemoteChord(m, "Y") : RemoteChord(m.union(.shift), "Z"), cycle: false))]
        for (i, c) in quickCells.enumerated() { c.slot = keys[i] }
    }

    private func keyboardChanged(_ n: Notification) {
        guard let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let inView = view.convert(f, from: nil)
        let h = max(0, view.bounds.height - inView.minY)
        keyboardHeight = field.isFirstResponder && h > 120 ? h : 0
        view.setNeedsLayout()
        UIView.animate(withDuration: 0.25) { self.view.layoutIfNeeded() }
    }

    // MARK: sheets

    private func present<V: View>(_ v: V) {
        let c = UIHostingController(rootView: v.preferredColorScheme(.dark).tint(Color(red: 0.102, green: 0.643, blue: 0.529)))
        c.view.backgroundColor = UIColor(white: 0.07, alpha: 1)
        present(c, animated: true)
    }

    private func showPairing() { present(PairSheet()) }

    private func showTransfer() {
        toast.dismiss()
        let c = UIHostingController(rootView: TransferSheet().preferredColorScheme(.dark).tint(Color(red: 0.102, green: 0.643, blue: 0.529)))
        c.view.backgroundColor = UIColor(white: 0.07, alpha: 1)
        if let s = c.sheetPresentationController {
            s.detents = [.medium(), .large()]
            s.prefersGrabberVisible = true
        }
        transferSheet = c
        present(c, animated: true)
    }

    /// The top of what's shown: an alert goes over a sheet, not under it.
    private var topmost: UIViewController {
        var top: UIViewController = self
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        return top
    }

    /// On mobile data, before more than 100 MB goes either way.
    private func askMobileData(_ a: Transfers.Ask) {
        let c = UIAlertController(title: a.title, message: a.message, preferredStyle: .alert)
        c.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in Transfers.shared.answer(a, yes: false) })
        c.addAction(UIAlertAction(title: a.incoming ? String(localized: "Get") : String(localized: "Send"), style: .default) { _ in
            Transfers.shared.answer(a, yes: true)
        })
        if let old = mobileAlert, old.presentingViewController != nil { old.dismiss(animated: false) }
        mobileAlert = c
        topmost.present(c, animated: true)
    }

    /// The toast's Save to Photos: Photos asks for its permission now, the first time.
    private func saveCopiedImage() {
        guard case let .image(u)? = Transfers.shared.said?.kind else { return }
        PhotoSave.save(u, video: false) { [weak self] r in
            guard let self else { return }
            switch r {
            case .saved:
                Haptics.tick()
                self.toast.dismiss()
            case .denied:
                let c = UIAlertController(title: String(localized: "To save to Photos, allow access in Settings."), message: nil, preferredStyle: .alert)
                c.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
                c.addAction(UIAlertAction(title: String(localized: "Open Settings"), style: .default) { _ in
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                })
                self.topmost.present(c, animated: true)
            case .failed: break
            }
        }
    }

    /// Hold the settings button: with more than one Mac, the fastest way to the other.
    private func macMenu(_ macs: [PairedMac], _ current: PairedMac?) {
        guard macs.count > 1 else { settingsButton.menu = nil; return }
        settingsButton.menu = UIMenu(title: String(localized: "Switch Computer"), children: macs.map { m in
            UIAction(title: m.title, state: m.id == current?.id ? .on : .off) { _ in
                guard m.id != Link.shared.current?.id else { return }
                Link.shared.choose(m)
            }
        })
    }

    private func showSettings() {
        present(SettingsSheet(onDeck: { [weak self] d in self?.setDeck(d) }))
    }

    private func showEditor() {
        present(NavigationStack { KeyEditor(deck: self.deck) { [weak self] d in self?.setDeck(d) } })
    }

    private func setDeck(_ d: Deck) {
        deck = d
        d.save(for: Link.shared.host)
        showDeck()
        modRow.refresh()        // the dock's modifiers may have moved
        view.setNeedsLayout()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !field.isFirstResponder { becomeFirstResponder() }
        #if DEBUG
        Pretend.turn(view.window?.windowScene)
        if Pretend.transfers == "sheet", presentedViewController == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.showTransfer() }
        }
        if Pretend.edit != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { Pretend.fillEdit() } }
        if Pretend.transfers == "toast" {
            let u = Link.documents.appendingPathComponent("作业 3.jpg")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { Transfers.shared.say(Transfers.Said(kind: .image(u), title: String(localized: "Image Copied"))) }
        }
        #endif
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        status()
    }
}
