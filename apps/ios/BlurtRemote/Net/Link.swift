// The connection to the Mac (docs/design/remote.md §Connection). The one thing competing apps most often get wrong, so the
// rule is: the user never has to do anything to get back. Opening the app connects; coming back from another app or a
// lock finds the session still there (it's kept while iOS allows, about 25 s), or connects again, usually before the thumb lands.
// It tries the last address and Bonjour at the same time and takes whichever answers. Keys and clicks made in the moment before the session is up are dropped, never queued: a late ⌘W is
// worse than a missing one.
//
// Away from home the same session runs over the relay, tried a moment after the local ways. Over it the phone looks for a direct
// path for the pointer and video (RemoteRelay), and keeps checking for the local network, which takes over the moment it's back.
// With no relay of the owner's own the computer may offer Blurt's go-between instead: the two meet there and move the whole session
// onto the direct path, or say it can't be done on this network (docs/design/remote-go-between.md). An overlay address the computer
// listed (Tailscale, ZeroTier) is tried like a local one, and needs no server at all.
import BlurtRemoteKit
import Combine
import Foundation
import Network
import UIKit

struct PairedMac: Codable, Identifiable, Hashable {
    var id: String          // the Mac's own id, which outlives its name and address
    var deviceID: String
    var name: String
    var port: UInt16
    var addresses: [String]
    /// the relay the Mac's owner set up, as last heard
    var relayAddress: String?
    /// what the user calls it here, when two Macs have much the same name
    var nickname: String?
    /// what the computer said it is ("mac", "windows", "linux"), as last heard; nil before it said, as a Mac paired before 1.0.15
    var platform: String?
    /// the computer removed this phone, said in a session it had opened: its key is gone, and it has to be paired again (nil before 1.1)
    var removed: Bool?

    var title: String { nickname?.isEmpty == false ? nickname! : name }
    var host: RemoteHost { platform.flatMap(RemoteHost.init(rawValue:)) ?? .mac }
}

/// A pairing that didn't take: what went wrong, what to do next, and whether the same code can still work (Try Again). The computer never
/// says why (a refused handshake, or a bare close), so it's read from when (docs/design/remote-desktop-viewer.md, as the Mac viewer does).
struct PairFailure: Equatable {
    enum Why: Equatable {
        /// refused before anyone was asked: the code ran out or was used already
        case spent
        /// the question was asked and the computer let go: its owner said no
        case declined
        /// closed at 90 % of the computer's two-minute question or later: nobody answered
        case unanswered
        /// the app went to the background while the computer was asking: the code is spent
        case left
        /// nothing answered; still trying, and the digits take this one's place as soon as the computer asks
        case unreachable
    }

    var why: Why
    var title: String
    var help: String
    var canRetry: Bool { why == .unreachable }
}

final class Link: ObservableObject {
    static let shared = Link()
    /// how long a computer asks its owner about a new device before it takes the silence as a no (RemoteServer's and blurt-remote's
    /// pairing life): a close that late is "nobody answered", not "no"
    static let questionLife: TimeInterval = 120

    enum State: Equatable {
        case unpaired
        case connecting
        /// nothing answers after a while, with what we think is wrong
        case unreachable
        case connected
        /// the Mac has forgotten this phone
        case forgotten
        /// another phone is driving; this one waits to be touched, or the two would keep throwing each other off
        case replaced
        /// the person at the computer ended the session; this one waits to be touched
        case ended
    }

    @Published private(set) var state = State.unpaired { didSet { if state != oldValue { stateChanged() } } }
    @Published private(set) var macs: [PairedMac] = []
    @Published private(set) var current: PairedMac? { didSet { hostChanged() } }
    /// what the computer in hand is: its keys, their names and what the app says follow it. A Mac until it says otherwise
    @Published private(set) var host = RemoteHost.mac
    @Published private(set) var canControl = true
    @Published private(set) var front: RemoteFront?
    @Published private(set) var dictation = RemoteDictationPhase.idle
    @Published private(set) var live = ""
    @Published private(set) var liveFinal = ""
    @Published private(set) var level: Float = 0
    /// voice edit: the one listening or being made here, and what came of the last (Model/EditTake.swift)
    @Published private(set) var edit = EditTake()
    private var saidEnds: DispatchWorkItem?
    private var nearEnds: DispatchWorkItem?
    /// the modifiers held there from here: the keys' own, and a hardware keyboard's
    private var stickyHeld: RemoteModifiers = [], keysHeld: RemoteModifiers = []
    /// the computer said what it can do, and voice edit isn't in it. Not known yet isn't that
    @Published private(set) var lacksEdit = false
    var canEdit: Bool { hostFeatures.contains(RemoteFeature.edit) }
    /// what the computer's layout prints on its keys; nil until it says, or from a host that can't
    @Published private(set) var legends: RemoteLegends?
    @Published private(set) var rtt: Double?
    enum Route { case local, relay, direct, overlay }
    @Published private(set) var route = Route.local
    /// on an overlay network: Tailscale's own addresses, or another's (ZeroTier and the like)
    @Published private(set) var overlayIsTailscale = false
    /// the session came in through Blurt's go-between (RemoteRelay.goBetween)
    @Published private(set) var viaGoBetween = false
    /// the session runs over Blurt's public relay, where the go-between found no direct path (RemotePublicRelay): Data Saver's picture,
    /// Opus voice or none, files counted
    @Published private(set) var viaPublicRelay = false
    /// either of Blurt's own services carries this session: what the connection label says
    var onPublicService: Bool { viaGoBetween || viaPublicRelay }
    /// how this phone's voice goes in the session in hand (Link.voice)
    @Published private(set) var voice = Voice.pcm
    /// why away from home didn't work with the go-between, for the pad's card
    @Published private(set) var away: LinkStatus.Away?
    /// the computer's own words for this user (a new device paired there): the pad shows it once
    @Published var notice: String?
    /// the go-between turned this phone away so many times in a row (busy), or met the computer with no direct path (noDirect), and isn't
    /// asked again before `meetQuietUntil`
    private var meetRefusals = 0
    private var noDirectTimes = 0
    private var meetQuietUntil = Date.distantPast
    /// the computer's word that the session can go on at Blurt's public relay (`ToPhone.publicRelay`), and when it came: `noDirect` within
    /// 10 s of it goes there instead of ending
    private var publicOffer: (address: String, room: String, ticket: String, at: Date)?
    /// the public relay's connection while it hasn't said `session`: given up on after RemotePublicRelay.giveUp
    private weak var publicTry: RemoteChannel?
    private var publicDue: DispatchWorkItem?
    @Published private(set) var displayAspect: CGFloat = 1.6
    /// the computer's displays, as it arranges them; a switcher shows only with two or more (docs/design/remote.md §Several displays)
    @Published private(set) var displays: [RemoteDisplay] = []
    /// the one the picture shows now
    @Published private(set) var shownDisplay: String?
    /// the one chosen to be shown; nil follows the pointer from display to display
    @Published private(set) var pinnedDisplay: String?
    /// paired Macs on this network right now, while Settings looks
    @Published private(set) var nearby: Set<String> = []
    /// on mobile data; Low Data Mode is on
    @Published private(set) var cellular = false
    @Published private(set) var lowData = false
    /// on the phone network itself (a hotspot is Wi-Fi): more than 100 MB of files asks first (docs/design/remote-files.md §Rules)
    @Published private(set) var mobileData = false
    /// what the computer in hand said it can do this session (`session.features`): `files`, `resume`, `clipboard` …; kept until the next
    /// session, so the Transfer sheet can say what it can't do while the session comes back
    @Published private(set) var hostFeatures: Set<String> = []
    private let path = NWPathMonitor()
    private var nearbyBrowser: NWBrowser?
    @Published var screenError: String?
    /// the computer's screen is locked and it can't show that (RemoteScreen's word)
    @Published private(set) var hostLocked = false
    /// on the go-between, nothing is carried until the direct path is open: not connected yet (state stays .connecting)
    @Published private(set) var meeting = false
    /// iOS's Local Network switch is off for Blurt
    @Published private(set) var localDenied = false
    /// what its relay says of a computer that can't be reached, asked now and then while it can't
    @Published private(set) var presence: RemotePresence?
    private var peeker: Timer?
    /// typed on the phone's own keyboard while there was no session: kept, and asked about once there is
    @Published private(set) var unsent = ""

    private var channel: RemoteChannel?
    private var attempts: [RemoteChannel] = []
    private var browser: NWBrowser?
    private var retry: DispatchWorkItem?
    private var pinger: Timer?
    private var lastPong = Date()
    private var firstAttempt: Date?
    private var active = false
    private var generation = 0
    private var refused = false
    private var testRan = false
    private var lastRelayTry = Date.distantPast
    /// relay connections that ended before a session, in a row (RemoteReconnect.relayAgain), and the next one's wait
    private var relayEnds = 0
    private var relayAgain: DispatchWorkItem?
    /// the last session came over a relay or an overlay network: next time the relay starts with the local ways
    private var lastAway = false
    /// the session in hand hasn't said `session` yet
    private var greeted = false
    private var sessionDue: DispatchWorkItem?
    /// in the background with the session kept (background())
    private(set) var parked = false
    /// back in front with the session kept
    var onBack: (() -> Void)?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var parkEnds: DispatchWorkItem?
    /// the computer's own relay failed this many times in a row without opening: from 2, the public connection service is tried too
    /// (its host waits there meanwhile), and the pad says why
    private var relayFails = 0
    private var lastMeetTry = Date.distantPast
    private var lastLocalTry = Date.distantPast
    /// a test run: only this way in
    private static let relayOnly = ProcessInfo.processInfo.environment["BLURT_RELAY_ONLY"].flatMap { $0.isEmpty ? nil : $0 }
    /// debug builds: a local copy of the public relay (`BLURT_PUBLIC_RELAY=ws://127.0.0.1:8790`) is allowed beside the real one; a release
    /// goes only to RemotePublicRelay.addresses
    static let publicRelayTest: String? = {
        #if DEBUG
        ProcessInfo.processInfo.environment["BLURT_PUBLIC_RELAY"].flatMap { $0.isEmpty ? nil : $0 }
        #else
        nil
        #endif
    }()
    /// this phone can send its voice as Opus (the public relay's kind 9)
    static let opusHere = RemoteOpus.available
    private var pingCount = 0
    private var pendingMove: (Float, Float)?
    /// this phone's pointer instructions so far, moves and placements alike: the computer says how far it has got with each word on
    /// where its pointer is (RemoteCursor), so the pointer drawn here never jumps back to a place from before the last moves
    private(set) var pointerSeq: UInt32 = 0
    func nextPointerSeq() -> UInt32 {
        pointerSeq &+= 1
        return pointerSeq
    }
    private var pendingScroll: (Float, Float)?
    private var flusher: Timer?
    let queue = DispatchQueue(label: "blurt.remote.link", qos: .userInteractive)

    private static let macsKey = "macs.v1"

    init() {
        if let d = UserDefaults.standard.data(forKey: Self.macsKey), let m = try? JSONDecoder().decode([PairedMac].self, from: d) { macs = m }
        current = macs.first { $0.id == UserDefaults.standard.string(forKey: "currentMac") } ?? macs.first
        state = current == nil ? .unpaired : .connecting
        #if DEBUG
        if let h = Self.testHost { pretend(h) }
        // a test run: the code as the in-app scanner reads it, with no one there to answer the question a link from outside asks
        if let u = ProcessInfo.processInfo.environment["BLURT_REMOTE_PAIR"].flatMap(URL.init(string:)) {
            DispatchQueue.main.async { self.open(u, confirmed: true) }
        }
        if !Pretend.displays.isEmpty { pretend(displays: Pretend.displays, shown: Pretend.displays.first?.id) }
        if Pretend.transfers != nil, let m = current {
            hostFeatures = [RemoteFeature.files, RemoteFeature.resume, RemoteFeature.clipboard]
            Outbox.target = Outbox.Target(id: m.id, name: m.title)
            DispatchQueue.main.async { Pretend.fillTransfers(peer: m.title) }
        }
        // the pad's card when the public connection service couldn't carry the session, with no computer: =nodirect | =busy
        if let a = ProcessInfo.processInfo.environment["BLURT_REMOTE_TEST_AWAY"] {
            macs = [PairedMac(id: "test-mac", deviceID: "test-2", name: "MacBook Pro", port: 0, addresses: [], relayAddress: RemoteRelay.goBetween)]
            current = macs.first
            away = a == "busy" ? .busy : .noDirect
            state = .unreachable
            testAway = true
        }
        // a mobile network that keeps changing under the session, as a weak 5G link's does: what each change starts, every this many s
        if let s = ProcessInfo.processInfo.environment["BLURT_TEST_PATH_FLAP"].flatMap(Double.init), s > 0 {
            Timer.scheduledTimer(withTimeInterval: s, repeats: true) { [weak self] _ in self?.networkChanged() }
        }
        #endif
        hostChanged()
        path.pathUpdateHandler = { [weak self] p in
            // a phone's hotspot is Wi-Fi the user is paying for
            let mobile = p.isExpensive, low = p.isConstrained, phoneNetwork = p.usesInterfaceType(.cellular)
            // the gateways too: from one Wi-Fi to another the interface is the same
            let network = p.status == .satisfied ? p.availableInterfaces.map(\.name).joined(separator: ",") + " " + p.gateways.map { "\($0)" }.joined(separator: ",") : ""
            DispatchQueue.main.async {
                guard let self else { return }
                if self.mobileData != phoneNetwork {
                    self.mobileData = phoneNetwork
                    // Wi-Fi gone with files still going: more than 100 MB left asks first
                    if phoneNetwork, self.filesLock.withLock({ self.filesChannel != nil }) { Transfers.shared.onMobileData() }
                }
                // another network may open the direct path where this one didn't
                if network != self.network {
                    let first = self.network == nil
                    self.network = network
                    self.offline = network.isEmpty
                    if !first, !network.isEmpty { self.networkChanged() }
                }
                guard mobile != self.cellular || low != self.lowData else { return }
                self.cellular = mobile
                self.lowData = low
                ScreenStream.shared.planChanged()
            }
        }
        path.start(queue: queue)
        setUpFiles()
    }

    private var network: String?
    /// this phone has no network at all
    @Published private(set) var offline = false

    /// Wi-Fi came, went or became another one. What didn't work on the last network may on this one, and what was being tried goes out of
    /// an interface that's gone: start over now. A session in hand is asked to prove itself instead.
    private func networkChanged() {
        askAgain(asked: true)
        guard active, current != nil else { return }
        if channel != nil {
            prove()
            // the same network may be back: looked for now, not in 10 s
            lastLocalTry = .distantPast
        } else if state == .connecting || state == .unreachable {
            firstAttempt = nil
            cancelAttempts()
            connect()
        }
    }

    /// What was held against the ways in is put aside: the user came back, asked again, or changed networks. The go-between's refusal is
    /// waited out only as long as its own rate limit, as killing and opening the app would.
    private func askAgain(asked: Bool) {
        noDirectTimes = 0
        refused = false
        relayEnds = 0
        relayNotBefore = .distantPast
        if away == .noDirect || away == .relayDown { away = nil }
        meetQuietUntil = min(meetQuietUntil, lastRefusal.addingTimeInterval(RemoteReconnect.busyFloor(asked: asked)))
    }
    private var lastRefusal = Date.distantPast

    private func stateChanged() {
        awakeScreen()
        // why it can't be reached, from its relay: asked on the way in, then now and then while it lasts
        guard state == .unreachable else {
            peeker?.invalidate()
            peeker = nil
            if state == .connected { presence = nil }
            return
        }
        guard peeker == nil else { return }
        peek()
        peeker = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.peek() }
    }

    private func peek() {
        // a service that's busy isn't asked this either
        guard active, away == nil, let m = current, let a = m.relayAddress, let key = Keychain.read(account: m.deviceID) else { return }
        RemoteRelay.peek(address: a, room: RemoteRelay.room(key: key)) { [weak self] p in
            DispatchQueue.main.async {
                guard let self, self.current?.deviceID == m.deviceID, self.state == .unreachable else { return }
                self.presence = p
                // it's there now: no need to wait out the pace
                if p?.host == true, Date() < self.relayNotBefore {
                    self.relayNotBefore = .distantPast
                    self.relayEnds = 0
                }
            }
        }
    }

    /// In use the screen stays on; with nothing to use for two minutes the phone may go to sleep as it would.
    private var sleepy: DispatchWorkItem?
    private func awakeScreen() {
        sleepy?.cancel()
        sleepy = nil
        guard active else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        guard state != .connected, !waitingForMac else { return }
        let w = DispatchWorkItem { [weak self] in if self?.state != .connected { UIApplication.shared.isIdleTimerDisabled = false } }
        sleepy = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: w)
    }

    private func hostChanged() {
        let h = current?.host ?? .mac
        RemoteHost.shown = h
        if host != h { host = h }
    }

    /// Debug builds: BLURT_REMOTE_TEST_HOST=windows|linux|mac shows that computer as connected, with no connection and nothing saved, among
    /// three of mixed kinds; for looking at each one's keys in the simulator.
    private static let testHost: RemoteHost? = {
        #if DEBUG
        ProcessInfo.processInfo.environment["BLURT_REMOTE_TEST_HOST"].flatMap(RemoteHost.init(rawValue:))
        #else
        nil
        #endif
    }()

    private func pretend(_ h: RemoteHost) {
        let all = [PairedMac(id: "test-windows", deviceID: "test-1", name: "Studio PC", port: 0, addresses: [], platform: "windows"),
                   PairedMac(id: "test-mac", deviceID: "test-2", name: "MacBook Pro", port: 0, addresses: [], relayAddress: "wss://relay.example.com"),
                   PairedMac(id: "test-linux", deviceID: "test-3", name: "ubuntu-desk", port: 0, addresses: [], platform: "linux")]
        macs = all.filter { $0.host == h } + all.filter { $0.host != h }
        current = macs.first
        state = .connected
        hostFeatures = [RemoteFeature.edit]
    }

    #if DEBUG
    /// Layout work and tests: what a computer would say, through the same door
    func pretend(_ m: ToPhone) { heard(m) }
    func pretend(features: [String]?) {
        hostFeatures = Set(features ?? [])
        lacksEdit = features != nil && !canEdit
        change { $0 = EditTake() }
    }
    func pretend(state s: State) { state = s }
    /// what's said of an edit has been up long enough
    func pretendOver() { change { $0.over() } }
    /// tests: what this phone would send
    var onSend: ((ToMac) -> Void)?

    /// Layout work and render tests: displays with no computer
    func pretend(displays d: [RemoteDisplay], shown: String?, pinned: String? = nil) {
        displays = d
        shownDisplay = shown
        pinnedDisplay = pinned
    }
    #endif

    private func saveMacs() {
        guard Self.testHost == nil, !testAway else { return }
        if let d = try? JSONEncoder().encode(macs) { UserDefaults.standard.set(d, forKey: Self.macsKey) }
        UserDefaults.standard.set(current?.id, forKey: "currentMac")
    }

    // MARK: pairing

    /// A link from outside (the system Camera, or anything that can open a URL): a web page could send one too, and this
    /// phone's keys and microphone would go to whoever made it. So it asks; only the app's own scanner goes straight through.
    @Published var offered: RemotePairing?
    /// the Mac is asking its owner about the code this phone used
    @Published private(set) var waitingForMac = false
    /// the six digits the computer shows with its question: a yes there is for this iPhone only if they match
    private(set) var pairCheck: String?
    /// this iPhone's user said the digits are the same (Pair on the card): until then a key from the other end isn't taken, since anyone
    /// with a photo of the code can answer as the computer (RemoteJoinGate)
    @Published private(set) var digitsConfirmed = false
    private var gate = RemoteJoinGate()
    /// the connection the gate's question came on: a new one asks again, with new digits
    private weak var gateChannel: RemoteChannel?
    /// a pairing that didn't take, for the pad to say
    @Published private(set) var pairFailed: PairFailure?
    /// when the computer began asking about the code in hand
    private var askedAt: Date?
    /// the last pairing link typed into the sheet (an iPhone without a camera): the sheet shows it again after a failure
    var lastLink = ""
    /// A code isn't a pairing until the Mac has answered it: the Macs already paired stay as they are until then.
    private var joining: (mac: PairedMac, back: PairedMac?, since: Date)?
    /// paired again: the entry this one took over from, for the Mac to drop
    private var replacing: String?
    private var joinOpens = 0

    func openExternal(_ url: URL) { offered = RemotePairing(url: url) }

    /// The in-app scanner, or the user said yes.
    @discardableResult func open(_ url: URL, confirmed: Bool = false) -> Bool {
        guard let p = RemotePairing(url: url) else { return false }
        // a code for a Mac already here replaces it: asked first, as a link from outside is, since a code can claim any Mac's id
        if !confirmed, macs.contains(where: { $0.id == p.macID }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.offered = p }     // once the scanner has gone
            return true
        }
        pair(p)
        return true
    }

    func pair(_ p: RemotePairing) {
        guard joining?.mac.deviceID != p.deviceID, !macs.contains(where: { $0.deviceID == p.deviceID }) else { return }     // the same code, read twice
        Keychain.store(p.key, account: p.deviceID)
        let m = PairedMac(id: p.macID, deviceID: p.deviceID, name: p.macName, port: p.port, addresses: p.addresses, relayAddress: p.relay,
                          nickname: macs.first { $0.id == p.macID }?.nickname, platform: macs.first { $0.id == p.macID }?.platform)
        if let j = joining { Keychain.remove(account: j.mac.deviceID) }
        joining = (m, joining != nil ? joining!.back : current, Date())
        joinOpens = 0
        gate.reset()
        gateChannel = nil
        digitsConfirmed = false
        pairFailed = nil
        switchTo(m)
    }

    /// Why a pairing that ended without a key ended, from when: refused before the question (spent), closed while it was up (a no), or
    /// closed near the end of the computer's two minutes (nobody answered).
    static func ending(asked: Date?, now: Date = Date()) -> PairFailure.Why {
        guard let asked else { return .spent }
        return now.timeIntervalSince(asked) >= questionLife * 0.9 ? .unanswered : .declined
    }

    static func failure(_ why: PairFailure.Why, name: String, hasRelay: Bool) -> PairFailure {
        let scan = String(localized: "On \(name), open Add Device and scan the code it shows now.")
        return switch why {
        case .spent: PairFailure(why: why, title: String(localized: "This code has expired or was already used."), help: scan)
        case .declined: PairFailure(why: why, title: String(localized: "\(name) didn’t allow this iPhone."), help: scan)
        case .unanswered: PairFailure(why: why, title: String(localized: "\(name) didn’t answer in time."), help: scan)
        case .left: PairFailure(why: why, title: String(localized: "Pairing stopped when Blurt left the screen."), help: scan)
        case .unreachable:
            PairFailure(why: why, title: String(localized: "Can’t reach \(name)."),
                        help: hasRelay ? String(localized: "Make sure \(name) is on and Blurt is open there, or scan the new code.")
                            : String(localized: "Put this iPhone and the computer on the same network. To connect from anywhere, set a relay in Blurt’s Settings → Remote Control on the computer first."))
        }
    }

    /// The code in hand can't be reached yet: said, and it goes on trying; if the computer turns up and asks, its digits take this one's
    /// place, so they can be compared.
    private func joinUnreachable() {
        guard let j = joining, pairFailed == nil else { return }
        pairFailed = Self.failure(.unreachable, name: j.mac.name, hasRelay: j.mac.relayAddress != nil)
    }

    /// The pad's OK under why a pairing didn't take.
    func dismissPairFailure() { pairFailed = nil }

    /// The code never got an answer, or a refusal: back where things were, and say why, with Scan Code for a new one. Said until it's read
    /// (OK), or until the next pairing begins.
    private func joinFailed(_ why: PairFailure.Why) {
        guard let j = joining else { return }
        joining = nil
        waitingForMac = false
        digitsConfirmed = false
        gate.reset()
        gateChannel = nil
        askedAt = nil
        Keychain.remove(account: j.mac.deviceID)
        pairFailed = Self.failure(why, name: j.mac.name, hasRelay: j.mac.relayAddress != nil)
        leave()
        current = macs.first { $0.id == j.back?.id } ?? macs.first
        state = current == nil ? .unpaired : .connecting
        disconnect()
        connect()
    }

    func choose(_ m: PairedMac) {
        guard m.id != current?.id else { return }
        abandonJoin()
        switchTo(m)
    }

    private func abandonJoin() {
        if let j = joining { Keychain.remove(account: j.mac.deviceID) }
        joining = nil
        waitingForMac = false
        digitsConfirmed = false
        gate.reset()
        gateChannel = nil
        askedAt = nil
        pairFailed = nil
    }

    private func switchTo(_ m: PairedMac?) {
        leave()
        current = m
        if joining == nil { saveMacs() }
        state = m == nil ? .unpaired : Self.testHost != nil ? .connected : .connecting
        disconnect()
        connect()
    }

    /// Nothing of this Mac goes with the phone to the next: not a held key, a take, its picture or what went wrong with it.
    private func leave() {
        if dictation != .idle { send(.blurt(.dictationCancel)) }
        Sticky.shared.clear()
        send(.mods([]))
        send(.releaseAll)
        ScreenStream.shared.stop()
        dictation = .idle
        live = ""
        liveFinal = ""
        front = nil
        legends = nil
        screenError = nil
        hostLocked = false
        meeting = false
        presence = nil
        unsent = ""
        displays = []
        shownDisplay = nil
        pinnedDisplay = nil
        // files queued for this computer don't go to the next one
        files.stop()
        hostFeatures = []
        lacksEdit = false
        change { $0 = EditTake() }
        refused = false
        firstAttempt = nil
        lastRelayTry = .distantPast
        away = nil
        publicOffer = nil
        publicDue?.cancel()
    }

    func rename(_ m: PairedMac, to name: String) {
        guard let n = macs.firstIndex(where: { $0.id == m.id }) else { return }
        macs[n].nickname = name.trimmingCharacters(in: .whitespaces)
        if current?.id == m.id { current = macs[n] }
        if Outbox.target?.id == m.id { Outbox.target = Outbox.Target(id: m.id, name: macs[n].title) }
        saveMacs()
    }

    /// While Settings is open: which of the paired Macs are here. Asks nothing of them.
    func watchNearby(_ on: Bool) {
        nearbyBrowser?.cancel()
        nearbyBrowser = nil
        guard on else { nearby = []; return }
        let params = NWParameters()
        params.includePeerToPeer = RemoteChannel.peerToPeer
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: RemotePairing.serviceType, domain: nil), using: params)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let ids = Set(results.compactMap { r -> String? in if case let .bonjour(t) = r.metadata { t["id"] } else { nil } })
            DispatchQueue.main.async { self?.nearby = ids }
        }
        b.start(queue: queue)
        nearbyBrowser = b
    }

    /// The computer removed this phone in a session: its key is deleted and the record kept, marked removed, so the pad and the list say
    /// so and offer a new code. Pairing again replaces the record by the computer's id.
    private func removedHere(_ m: PairedMac) {
        Keychain.remove(account: m.deviceID)
        if let n = macs.firstIndex(where: { $0.id == m.id && $0.deviceID == m.deviceID }) {
            macs[n].removed = true
            if current?.id == m.id { current = macs[n] }
            saveMacs()
        }
        state = .forgotten
        disconnect()
    }

    func forget(_ m: PairedMac) {
        if current?.id == m.id, state == .connected { send(.unpair) }
        Keychain.remove(account: m.deviceID)
        macs.removeAll { $0.id == m.id }
        if Outbox.target?.id == m.id { Outbox.target = nil }
        if current?.id == m.id {
            abandonJoin()
            switchTo(macs.first)
        }
        saveMacs()
    }

    // MARK: app life

    func foreground() {
        let back = !active
        active = true
        joining?.since = Date()      // scanning with the Camera app, say
        awakeScreen()
        if parked {
            unpark()
            if channel != nil {
                prove()
                ScreenStream.shared.unpause()
                onBack?()
                return
            }
        }
        if back {
            firstAttempt = nil
            askAgain(asked: false)
        }
        if state != .connected, state != .replaced, state != .ended { connect() }
    }

    /// The card's Take Over or Reconnect: another phone has the computer, or its owner ended the session.
    func takeBack() {
        guard state == .replaced || state == .ended else { return }
        state = .connecting
        connect()
    }

    /// The pad's Retry, when nothing has answered for a while: the same attempts, started over now, and the pad says "connecting" again
    /// while they run. It was already trying every 3 s; this is for the moment the user has just woken the computer or started Blurt.
    func tryAgain() {
        guard active, current != nil, state == .unreachable || pairFailed?.canRetry == true else { return }
        firstAttempt = nil
        // a code that couldn't be reached: the same code once more; what went wrong is gone until it goes wrong again
        if joining != nil, pairFailed?.canRetry == true {
            pairFailed = nil
            joining?.since = Date()
        }
        askAgain(asked: true)
        state = .connecting
        cancelAttempts()
        connect()
    }

    /// Control Center or a notification over the app: let go of what's held, keep the connection.
    func leaving() { send(.releaseAll) }

    func background() {
        active = false
        sleepy?.cancel()
        Sticky.shared.clear()
        UIApplication.shared.isIdleTimerDisabled = false
        send(.releaseAll)
        // iOS stops the microphone out of sight: a take heard through it ends here with what was said, and the session stays
        if MicStream.shared.talking {
            micTaken()
            MicStream.shared.stop()
        }
        // a message answered, a code copied: back within seconds, and the session is still there (a voice note through this phone's
        // microphone ends with the session, as before)
        if Prefs.shared.staysConnected, channel != nil, state == .connected || waitingForMac, !MicStream.shared.busy, park() { return }
        left()
    }

    /// Nothing is kept: the computer hears the session end.
    private func left() {
        if waitingForMac { joinFailed(.left) }      // nobody's there to see it, and the code is spent
        disconnect()
        // another phone has the Mac: coming back doesn't take it from them, a touch does
        if current != nil, state != .replaced, state != .ended { state = .connecting }
    }

    /// The session stays while iOS lets the app run on: nothing held, no picture, only the pings. False: iOS won't.
    private func park() -> Bool {
        let app = UIApplication.shared
        backgroundTask = app.beginBackgroundTask(withName: "session") { [weak self] in self?.parkOver() }
        guard backgroundTask != .invalid else { return false }
        parked = true
        ScreenStream.shared.pause()
        let w = DispatchWorkItem { [weak self] in self?.parkOver() }
        parkEnds = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1, min(RemoteReconnect.keepInBackground, app.backgroundTimeRemaining - 4)), execute: w)
        return true
    }

    /// Long enough: the session is ended in words, not left for the computer to find dead.
    private func parkOver() {
        guard parked else { return }
        left()
        // the goodbye has to leave the phone before iOS stops the app
        let t = backgroundTask
        backgroundTask = .invalid
        unpark()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { UIApplication.shared.endBackgroundTask(t) }
    }

    private func unpark() {
        parked = false
        parkEnds?.cancel()
        parkEnds = nil
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
        backgroundTask = .invalid
    }

    /// The session in hand may have died unseen (the app was out of sight, the network changed): it answers soon, or it's started over.
    /// Never later than it would have been: a weak mobile link that says it changed every second or two kept a stalled one for ever.
    private func prove() {
        guard let c = channel else { return }
        lastPong = Date(timeIntervalSinceReferenceDate: RemoteReconnect.proving(lastPong: lastPong.timeIntervalSinceReferenceDate,
                                                                                now: Date().timeIntervalSinceReferenceDate, relay: c.isRelay))
        send(.ping(CACurrentMediaTime()))
    }

    // MARK: connecting

    /// debug builds: BLURT_REMOTE_TEST_AWAY shows that card and connects nowhere
    private var testAway = false

    private func connect() {
        guard active, Self.testHost == nil, !testAway, let mac = current, channel == nil, attempts.allSatisfy(\.isRelay) else { return }
        // replaced or ended there: nothing until the user touches this phone, whatever retry was already queued
        guard state != .replaced, state != .ended else { return }
        guard let key = Keychain.read(account: mac.deviceID) else { state = .forgotten; return }
        generation += 1
        if firstAttempt == nil { firstAttempt = Date() }
        if state == .connected || state == .unpaired { state = .connecting }
        tryLocal(mac, key)
        // the relay a moment later, so at home it's never the one that wins (with the local ways when the last session was away)
        let g0 = generation
        let wait = Self.relayOnly != nil ? 0 : RemoteReconnect.relayDelay(lastAway: lastAway)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            // a relay that has just said no isn't asked each round: its own pace (relayEnded)
            guard let self, g0 == self.generation, Date() >= self.relayNotBefore else { return }
            self.tryRelays(mac, key)
        }
        // keep trying while the app is open; say so after a while
        let g = generation
        let r = DispatchWorkItem { [weak self] in
            guard let self, self.channel == nil, self.active, g == self.generation else { return }
            // a code refused before anyone was asked has run out or was used; one that can't be reached is said, and tried on
            if let j = self.joining, !self.waitingForMac {
                if self.refused { return self.joinFailed(.spent) }
                if Date().timeIntervalSince(j.since) > 15 { self.joinUnreachable() }
            }
            // a refusal alone proves nothing, anyone on the network can send one: only if no other way in worked
            if self.refused, !self.attempts.contains(where: \.isRelay) { self.state = .forgotten }
            else if let f = self.firstAttempt, Date().timeIntervalSince(f) > RemoteReconnect.unreachableAfter(relay: mac.relayAddress != nil) || self.away != nil { self.state = .unreachable }
            // a relay attempt gets longer than a local one: it has further to go
            self.cancelAttempts(keepRelay: Date().timeIntervalSince(self.lastRelayTry) < 9)
            self.connect()
        }
        retry = r
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: r)
    }

    /// The computer's relay, and Blurt's go-between beside it when that relay is down: each unless one is already being tried. The
    /// go-between only while it isn't waiting out a refusal: a quota spent for the day doesn't come back for being asked again.
    private func tryRelays(_ mac: PairedMac, _ key: Data) {
        guard channel == nil, active, current?.deviceID == mac.deviceID else { return }
        if let address = Self.relayOnly ?? mac.relayAddress, !attempts.contains(where: { $0.isRelay && $0.relayAddress == address }),
           !RemoteRelay.isGoBetween(address) || Date() >= meetQuietUntil { tryRelay(address, mac, key) }
        if Self.relayOnly == nil, let own = mac.relayAddress, !RemoteRelay.isGoBetween(own), relayFails >= 2,
           !attempts.contains(where: { $0.relayAddress == RemoteRelay.goBetween }), Date().timeIntervalSince(lastMeetTry) > 4, Date() >= meetQuietUntil {
            lastMeetTry = Date()
            tryRelay(RemoteRelay.goBetween, mac, key)
        }
    }

    private func tryRelay(_ address: String, _ mac: PairedMac, _ key: Data) {
        guard let c = RemoteRelay.connection(address: address, room: RemoteRelay.room(key: key), role: "phone") else { return }
        lastRelayTry = Date()
        attempt(c, relay: true, mac: mac, key: key, goBetween: RemoteRelay.isGoBetween(address)).relayAddress = address
    }

    /// A relay connection ended with no session: the computer may be just coming back to its room (it has only now found the last session
    /// gone), so the next one comes soon, not at the next round.
    private func relayEnded(mac: PairedMac, key: Data) {
        guard channel == nil, active, current?.deviceID == mac.deviceID, state == .connecting || state == .unreachable else { return }
        relayEnds += 1
        relayAgain?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.tryRelays(mac, key) }
        relayAgain = w
        let wait = RemoteReconnect.relayAgain(relayEnds)
        relayNotBefore = Date().addingTimeInterval(wait)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: w)
    }
    private var relayNotBefore = Date.distantPast

    /// The addresses it was last told (the code's, then the computer's own list each session), overlay networks' among them, and Bonjour.
    /// An overlay address is a TCP connection like a local one, so it's tried the same way, with a shorter wait: away from that network
    /// (or with another VPN on, as iOS allows one at a time) it never answers.
    private func tryLocal(_ mac: PairedMac, _ key: Data) {
        guard Self.relayOnly == nil else { return }
        lastLocalTry = Date()
        for a in mac.addresses {
            guard let port = NWEndpoint.Port(rawValue: mac.port) else { continue }
            attempt(.hostPort(host: NWEndpoint.Host(a), port: port), mac: mac, key: key, timeout: RemoteOverlay.isTailscale(a) ? 1.5 : 3)
        }
        browse(mac: mac, key: key)
    }

    private func browse(mac: PairedMac, key: Data) {
        browser?.cancel()
        let params = NWParameters()
        params.includePeerToPeer = RemoteChannel.peerToPeer
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: RemotePairing.serviceType, domain: nil), using: params)
        var tried = Set<NWEndpoint>()
        b.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            for r in results {
                guard case let .bonjour(txt) = r.metadata, txt["id"] == mac.id, !tried.contains(r.endpoint) else { continue }
                tried.insert(r.endpoint)
                DispatchQueue.main.async { self.attempt(r.endpoint, mac: mac, key: key) }
            }
        }
        b.stateUpdateHandler = { [weak self] s in
            // kDNSServiceErr_PolicyDenied: the Local Network switch
            var denied: Bool?
            switch s {
            case let .waiting(.dns(e)), let .failed(.dns(e)): denied = e == -65570
            case .ready: denied = false
            default: break
            }
            guard let denied else { return }
            DispatchQueue.main.async { if self?.localDenied != denied { self?.localDenied = denied } }
        }
        b.start(queue: queue)
        browser = b
    }

    private func attempt(_ endpoint: NWEndpoint, mac: PairedMac, key: Data, timeout: Double = 3) {
        guard active, channel == nil || channel?.isRelay == true || route == .overlay else { return }
        let params = NWParameters.tcp
        params.includePeerToPeer = RemoteChannel.peerToPeer
        params.serviceClass = .interactiveVideo
        if let o = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            o.noDelay = true
            o.connectionTimeout = Int(timeout.rounded(.up))
        }
        let ch = attempt(NWConnection(to: endpoint, using: params), relay: false, mac: mac, key: key)
        // TCP's own timeout is in whole seconds: a shorter wait (an overlay address) is kept here
        if timeout < 3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self, weak ch] in
                guard let self, let ch, self.attempts.contains(where: { $0 === ch }), !ch.wasReady else { return }
                self.attempts.removeAll { $0 === ch }
                ch.close()
            }
        }
    }

    @discardableResult
    private func attempt(_ c: NWConnection, relay: Bool, mac: PairedMac, key: Data, goBetween: Bool = false, publicRelay: Bool = false) -> RemoteChannel {
        let ch = RemoteChannel(connection: c, role: .phone(PhoneHandshake(id: mac.deviceID, paired: key)), relay: relay)
        // on the go-between, nothing big goes over it from the start, and the stream moves once the direct path opens
        if goBetween { ch.enableMove() }
        ch.onOpen = { [weak self, weak ch] _ in
            guard let ch else { return }
            DispatchQueue.main.async { self?.opened(ch, mac: mac, goBetween: goBetween, publicRelay: publicRelay) }
        }
        ch.onMoved = { [weak self, weak ch] in
            DispatchQueue.main.async {
                guard let self else { return }
                // the whole session is on the direct path now: the go-between worked on this network
                if let ch, self.channel === ch, self.meeting {
                    self.meeting = false
                    self.ready(with: ch)
                }
                self.noDirectTimes = 0
                self.meetRefusals = 0
                self.away = nil
            }
        }
        ch.onControl = { [weak self, weak ch] d in
            guard let m = try? JSONDecoder().decode(ToPhone.self, from: d) else { return }
            DispatchQueue.main.async {
                // a word from a Mac no longer in hand says nothing about the one that is
                guard let self, let ch, self.channel === ch else { return }
                self.heard(m)
            }
        }
        ch.onVideo = { ScreenStream.shared.packet($0) }
        ch.onProbe = { ScreenStream.shared.probeBack($0) }
        ch.onCursor = { ScreenStream.shared.cursor($0) }
        ch.onDirect = { [weak self, weak ch] found in
            DispatchQueue.main.async {
                guard let self, let ch, self.channel === ch else { return }
                self.route = found ? .direct : .relay
                ScreenStream.shared.routeChanged()
                // a path that went quiet may come back, or another may open
                if !found, let i = self.lastInfo {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { if self.route == .relay { self.lookForDirect(i) } }
                }
            }
        }
        ch.onClose = { [weak self, weak ch] failure in
            DispatchQueue.main.async {
                guard let self else { return }
                // one let go of here (another way in won, the app left) says nothing about the relay
                let tried = self.attempts.contains { $0 === ch }
                self.attempts.removeAll { $0 === ch }
                if failure?.kind == .notPaired { self.refused = true }
                // the public relay: one go, no retry; a session there that ends starts over at the go-between (connect)
                if publicRelay {
                    guard let ch else { return }
                    // refused, closed (4001, 4011) or gone before `session`: the no-direct line
                    if self.publicTry === ch { return self.publicGaveUp(ch) }
                    guard self.channel === ch else { return }
                    // its day's budget or a session's 12 h are spent: this network still can't, said as before
                    if ch.relayClose == RemoteRelay.overBudget { self.noDirect() }
                    return self.lost()
                }
                if relay, !goBetween, let ch, tried || ch.wasReady {
                    if ch.wasReady {
                        self.relayFails = 0
                        if self.away == .relayDown { self.away = nil }
                    } else {
                        self.relayFails += 1
                        if self.relayFails >= 2, self.away == nil { self.away = .relayDown }
                    }
                }
                if goBetween, let ch { self.goBetweenEnded(ch) }
                guard let ch, self.channel === ch else {
                    if relay, tried { self.relayEnded(mac: mac, key: key) }
                    return
                }
                self.lost()
            }
        }
        attempts.append(ch)
        ch.start()
        return ch
    }

    private func opened(_ ch: RemoteChannel, mac: PairedMac, goBetween: Bool, publicRelay: Bool = false) {
        let overlay = ch.isRelay ? nil : Self.overlay(ch)
        // given up on already (5 s): nothing more of it
        if publicRelay, publicTry !== ch { return ch.close() }
        if let old = channel {
            // back on the local network: it takes over from the relay, or from an overlay network; an overlay one from the relay
            guard old.isRelay && !ch.isRelay || route == .overlay && !ch.isRelay && overlay == nil else { return ch.close() }
            channel = nil
            old.close()
            pinger?.invalidate()
            pinger = nil
        }
        attempts.removeAll { $0 === ch }
        cancelAttempts()
        channel = ch
        // a refusal on the way was someone else's: what comes next may be a drop, and it must be come back from
        if state == .forgotten { state = .connecting }
        meeting = false
        hostLocked = false
        greeted = false
        if away == .relayDown { away = nil }
        route = ch.isRelay ? .relay : overlay != nil ? .overlay : .local
        overlayIsTailscale = overlay == .tailscale
        viaGoBetween = goBetween
        viaPublicRelay = publicRelay
        // what the computer can hear is known at `session`: until then nothing of the microphone goes over the public relay
        setVoice(publicRelay ? .off(hostOutdated: false) : .pcm)
        firstAttempt = nil
        refused = false
        lastPong = Date()
        relayEnds = 0
        lastAway = ch.isRelay || overlay != nil
        // a computer that answers pings but never greets: not waited for
        sessionDue?.cancel()
        let due = DispatchWorkItem { [weak self, weak ch] in
            guard let self, let ch, self.channel === ch, !self.greeted, self.joining == nil else { return }
            self.lost()
        }
        sessionDue = due
        DispatchQueue.main.asyncAfter(deadline: .now() + RemoteReconnect.sessionDue(relay: ch.isRelay), execute: due)
        // a code that keeps getting sessions which never come to a question is being tried for digits: give up on it
        if joining != nil {
            joinOpens += 1
            if joinOpens > 3 { ch.close(); return joinFailed(.spent) }
        }
        ch.send(ToMac.hello(device: UIDevice.current.name, micOnPhone: MicStream.shared.usable, nonce: ch.nonce, features: Self.features))
        pinger = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.ping() }
    }

    private func cancelAttempts(keepRelay: Bool = false) {
        retry?.cancel()
        if !keepRelay { relayAgain?.cancel() }
        browser?.cancel()
        browser = nil
        let a = attempts.filter { !(keepRelay && $0.isRelay) }
        attempts.removeAll { x in a.contains { $0 === x } }
        a.forEach { $0.close() }
    }

    /// An overlay network's address, or a connection over a tunnel interface (ZeroTier's addresses are in no fixed range): nil for the
    /// same network.
    private static func overlay(_ ch: RemoteChannel) -> RemoteOverlay? {
        if let h = ch.remoteHost, RemoteOverlay.isTailscale(h) { return .tailscale }
        if let i = ch.interfaceName, i.hasPrefix("utun") || i.hasPrefix("ipsec") || RemoteOverlay.isOverlayInterface(i) { return .other }
        return nil
    }

    /// A go-between connection ended: say why when it's the reason away doesn't work, and leave the go-between alone for a while after a
    /// refusal (30 s, 2 min, 10 min, then hourly) instead of asking again every round. The same wait after a network that wouldn't
    /// connect directly, until the network changes or Retry.
    private func goBetweenEnded(_ ch: RemoteChannel) {
        if ch.refusedByRelay {
            // one refusal a wait, however many connections it came to
            if Date() >= meetQuietUntil { meetRefusals += 1 }
            lastRefusal = Date()
            meetQuietUntil = Date().addingTimeInterval(RemoteRelay.busyWait(meetRefusals))
            if channel == nil { away = .busy }
            return
        }
        if ch.wasReady { meetRefusals = 0; if away == .busy { away = nil } }
        if ch.relayClose == RemoteRelay.overBudget, !ch.moved { noDirect() }
    }

    /// The computer said the direct path didn't open, or the go-between couldn't carry the session: this network won't do it. Said on the
    /// pad, and the go-between is left alone for 30 s (or until the network changes, or Retry).
    private func noDirect() {
        away = .noDirect
        noDirectTimes += 1
        meetQuietUntil = max(meetQuietUntil, Date().addingTimeInterval(RemoteRelay.busyWait(noDirectTimes)))
    }

    // MARK: Blurt's public relay (docs/design/remote-go-between.md §The public relay)

    /// what this phone says it can do in its hello
    static var features: [String] {
        [RemoteFeature.move, RemoteFeature.files, RemoteFeature.resume, RemoteFeature.publicRelay] + (opusHere ? [RemoteFeature.opus] : [])
    }

    /// `publicRelay` holds for 10 s: a `noDirect` later than that isn't its
    static func offerFresh(_ at: Date, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(at)
        return age >= 0 && age <= 10
    }

    /// `<address>/v1/<room>/phone?t=<ticket>`, or nil: only an allowed address (wss://; a debug build's local copy as it was given), and a
    /// room and ticket of base64url (the ticket's dots too) that go into the URL as they are.
    static func publicURL(address: String, room: String, ticket: String, testing: String?) -> URL? {
        guard RemotePublicRelay.allowed(address, testing: testing), address.hasPrefix("wss://") || address == testing else { return nil }
        let b64 = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        guard (16...64).contains(room.count), room.allSatisfy(b64.contains),
              (1...256).contains(ticket.count), ticket.allSatisfy({ b64.contains($0) || $0 == "." }) else { return nil }
        return URL(string: "\(address)/v1/\(room)/phone?t=\(ticket)")
    }

    /// A WebSocket to the public relay, as RemoteRelay.connection makes one to a relay, with the ticket in the query.
    private static func publicConnection(_ url: URL) -> NWConnection {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = Int(RemotePublicRelay.giveUp)
        let params = url.scheme == "wss" ? NWParameters(tls: NWProtocolTLS.Options(), tcp: tcp) : NWParameters(tls: nil, tcp: tcp)
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = 1 << 21
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        return NWConnection(to: .url(url), using: params)
    }

    /// The computer sent this phone to the public relay with its `noDirect`: the go-between's session ends, and the same session is asked for
    /// there, once, with the paired key. No `session` in 5 s: the no-direct line, and the next try starts at the go-between again.
    private func goPublic(_ address: String, room: String, ticket: String) {
        guard active, let mac = current, let key = Keychain.read(account: mac.deviceID),
              let url = Self.publicURL(address: address, room: room, ticket: ticket, testing: Self.publicRelayTest) else { return noDirect() }
        // the go-between isn't asked again while this goes on
        meetQuietUntil = max(meetQuietUntil, Date().addingTimeInterval(RemotePublicRelay.giveUp + 1))
        if channel?.isRelay == true { lost() }
        lastRelayTry = Date()
        let ch = attempt(Self.publicConnection(url), relay: true, mac: mac, key: key, publicRelay: true)
        ch.relayAddress = address
        publicTry = ch
        publicDue?.cancel()
        let w = DispatchWorkItem { [weak self, weak ch] in
            guard let self, let ch, self.publicTry === ch else { return }
            self.publicGaveUp(ch)
        }
        publicDue = w
        DispatchQueue.main.asyncAfter(deadline: .now() + RemotePublicRelay.giveUp, execute: w)
    }

    /// The public relay didn't carry the session (refused, closed, or no `session` in 5 s): said as the go-between's no-direct, at once.
    private func publicGaveUp(_ ch: RemoteChannel) {
        publicDue?.cancel()
        publicTry = nil
        attempts.removeAll { $0 === ch }
        let was = channel === ch
        ch.close()
        // another way in may have won meanwhile (the same network, the own relay back): then there's nothing to say
        if was || channel == nil { noDirect() }
        if was { lost() }
        if channel == nil, state == .connecting { state = .unreachable }
    }

    /// How this phone's voice goes in a session.
    enum Voice: Equatable {
        /// 16 kHz PCM16, frame kind 1: anywhere but the public relay
        case pcm
        /// Opus, frame kind 9: the public relay, both ends able
        case opus
        /// no microphone on this path: the computer can't hear Opus (`hostOutdated`: an older Blurt there), or this phone can't make it
        case off(hostOutdated: Bool)
    }

    /// PCM never goes over the public relay: Opus when both ends can, else nothing.
    static func voice(publicRelay: Bool, phoneOpus: Bool, hostFeatures: Set<String>) -> Voice {
        guard publicRelay else { return .pcm }
        let hostOpus = hostFeatures.contains(RemoteFeature.opus)
        // an update there helps only when this phone can make Opus; when it can't, the phone's microphone line says so
        return phoneOpus && hostOpus ? .opus : .off(hostOutdated: phoneOpus && !hostOpus)
    }

    /// the microphone can be used in the session in hand
    var voiceCarries: Bool { if case .off = voice { false } else { true } }

    /// Why the talk key does nothing on this path, for the pad to say.
    var voiceOffWords: String? {
        guard case let .off(old) = voice else { return nil }
        let name = current?.title ?? String(localized: "the computer")
        return old ? String(localized: "To use this, update Blurt on \(name).") : String(localized: "iPhone microphone unavailable")
    }

    private func setVoice(_ v: Voice) {
        audioLock.lock()
        if v != voiceNow || (v == .opus && opus == nil) {
            voiceNow = v
            opus = v == .opus ? RemoteOpusEncoder() : nil
        }
        audioLock.unlock()
        if voice != v { voice = v }
    }

    private func ping() {
        let relay = channel?.isRelay == true, moved = channel?.moved == true
        // the stream moved onto UDP: as long a wait as the relay's (a lost ping waits for its resend), but nothing there counts against a plan
        if Date().timeIntervalSince(lastPong) > RemoteReconnect.silence(relay: relay) { return lost() }
        pingCount += 1
        // over the relay, one in four: every message counts against the free plan
        if !relay || moved || pingCount % 4 == 0 { send(.ping(CACurrentMediaTime())) }
        // away, the same network (or a nearer way than an overlay network's) is looked for now and then
        if active, relay || route == .overlay, attempts.isEmpty, Date().timeIntervalSince(lastLocalTry) > 10, let mac = current, let key = Keychain.read(account: mac.deviceID) {
            tryLocal(mac, key)
        }
    }

    private func lost() {
        pinger?.invalidate()
        pinger = nil
        filesDown()
        let c = channel
        channel = nil
        c?.close()
        viaGoBetween = false
        viaPublicRelay = false
        meeting = false
        hostLocked = false
        upWaits?.cancel()
        upWaits = nil
        // the talk key is still held: the microphone goes on and what it hears waits for the session (audio)
        if heldKey == nil || parked { MicStream.shared.stop() }
        hold(heldKey != nil && !parked)
        ScreenStream.shared.connectionLost()
        dictation = .idle
        change { $0.lost() }
        sessionDue?.cancel()
        // out of sight: nothing is started from here, coming back does that
        if parked { return parkOver() }
        // the computer let go while it was asking: its owner said no, or nobody answered in its two minutes
        if waitingForMac { return joinFailed(Self.ending(asked: askedAt)) }
        guard current != nil, state != .forgotten, state != .replaced, state != .ended else { return }
        state = .connecting
        // over a relay the same network is looked for every 10 s: one of those tries may be running, and connect() starts no round beside
        // one (PR #118: the pad stayed at Reconnecting until the app was opened again)
        cancelAttempts(keepRelay: true)
        connect()
    }

    private func disconnect() {
        pinger?.invalidate()
        pinger = nil
        filesDown()
        sessionDue?.cancel()
        meeting = false
        hostLocked = false
        cancelAttempts()
        let c = channel
        channel = nil
        viaPublicRelay = false
        // over a relay in words (a WebSocket close): the app may be stopped before TCP's own goodbye gets out, and until the relay knows,
        // the computer waits on a session that's gone
        if c?.isRelay == true { c?.close(code: RemoteRelay.phoneLeft) } else { c?.close() }
        MicStream.shared.stop()
        ScreenStream.shared.connectionLost()
        change { $0.lost() }
    }

    private func heard(_ m: ToPhone) {
        switch m {
        case let .session(i):
            sessionDue?.cancel()
            greeted = true
            canControl = i.canControl
            pointerSeq = 0      // a new session: the computer has forgotten the last one's numbers too
            // its name, and what it is: a computer being paired isn't in the list yet, but its keys show already
            if var c = current, c.name != i.macName || c.platform != i.platform {
                c.name = i.macName
                c.platform = i.platform
                current = c
                if let n = macs.firstIndex(where: { $0.id == c.id && $0.deviceID == c.deviceID }) {
                    macs[n] = c
                    saveMacs()
                }
            }
            displayAspect = CGFloat(i.displayAspect)
            hostFeatures = Set(i.features ?? [])
            lacksEdit = !canEdit
            lastInfo = i
            // on the public relay: in, and how this phone's voice goes there
            if let c = channel, publicTry === c {
                publicTry = nil
                publicDue?.cancel()
            }
            setVoice(Self.voice(publicRelay: viaPublicRelay, phoneOpus: Self.opusHere, hostFeatures: hostFeatures))
            noteRelay(i.relay)
            noteAddresses(i.candidates)
            if viaGoBetween { away = nil }
            if let r = replacing {
                replacing = nil
                send(.replaces(deviceID: r))
            }
            // one relay serves all of them: a Mac with none takes the one the others use
            if i.relay == nil, let a = macs.compactMap(\.relayAddress).first(where: { !RemoteRelay.isGoBetween($0) }) { send(.offerRelay(a)) }
            if let c = channel, viaGoBetween, !c.moved {
                // the host says noDirect 8 s from here if the path doesn't open; a word lost on the way isn't waited for longer
                meeting = true
                let w = DispatchWorkItem { [weak self, weak c] in
                    guard let self, let c, self.channel === c, self.meeting else { return }
                    self.lost()
                }
                sessionDue = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: w)
            } else if let c = channel {
                ready(with: c)
            }
            if channel?.isRelay == true {
                // the public relay is there because the go-between just found no direct path: not looked for again
                if ProcessInfo.processInfo.environment["BLURT_NO_DIRECT"] != "1", !viaPublicRelay { lookForDirect(i) }
            } else {
                channel?.openUDP(port: i.udpPort, session: i.udpSession)
            }
        case let .legends(l): legends = l
        case let .canControl(ok): canControl = ok
        case let .front(f):
            front = f
            change { $0.front(f.bundle) }
        case let .dictation(p):
            dictation = p
            if p == .listening { heardTake() }
            if p != .listening { level = 0 }
            if p == .idle { live = ""; liveFinal = "" }
            change { $0.phase(p, at: Date()) }
            // a session just back says idle first: the talk key is still down, and its take is about to begin again
            if p == .listening || !isHolding { MicStream.shared.macPhase(p) }
        case let .live(c, p): liveFinal = c; live = p
        case let .listen(on):
            // a voice note started from here is heard through this phone, as the talk key is
            if on {
                // couldn't have the microphone (a call has it): the Mac hears this note with its own. The setting stays as
                // it was, so the next note tries the phone again
                if !MicStream.shared.usable || !voiceCarries || !MicStream.shared.start(for: .note) {
                    send(.setMicOnPhone(false))
                    send(.setMicOnPhone(MicStream.shared.usable))
                    send(.hud(String(localized: "iPhone microphone unavailable")))
                }
            } else {
                MicStream.shared.stop(for: .note)
            }
        case let .level(l): level = l
        case let .typed(t): if canEdit { change { $0.typed(t, at: Date()) } }
        case let .edited(o, n, t):
            // it never came to listening: the microphone opened for it has nothing to hear
            if edit.waiting, !isHolding { MicStream.shared.stop(for: .talk) }
            change { $0.edited(o, changes: n, text: t, at: Date()) }
        case let .notice(t):
            var edits = false
            change { edits = $0.notice(t, at: Date()) }
            if !edits { notice = t }
        case let .pong(t):
            lastPong = Date()
            rtt = CACurrentMediaTime() - t
            Self.rttLock.lock(); Self.rttShared = rtt ?? 0.01; Self.rttLock.unlock()
        case .udpOK:
            channel?.udpConfirmed()
            #if DEBUG
            DisplayTest.run()
            #endif
            if let t = ProcessInfo.processInfo.environment["BLURT_SCREEN_TEST"], !testRan {
                testRan = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { ScreenTest.run(target: t) }
            }
        case let .clock(phone, mac): ScreenStream.shared.clock(phone: phone, mac: mac)
        case let .screenFailed(why):
            // the public relay has no room for a picture now: still wanted, and the computer starts it by itself once there is
            if why != RemotePublicRelay.busy { ScreenStream.shared.stop() }
            screenError = why
        case let .screenView(w, h, codec, display, features):
            if screenError == RemotePublicRelay.busy { screenError = nil }
            shownDisplay = display
            ScreenStream.shared.source(CGSize(width: w, height: h), codec: codec, display: display, features: features)
        case let .displays(list):
            displays = list
            if let p = pinnedDisplay, !list.contains(where: { $0.id == p }) { pinnedDisplay = nil }     // unplugged: the computer follows again
        case let .cursorShape(png, hx, hy, w, h):
            ScreenStream.shared.shape(png, hot: CGPoint(x: hx, y: hy), size: CGSize(width: w, height: h))
        case let .relay(a): noteRelay(a)
        case .pairingWaits:
            guard joining != nil else { return }
            gateOn(channel)
            gate.pairingWaits()
            digitsConfirmed = false
            pairCheck = channel?.check
            waitingForMac = true
            askedAt = Date()
            // the computer asks now, whatever was said before (it may have turned up after "Can't reach"): the digits take its place
            pairFailed = nil
            let d = joining?.mac.deviceID
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.questionLife) { [weak self] in
                if let self, self.waitingForMac, self.joining?.mac.deviceID == d { self.joinFailed(.unanswered) }
            }
        case let .newKey(k):
            guard current != nil else { return }
            if joining != nil {
                // only after the question, and this side's yes to the same digits: held until then, dropped with no question
                gateOn(channel)
                guard let k = gate.newKey(k) else { return }
                return keyTaken(k)
            }
            keyTaken(k)
        case .removed:
            // said in a session it had opened, so it's so: the key goes, and the list says Removed until it's paired again. A refused
            // key with no session (anyone on the network can send one) only says so, the key kept (`refused` → `.forgotten`)
            if let c = current { removedHere(c) }
        case .replaced:
            state = .replaced
            disconnect()
        case .ended:
            state = .ended
            disconnect()
        case .fileProgress, .fileSaved, .fileFailed:
            if let a = m.fileAnswer { files.heard(a) }
        case .fileBegin, .fileChunk, .fileEnd:
            if let o = m.fileOut { fileIn(o) }
        case let .clipboardNone(why): Transfers.shared.clipNone(why)
        case let .publicRelay(address, room, ticket):
            // only Blurt's own relay (a debug build's local copy too), in words that make a URL as they are
            guard Self.publicURL(address: address, room: room, ticket: ticket, testing: Self.publicRelayTest) != nil else { return }
            publicOffer = (address, room, ticket, Date())
        case .noDirect:
            if let o = publicOffer, Self.offerFresh(o.at) {
                publicOffer = nil
                return goPublic(o.address, room: o.room, ticket: o.ticket)
            }
            noDirect()
        case .streamMoved: break      // the channel reads it itself
        // the answer to Get Copied Items (a phone isn't a viewer, so the host sends it no other)
        case let .clipboard(t): Transfers.shared.clipText(t)
        case let .screenLocked(on): hostLocked = on
        }
    }

    /// The joining connection's gate: a new connection starts it over.
    private func gateOn(_ c: RemoteChannel?) {
        guard gateChannel !== c else { return }
        gate.reset()
        gateChannel = c
        digitsConfirmed = false
    }

    /// The card's Pair: the digits here are the same as the computer's. Its yes, if it came first, completes the pairing now.
    func confirmDigits() {
        guard joining != nil, waitingForMac, gateChannel === channel, gate.canConfirm else { return }
        digitsConfirmed = true
        if let k = gate.confirm() { keyTaken(k) }
    }

    /// The card's Cancel while the digits are shown: back to the computer that was in hand, with nothing to say.
    func cancelJoin() {
        guard let j = joining else { return }
        abandonJoin()
        Keychain.remove(account: j.mac.deviceID)
        leave()
        current = macs.first { $0.id == j.back?.id } ?? macs.first
        state = current == nil ? .unpaired : .connecting
        disconnect()
        connect()
    }

    /// The computer's key, now that it may be kept: stored, and the pairing done.
    private func keyTaken(_ k: Data) {
        guard let c = current else { return }
        Keychain.store(k, account: c.deviceID)
        if joining != nil {
            joining = nil
            waitingForMac = false
            digitsConfirmed = false
            gate.reset()
            gateChannel = nil
            askedAt = nil
            pairFailed = nil
            lastLink = ""
            if let old = macs.first(where: { $0.id == c.id }), old.deviceID != c.deviceID {
                Keychain.remove(account: old.deviceID)
                replacing = old.deviceID
            }
            macs.removeAll { $0.id == c.id }
            macs.insert(c, at: 0)
            saveMacs()
        }
        send(.keyStored)
        // paired: `session` comes next
        if let ch = channel {
            let due = DispatchWorkItem { [weak self, weak ch] in
                guard let self, let ch, self.channel === ch, !self.greeted else { return }
                self.lost()
            }
            sessionDue?.cancel()
            sessionDue = due
            DispatchQueue.main.asyncAfter(deadline: .now() + RemoteReconnect.sessionDue(relay: ch.isRelay), execute: due)
        }
    }

    private var lastInfo: RemoteSessionInfo?

    /// The picture is asked for: a lock said before may be over (one that ended while nothing was being shown isn't said).
    func pictureAsked() { if hostLocked { hostLocked = false } }

    /// The session carries everything from here: connected.
    private func ready(with c: RemoteChannel) {
        sessionDue?.cancel()
        state = .connected
        filesUp(c)
        // a new session: the computer has forgotten the last one's held keys, and stopped its picture
        if parked { ScreenStream.shared.pause() } else { ScreenStream.shared.resume() }
        send(.mods(Sticky.shared.held))
        if let k = heldKey, k == .talk || canEdit {
            // the microphone was let go of (or never had): it's opened again for the key still down
            if MicStream.shared.usable { MicStream.shared.start() }
            downAt = Date()
            if k == .edit { change { $0.pressed(true, at: Date()) } }
            send(k.message(down: true))
        }
    }

    /// The computer's own addresses, as it listed them this session: the private and overlay ones are kept to try next time, newest first.
    private func noteAddresses(_ list: [RemoteCandidate]) {
        let keep = list.map(\.host).filter(RemoteOverlay.worthTrying)
        guard !keep.isEmpty, var c = current, let n = macs.firstIndex(where: { $0.id == c.id && $0.deviceID == c.deviceID }) else { return }
        var seen = Set<String>()
        let next = Array((keep + c.addresses).filter { seen.insert($0).inserted }.prefix(8))
        guard next != c.addresses else { return }
        c.addresses = next
        macs[n] = c
        current = c
        saveMacs()
    }

    private func noteRelay(_ typed: String?) {
        let address = typed.flatMap(RemoteRelay.address)
        guard var c = current, c.relayAddress != address, let n = macs.firstIndex(where: { $0.id == c.id }) else { return }
        c.relayAddress = address
        macs[n] = c
        current = c
        saveMacs()
    }

    /// Show this display from now on, with the pointer in its middle; nil follows the pointer again.
    func showDisplay(_ id: String?) {
        pinnedDisplay = id
        if id != nil { ScreenStream.shared.displayAsked() }
        send(.showDisplay(id))
    }

    func setAspect(_ a: CGFloat) { if abs(a - displayAspect) > 0.001 { displayAspect = a } }

    /// Trade addresses with the Mac and knock. From one fixed local port, so what STUN saw is what the Mac's packets will meet.
    private func lookForDirect(_ i: RemoteSessionInfo) {
        let port = UInt16.random(in: 50000...60000)
        RemoteSTUN.ask(from: port, queue: queue) { [weak self] found in
            guard let self else { return }
            var mine = RemoteAddresses.publicIPv6().map { RemoteCandidate(host: $0, port: port) }
            if let found { mine.append(found) }
            self.send(.candidates(mine))
            self.channel?.tryDirect(i.candidates, session: i.udpSession, localPort: port)
        }
    }

    // MARK: files and the clipboard (docs/design/remote-files.md)

    /// One sender and one receiver for the computer in hand. The sender runs on its own thread: what it reads of the session is here,
    /// behind a lock.
    private(set) var files: RemoteFileSender!
    private(set) var receiver: RemoteFileReceiver!
    private let filesLock = NSLock()
    private var filesChannel: RemoteChannel?
    /// on the public connection service, nothing big goes before the stream has moved
    private var filesNeedMove = false
    private var filesResumes = false
    /// on mobile data with more than 100 MB left to send: nothing begins and no chunk goes until the user says (an end still goes)
    private var filesHoldOut = false
    /// the receiver's key for the computer: its own id, which outlives its name
    private(set) var filesDevice: String?

    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static var caches: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0] }

    private func setUpFiles() {
        files = RemoteFileSender(send: { [weak self] o in
            guard let self, let c = self.filesLock.withLock({ () -> RemoteChannel? in
                if self.filesHoldOut, !o.isEnd { return nil }
                return self.filesChannel
            }) else { return false }
            c.send(ToMac(o))
            return true
        }, ready: { [weak self] in
            guard let self else { return false }
            return self.filesLock.withLock { !self.filesHoldOut && (self.filesChannel.map { !self.filesNeedMove || $0.moved } ?? false) }
        }, peerResumes: { [weak self] in
            guard let self else { return false }
            return self.filesLock.withLock { self.filesResumes }
        })
        // nothing to send on yet: the sender waits for a session instead of looking for one
        files.connection(up: false)
        files.onChange = { t in DispatchQueue.main.async { Transfers.shared.changed(t) } }
        receiver = RemoteFileReceiver(parts: Self.caches.appendingPathComponent("parts", isDirectory: true), folder: { Self.documents })
        receiver.onChange = { t, _ in
            if Thread.isMainThread { Transfers.shared.changed(t) } else { DispatchQueue.main.async { Transfers.shared.changed(t) } }
        }
        // on the main thread (heard is): the file is gone once this returns
        // on the files queue: read before the file goes, put on the clipboard on the main thread (only if it was asked for)
        receiver.onClip = { url, name, _ in
            guard let d = try? Data(contentsOf: url) else { return }
            DispatchQueue.main.async { Transfers.shared.clipData(d, name: name) }
        }
    }

    private func filesUp(_ c: RemoteChannel) {
        guard let m = current else { return }
        filesLock.withLock {
            filesChannel = c
            filesNeedMove = viaGoBetween
            filesResumes = hostFeatures.contains(RemoteFeature.resume)
        }
        filesDevice = m.id
        // the share extension sends to the computer last controlled
        Outbox.target = Outbox.Target(id: m.id, name: m.title)
        // back on mobile data with a lot left to send: asked first
        Transfers.shared.onMobileData()
        files.connection(up: true)
        Transfers.shared.sessionUp()
    }

    /// The session went: what was going pauses, a file coming in keeps its part an hour.
    private func filesDown() {
        let was = filesLock.withLock { () -> Bool in
            defer { filesChannel = nil }
            return filesChannel != nil
        }
        guard was else { return }
        files.connection(up: false)
        filesQueue.async { self.holds = [:] }
        if let d = filesDevice { filesQueue.async { self.receiver.suspend(device: d) } }
        Transfers.shared.sessionDown()
    }

    /// A file from the computer. A big one on mobile data waits for the user's word (Transfers.admit): it's taken, but its progress
    /// isn't said, so the computer stops a window in and waits for it (a minute) instead of giving up.
    private func fileIn(_ o: RemoteFileOut) {
        guard let device = filesDevice else { return }
        if case let .begin(i) = o, !i.clip {
            Transfers.shared.filesAnswered()
            switch Transfers.shared.admit(i) {
            case .go: break
            case .hold: filesQueue.async { self.holds[i.id] = Hold(size: i.size) }
            case .refuse: return filesQueue.async { self.answerFile(.failed(id: i.id, why: "stopped")) }
            }
        }
        feed(o, device)
    }

    /// A file from the computer held for the mobile-data question (on filesQueue): what's come of it, and its end if it all came.
    private struct Hold {
        let size: Int
        /// the receiver's first answer went (where it has the file from: 0, or what it kept from before a drop)
        var said = false
        var from = 0
        var got = 0
        var ended = false
    }
    private var holds: [String: Hold] = [:]

    /// The mobile-data answer was yes: what's written is said and the computer goes on; a file that all came is saved now.
    func releaseIncoming(_ id: String) {
        filesQueue.async { [weak self] in
            guard let self, let h = self.holds.removeValue(forKey: id), let d = self.filesDevice else { return }
            if h.ended { self.receiver.heard(.end(id: id), from: d) { a in self.answerFile(a) } }
            else { self.answerFile(.progress(id: id, bytes: h.from + h.got)) }
        }
    }

    /// Files going out wait for the mobile-data answer, or go on.
    func holdOutgoing(_ hold: Bool) {
        filesLock.withLock { filesHoldOut = hold }
        // what paused at a held chunk goes on from where the computer has it
        if !hold, filesLock.withLock({ filesChannel != nil }) { files.connection(up: true) }
    }

    /// What comes in is written off the main thread, in order: chunks, the space check and the final move.
    private let filesQueue = DispatchQueue(label: "blurt.remote.files.in", qos: .userInitiated)

    /// One message for the receiver, its answers back on the session.
    func feed(_ o: RemoteFileOut, _ device: String? = nil) {
        guard let d = device ?? filesDevice else { return }
        filesQueue.async { [weak self] in
            guard let self else { return }
            switch o {
            case let .chunk(id, data): self.holds[id]?.got += data.count
            case let .end(id):
                if let h = self.holds[id] {
                    // all of it came: saved once the answer is yes
                    if h.from + h.got >= h.size { self.holds[id]?.ended = true; return }
                    // short: the computer gave up waiting, or stopped it
                    self.holds[id] = nil
                    DispatchQueue.main.async { Transfers.shared.heldEnded(id) }
                }
            default: break
            }
            self.receiver.heard(o, from: d) { a in self.answerFile(a) }
        }
    }

    /// An answer about a file coming in, from any thread; on filesQueue, a held file's progress waits.
    private func answerFile(_ a: RemoteFileAnswer) {
        switch a {
        case let .progress(id, bytes):
            if var h = holds[id] {
                if h.said { return }
                h.said = true
                h.from = bytes
                holds[id] = h
            }
        case let .saved(id, _), let .failed(id, _):
            holds[id] = nil
        }
        filesLock.withLock { filesChannel }?.send(ToMac(a))
    }

    /// × on a file coming in: its part goes, and the computer hears `stopped`.
    func stopIncoming(_ id: String) {
        guard let d = filesDevice ?? current?.id else { return }
        filesQueue.async { [weak self] in self?.receiver.stop(id, from: d) { a in self?.answerFile(a) } }
    }

    /// Get Copied Items: the computer reads its clipboard once and answers.
    func getCopied() {
        guard ready else { return }
        send(.getClipboard)
    }

    // MARK: sending

    func send(_ m: ToMac) {
        #if DEBUG
        onSend?(m)
        #endif
        switch m {
        case let .mods(h): stickyHeld = h
        case let .key(c, down?) where c.key.isEmpty: if down { keysHeld.formUnion(c.mods) } else { keysHeld.subtract(c.mods) }
        default: if EditTake.sends(m, held: stickyHeld.union(keysHeld)) { change { $0.left() } }
        }
        if meeting, Self.isInput(m) { return }
        channel?.send(m)
    }

    /// What the user does there. On the go-between none of it goes before the direct path is open: the keys look away, and so they are.
    private static func isInput(_ m: ToMac) -> Bool {
        switch m {
        case .key, .run, .text, .button, .dragBegin, .dictationKey, .editKey, .blurt, .system, .activate, .pointerTo, .hud, .screen: true
        default: false
        }
    }

    /// The talk key held while the session isn't up (this phone taking the computer back, or just coming back to the app): it
    /// starts dictation once the session opens, if it's still held. A press already let go of stays dropped, like any key.
    /// The Edit key goes the same way.
    private var heldKey: VoiceKey?

    /// One key listens at a time: the talk key has nothing to start while an edit listens, and Edit nothing while a dictation does.
    func canPress(_ k: VoiceKey) -> Bool {
        guard heldKey == nil || heldKey == k else { return false }
        return k == .talk ? edit.step != .listening : !lacksEdit && edit.canPress(dictation)
    }

    func press(_ k: VoiceKey, down: Bool) {
        upWaits?.cancel()
        upWaits = nil
        heldKey = down ? k : nil
        if k == .edit { change { $0.pressed(down, at: Date()) } } else if down { change { $0.talkPressed() } }
        if down {
            hold(state != .connected)
            if state == .connected { send(k.message(down: true)) }
            return
        }
        // let go before the session was back: nothing of it goes, and the microphone with it
        guard state == .connected else {
            hold(false)
            return MicStream.shared.stop(for: .talk)
        }
        // just back, and the computer hasn't said it listens yet: what was kept goes first, then the key comes up. A key up at once would
        // be a tap, which starts a take with nobody holding it, and lose what was said
        if isHolding {
            MicStream.shared.stop(for: .talk)
            return upSoon(2, k)
        }
        send(k.message(down: false))
    }

    /// The card's buttons, and Cancel over the words.
    func answer(_ c: RemoteBlurtCommand) {
        change { $0.sent(c) }
        send(.blurt(c))
    }

    /// What was said of an edit goes by itself after its seconds: not unseen with the app away, nor under VoiceOver, which takes longer to reach it.
    private func change(_ f: (inout EditTake) -> Void) {
        var e = edit
        f(&e)
        guard e != edit else { return }
        let news = e.said != edit.said, moved = e.near != edit.near
        edit = e
        if news { saidGoes() }
        if moved { nearGoes() }
    }

    private func nearGoes() {
        nearEnds?.cancel()
        guard let n = edit.near else { return }
        let w = DispatchWorkItem { [weak self] in self?.change { $0.goes(at: Date()) } }
        nearEnds = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, n.timeIntervalSinceNow) + 0.05, execute: w)
    }

    /// a result's buttons are over the computer's picture, not beside it (PadViewController)
    var pictureOn = false { didSet { if pictureOn != oldValue { saidGoes() } } }

    /// A finger on the picture, with something said over it.
    func glanced() {
        guard edit.said != nil else { return }
        if case .applied? = edit.said, !pictureOn { return }        // its buttons are in nobody's way
        change { $0.glanced() }
    }

    private func saidGoes() {
        saidEnds?.cancel()
        guard let s = edit.said.flatMap({ EditTake.seconds($0, picture: pictureOn) }) else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard UIApplication.shared.applicationState != .background, !UIAccessibility.isVoiceOverRunning, !self.edit.waiting else { return self.saidGoes() }
            self.change { $0.over() }
        }
        saidEnds = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }

    /// The microphone was taken mid-take: the take ends there with what was said, held or hands-free.
    func micTaken() {
        if let k = heldKey { return press(k, down: false) }
        guard state == .connected, dictation == .listening else { return }
        let k: VoiceKey = edit.step == .listening ? .edit : .talk
        send(k.message(down: true))
        send(k.message(down: false))
    }

    /// The computer listens: what the microphone heard while the session was away goes first, in order.
    private func heardTake() {
        audioLock.lock()
        if holding {
            holding = false
            heldAudio.take().forEach { sendVoice($0) }
        }
        audioLock.unlock()
        // let go meanwhile: up once the computer counts it as held, not a tap
        if upWaits != nil { upSoon(max(0, 0.6 - Date().timeIntervalSince(downAt)), upKey) }
    }

    /// when the key went down there again, and the key up that waits for what was kept
    private var downAt = Date.distantPast
    private var upWaits: DispatchWorkItem?
    private var upKey = VoiceKey.talk
    private func upSoon(_ s: Double, _ k: VoiceKey) {
        upWaits?.cancel()
        upKey = k
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.upWaits = nil
            self.hold(false)        // it never listened: nothing to send
            self.send(k.message(down: false))
        }
        upWaits = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }

    /// From a drop with the talk key held until the computer says it listens again, what the microphone hears is kept.
    private func hold(_ on: Bool) {
        audioLock.lock()
        holding = on
        heldAudio.clear()
        audioLock.unlock()
    }
    private var isHolding: Bool {
        audioLock.lock()
        defer { audioLock.unlock() }
        return holding
    }
    private let audioLock = NSLock()
    private var holding = false
    private var heldAudio = HeldAudio()

    /// Words typed on the phone's keyboard. With no session they're kept, not lost and not sent by themselves: by the time it's back they
    /// might land in another window. The pad asks.
    func type(_ t: String) {
        if ready { return send(.text(t)) }
        unsent = String((unsent + t).suffix(4000))
    }
    func sendUnsent() {
        // gone again while it was asked about: kept, and asked once more
        guard ready, !unsent.isEmpty else { return }
        send(.text(unsent))
        unsent = ""
    }
    func dropUnsent() { unsent = "" }

    /// `inOrder`: behind what was sent before it, as a scroll right after the pointer was placed must be
    func pointer(_ p: RemotePointerPacket, inOrder: Bool = false) {
        guard !meeting else { return }
        var p = p
        if case let .move(x, y, _) = p { p = .move(dx: x, dy: y, seq: nextPointerSeq()) }
        // over the relay every message counts: 30 a second is plenty, and it's already no place for a fine stroke
        guard route == .relay else { return channel?.sendPointer(p, inOrder: inOrder) ?? () }
        switch p {
        case let .move(x, y, _):
            pendingMove = ((pendingMove?.0 ?? 0) + x, (pendingMove?.1 ?? 0) + y)
        case let .scroll(x, y, .changed):
            pendingScroll = ((pendingScroll?.0 ?? 0) + x, (pendingScroll?.1 ?? 0) + y)
        default:
            flush()
            return channel?.sendPointer(p) ?? ()
        }
        if flusher == nil {
            flusher = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: false) { [weak self] _ in self?.flush() }
        }
    }

    private func flush() {
        flusher?.invalidate()
        flusher = nil
        if let m = pendingMove { channel?.sendPointer(.move(dx: m.0, dy: m.1, seq: pointerSeq)) }
        if let s = pendingScroll { channel?.sendPointer(.scroll(dx: s.0, dy: s.1, phase: .changed)) }
        pendingMove = nil
        pendingScroll = nil
    }

    /// from the microphone's queue
    func audio(_ d: Data) {
        audioLock.lock()
        defer { audioLock.unlock() }
        if holding { heldAudio.add(d) } else { sendVoice(d) }
    }

    /// PCM from the microphone as this session takes it (Link.voice). With audioLock held.
    private func sendVoice(_ pcm: Data) {
        switch voiceNow {
        case .pcm: channel?.sendAudio(pcm)
        // 20 ms packets, frame kind 9, in the stream behind what went before
        case .opus: opus?.encode(pcm).forEach { channel?.sendDatagram(.opus, $0) }
        // never PCM on the public relay
        case .off: break
        }
    }
    private var voiceNow = Voice.pcm
    private var opus: RemoteOpusEncoder?
    func datagram(_ k: RemoteFrameKind, _ d: Data) { channel?.sendDatagram(k, d) }
    /// the last round trip, from any thread (the picture's receiver waits a few of these for a piece sent again)
    static var rttNow: Double { rttLock.lock(); defer { rttLock.unlock() }; return rttShared }
    static let rttLock = NSLock()
    nonisolated(unsafe) static var rttShared = 0.01
    var ready: Bool {
        #if DEBUG
        if Pretend.transfers != nil { return state == .connected }
        #endif
        return channel != nil && state == .connected
    }
}

/// What the microphone heard while the session was away, the last ten seconds of it.
struct HeldAudio {
    static let most = 10 * 32_000      // 16 kHz PCM16
    private var pieces: [Data] = []
    private var bytes = 0

    mutating func add(_ d: Data) {
        pieces.append(d)
        bytes += d.count
        while bytes > Self.most, !pieces.isEmpty { bytes -= pieces.removeFirst().count }
    }

    mutating func take() -> [Data] {
        defer { clear() }
        return pieces
    }

    mutating func clear() {
        pieces = []
        bytes = 0
    }
}

enum Keychain {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "dev.blurt.remote", kSecAttrAccount as String: account]
    }

    static func store(_ key: Data, account: String) {
        SecItemDelete(query(account) as CFDictionary)
        var q = query(account)
        q[kSecValueData as String] = key
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func read(account: String) -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    static func remove(account: String) { SecItemDelete(query(account) as CFDictionary) }
}

private extension RemoteFileOut {
    var isEnd: Bool { if case .end = self { return true }; return false }
}
