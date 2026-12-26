// The first run's keyboard (Onboarding.swift, docs/design/system.md §3.4): the website's six keys, drawn once here, on
// the first step and the last. The user presses the real key and the drawn one goes down with it.
//   KeyboardArt     the picture (Resources/Keyboard, rendered by assets/brand/keyboard): the board with blank keys, each
//                   key half way and all the way down, and where every face is (keyboard.json, in the picture's
//                   pixels). What is printed on the keys is not in the picture: it is the user's own shortcuts, in
//                   their language, drawn on the faces (BlurtCore QuadMap)
//   KeyboardModel   what the page follows: the real dictation key (Dictation.keyDidMove), the other shortcuts — while
//                   the page is in front they say here what they do and do nothing else (`takes`), but ⌥R and ⌥V end the
//                   recording or the voice note that runs —, and the take that
//                   listens: its time, its level, its words (they show in the page's field, where they will land,
//                   instead of under the island)
//   KeyboardView    the picture with its letters, the small screen's two lines, a click on a drawn key = its key
// `explainsOnly`: nothing on this Mac can recognise speech yet (a first run before the speech model). The key then only
// moves: the mic stays closed, macOS isn't asked for it, and no toast says what the next steps are about to set up.
import AppKit
import SwiftUI
import BlurtCore

struct KeyboardArt {
    struct Key { let top, pressed: [CGPoint]; let box: CGRect }
    let size: CGSize
    let screen: [CGPoint]
    let keys: [String: Key]

    /// nil in a bundle without the pictures: the page is then its words alone.
    static let shared: KeyboardArt? = load()

    private static func load() -> KeyboardArt? {
        guard let url = Bundle.main.url(forResource: "keyboard", withExtension: "json", subdirectory: "Keyboard"),
              let raw = (try? Data(contentsOf: url)).flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }),
              let size = raw["size"] as? [Double], size.count == 2, let keys = raw["keys"] as? [String: [String: Any]] else { return nil }
        let quad = { (v: Any?) in (v as? [[Double]] ?? []).map { CGPoint(x: $0[0], y: $0[1]) } }
        return KeyboardArt(size: CGSize(width: size[0], height: size[1]), screen: quad(raw["screen"]), keys: keys.mapValues {
            let b = $0["box"] as? [Double] ?? [0, 0, 0, 0]
            return Key(top: quad($0["top"]), pressed: quad($0["pressed"]), box: CGRect(x: b[0], y: b[1], width: b[2], height: b[3]))
        })
    }

    private static var cache: [String: NSImage] = [:]
    @MainActor static func image(_ name: String) -> NSImage? {
        if let i = cache[name] { return i }
        guard let url = Bundle.main.url(forResource: name, withExtension: "heic", subdirectory: "Keyboard"), let i = NSImage(contentsOf: url) else { return nil }
        cache[name] = i
        return i
    }
}

/// The page's keys: the drawn cap (its name in the picture) and what it does; nil = dictation.
enum KeyboardKey: String, CaseIterable {
    case fn, snap = "A", voice = "V", text = "C", translate = "T", record = "R"

    var action: HotAction? {
        switch self {
        case .fn: return nil
        case .snap: return .snap
        case .voice: return .voice
        case .text: return .text
        case .translate: return .translateText
        case .record: return .toggleRecord
        }
    }
    static func of(_ a: HotAction) -> KeyboardKey? { allCases.first { $0.action == a } }

    var name: String {
        switch self {
        case .fn: return T("home.key.dictation")
        case .snap: return T("home.key.snap")
        case .voice: return T("home.key.voice")
        case .text: return T("home.key.text")
        case .translate: return T("home.key.translate")
        case .record: return T("home.key.record")
        }
    }
    /// What it does, in a sentence or two.
    var what: String {
        switch self {
        case .fn: return ""
        case .snap: return T("onboarding.keys.snap")
        case .voice: return T("onboarding.keys.voice")
        case .text: return T("onboarding.keys.text")
        case .translate: return T("onboarding.keys.translate")
        case .record: return T("onboarding.keys.record")
        }
    }
    /// Its shortcut, one string a key ("⌥", "A"); empty when none is set.
    var caps: [String] { action.map { KeyCaps.split(hk($0)) } ?? Dictation.keyCaps }
}

@MainActor
final class KeyboardModel: ObservableObject {
    /// How far each key is down: 0, 40 or 100 (the picture's three stages).
    @Published private(set) var depth: [KeyboardKey: Int] = [:]
    private var goal: [KeyboardKey: Int] = [:]
    /// The key the page explains; `.fn` = dictation, the page itself.
    @Published var shown = KeyboardKey.fn
    @Published private(set) var listening = false
    @Published private(set) var elapsed = 0
    @Published private(set) var levels: [Float] = []
    @Published private(set) var words = ""
    @Published private(set) var pending = ""
    /// The dictation key went down here once (the first step may ask macOS for its language files then).
    var onDictationKey: () -> Void = {}

    /// The page in front now.
    private(set) static weak var active: KeyboardModel?
    private static var inFront: KeyboardModel? {
        guard let m = active, NSApp.isActive, Onboarding.shared.isKey else { return nil }
        return m
    }
    /// The page can't hear yet: the dictation key only moves (Dictation's arm and start ask).
    var explainsOnly = false
    static var holdsDictation: Bool { inFront?.explainsOnly ?? false }

    /// A shortcut fired with the page in front: it says what it does, and nothing is captured. True when taken (not when it
    /// ends the recording or the voice note that runs now: OnboardingFlow.explains).
    static func takes(_ a: HotAction) -> Bool {
        guard let m = inFront, let k = KeyboardKey.of(a),
              OnboardingFlow.explains(a, recording: appDelegate?.rec != nil, voiceNote: VoiceInput.shared.active) else { return false }
        emit(["event": "onboarding_key", "action": a.rawValue])
        m.tap(k)
        return true
    }

    private var observer: NSObjectProtocol?
    private var timer: Timer?

    func start() {
        KeyboardModel.active = self
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: Dictation.keyDidMove, object: nil, queue: .main) { [weak self] n in
            let down = n.userInfo?["down"] as? Bool ?? false
            MainActor.assumeIsolated {
                guard let self = self else { return }
                self.set(.fn, down: down)
                if down { self.shown = .fn; self.onDictationKey() }
            }
        }
        LiveTranscript.shared.elsewhere = { [weak self] words, pending in
            MainActor.assumeIsolated {
                guard let self = self, KeyboardModel.inFront === self else { return false }
                if self.words != words { self.words = words }
                if self.pending != pending { self.pending = pending }
                return true
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
    }

    func stop() {
        if KeyboardModel.active === self { KeyboardModel.active = nil; LiveTranscript.shared.elsewhere = nil }
        if let o = observer { NotificationCenter.default.removeObserver(o); observer = nil }
        timer?.invalidate()
        timer = nil
        depth = [:]
        goal = [:]
        shown = .fn             // the next step starts on dictation
    }

    private func follow() {
        let d = Dictation.shared, on = testListening ?? d.listening
        if on != listening {
            listening = on
            if on { words = ""; pending = ""; shown = .fn }
        }
        guard on else { return }
        let s = Int(d.elapsed)
        if s != elapsed, testListening == nil { elapsed = s }
        if testListening == nil { levels = Array(d.levels.suffix(6)) }
    }

    // MARK: the keys

    /// The real key's stroke, or a click on the drawn one: down, then up.
    func tap(_ k: KeyboardKey) {
        guard !listening || k == .fn else { return }
        if k != .fn || Dictation.enabled { shown = k }      // (with Dictation off its key says nothing here)
        set(k, down: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in self?.set(k, down: false) }
    }

    func set(_ k: KeyboardKey, down: Bool) {
        let want = down ? 100 : 0
        guard goal[k] ?? 0 != want else { return }
        goal[k] = want
        guard !reduceMotion else { depth[k] = want; return }
        depth[k] = 40
        // (to where it is going by then: a stroke shorter than this must not leave it down)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.045) { [weak self] in
            guard let self = self else { return }
            self.depth[k] = self.goal[k] ?? 0
        }
    }

    // MARK: tests

    private var testListening: Bool?
    /// `onboarding key A [hold]` · `onboarding listen WORDS|PENDING` · `onboarding listen off`
    func test(_ a: [String]) {
        switch a.first {
        case "key":
            guard let k = KeyboardKey(rawValue: a.count > 1 ? a[1] : "") else { return }
            KeyboardKey.allCases.filter { $0 != k }.forEach { set($0, down: false) }
            if a.last == "hold" { shown = k; set(k, down: true) } else { tap(k) }
        case "listen":
            let said = a.dropFirst().joined(separator: " ")
            testListening = said == "off" ? nil : true
            follow()
            guard said != "off" else { return }
            let p = said.components(separatedBy: "|")
            words = p[0]; pending = p.count > 1 ? p[1] : ""
            elapsed = 4
            levels = [0.25, 0.5, 0.8, 0.65, 0.4, 0.2]
        default: break
        }
    }
}

struct KeyboardView: View {
    @ObservedObject var m: KeyboardModel
    /// The small screen's two lines.
    var label: String
    var line: String
    var width: CGFloat

    /// The faces as they are drawn on: the letters' own sizes, set by eye on the render.
    private static let cap = CGSize(width: 100, height: 100), bar = CGSize(width: 330, height: 100), screen = CGSize(width: 688, height: 110)

    var body: some View {
        if let art = KeyboardArt.shared, let board = KeyboardArt.image("keyboard") {
            let scale = width / art.size.width
            ZStack(alignment: .topLeading) {
                Image(nsImage: board).resizable().interpolation(.high)
                    .frame(width: width, height: art.size.height * scale)
                ForEach(KeyboardKey.allCases, id: \.self) { k in
                    if let g = art.keys[k.rawValue] {
                        let d = m.depth[k] ?? 0
                        if d > 0, let i = KeyboardArt.image("key-\(k.rawValue)-\(d)") {
                            Image(nsImage: i).resizable().interpolation(.high)
                                .frame(width: g.box.width * scale, height: g.box.height * scale)
                                .offset(x: g.box.minX * scale, y: g.box.minY * scale)
                        }
                        let at = zip(g.top, g.pressed).map { t, p in
                            CGPoint(x: (t.x + (p.x - t.x) * CGFloat(d) / 100) * scale, y: (t.y + (p.y - t.y) * CGFloat(d) / 100) * scale)
                        }
                        KeyboardLegend(key: k)
                            .frame(width: (k == .fn ? Self.bar : Self.cap).width, height: 100)
                            .onFace(k == .fn ? Self.bar : Self.cap, at)
                        // the drawn key as a button: a click is the key's own press
                        Button { press(k) } label: { Color.clear.contentShape(Quad(points: at)) }
                            .buttonStyle(.plain)
                            .contentShape(Quad(points: at))
                            .accessibilityLabel(([k.caps.joined()] + [k.name]).filter { !$0.isEmpty }.joined(separator: " "))
                            .accessibilityHint(k.what)
                            .accessibilityIdentifier("drawn-key")
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(label).font(.system(size: 26, weight: .bold)).foregroundStyle(Color(nsColor: BrandColor.srgb(0x61DBBD)))
                    Text(line).font(.system(size: 40, weight: .semibold).monospacedDigit()).foregroundStyle(.white)
                }
                .lineLimit(1)
                .padding(.horizontal, 40)
                .frame(width: Self.screen.width, height: Self.screen.height, alignment: .leading)
                .onFace(Self.screen, art.screen.map { CGPoint(x: $0.x * scale, y: $0.y * scale) })
                .accessibilityHidden(true)
            }
            .frame(width: width, height: art.size.height * scale, alignment: .topLeading)
        }
    }

    /// The dictation key starts and ends a take as the real one does, where the page can hear; the others explain.
    private func press(_ k: KeyboardKey) {
        m.tap(k)
        guard k == .fn else { return }
        m.onDictationKey()
        if !m.explainsOnly { Dictation.shared.toggle() }
    }
}

/// What is printed on a key: its shortcut over its name; on the long key, side by side.
private struct KeyboardLegend: View {
    var key: KeyboardKey

    var body: some View {
        let ink = key == .record ? Color.white : Color(nsColor: BrandColor.srgb(0x10201C))
        let caps = Text(key.caps.joined()).font(.system(size: key == .fn ? 34 : 30, weight: .bold))
        let name = Text(key.name)
        Group {
            if key == .fn {
                HStack(alignment: .firstTextBaseline) {
                    caps
                    Spacer(minLength: 8)
                    name.font(.system(size: 30, weight: .semibold))
                }
                .padding(.horizontal, 26)
            } else {
                VStack(spacing: 1) {
                    if !key.caps.isEmpty { caps }
                    name.font(.system(size: 19, weight: .semibold)).minimumScaleFactor(0.6)
                }
                .padding(.horizontal, 15)       // clear of the key's rounded shoulder ("Translate")
            }
        }
        .lineLimit(1)
        .foregroundStyle(ink)
        .accessibilityHidden(true)
    }
}

private struct Quad: Shape {
    var points: [CGPoint]
    func path(in rect: CGRect) -> Path { Path { p in if let f = points.first { p.move(to: f); points.dropFirst().forEach { p.addLine(to: $0) }; p.closeSubpath() } } }
}

private extension View {
    /// Laid on a face of the picture: `quad` in the picture's own points, from its top left.
    @ViewBuilder func onFace(_ size: CGSize, _ quad: [CGPoint]) -> some View {
        if let q = QuadMap(from: size, to: quad) {
            var t = ProjectionTransform()
            let _ = (t.m11 = q.a, t.m12 = q.d, t.m13 = q.g, t.m21 = q.b, t.m22 = q.e, t.m23 = q.h, t.m31 = q.c, t.m32 = q.f, t.m33 = 1)
            projectionEffect(t)
        }
    }
}

/// The step as the keyboard draws it: a headline, a line or two, the field the words land in (or how far the speech
/// model has come), a hint, the picture. What it says comes from Onboarding.swift.
struct KeyboardPage<Middle: View>: View {
    @ObservedObject var m: KeyboardModel
    var title: String
    var detail: String
    var hint: String?
    var screen: (label: String, line: String)
    /// Set up: the other keys work in every app from here on.
    var ready = false
    /// The step where a cloud model can be added is still to come.
    var later = false
    @ViewBuilder var middle: Middle

    static var art: CGFloat { 496 }

    var body: some View {
        let key = m.shown
        ZStack(alignment: .topLeading) {
            let on = m.listening ? (T("home.key.dictation"), String(format: "%d:%02d", m.elapsed / 60, m.elapsed % 60))
                : key == .fn ? screen : (key.caps.joined(), key.name)
            KeyboardView(m: m, label: on.0, line: on.1, width: Self.art)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.bottom, 64).padding(.trailing, 22)          // clear of the footer's button; off the window's edge
            VStack(alignment: .leading, spacing: 0) {
                // the shortcut after its name, so the headline stays where it is from key to key; its caps as on the
                // drawn keys, ⌥ white too
                HStack(alignment: .center, spacing: 16) {
                    Text(key == .fn ? title : key.name)
                        .font(.system(size: 46, weight: .heavy)).lineSpacing(2)
                        .minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                    if key != .fn, !key.caps.isEmpty {
                        HStack(spacing: Keycaps.gap) {
                            ForEach(Array(key.caps.enumerated()), id: \.offset) { i, c in
                                KeyCaps([c], size: 20, tone: key == .record && i == key.caps.count - 1 ? .coral : .white)
                            }
                        }
                        .accessibilityElement(children: .ignore).accessibilityLabel(key.caps.joined(separator: " "))
                    }
                }
                Text(key == .fn ? detail : key.what)
                    .font(.system(size: 16)).lineSpacing(6)
                    .foregroundStyle(Color(nsColor: BrandColor.Stage.soft))
                    .padding(.top, 18)
                // the field stays where it is, under what a key says, so it keeps the keyboard's focus
                middle.padding(.top, 26).opacity(key == .fn ? 1 : 0).frame(height: key == .fn ? nil : 0, alignment: .top).clipped()
                    .accessibilityHidden(key != .fn)
                if key == .fn {
                    // (the keys it speaks of are not heard while a take listens)
                    if let h = hint { small(h).padding(.top, 18).opacity(m.listening ? 0 : 1) }
                } else {
                    small(T(key == .translate && !ScreenTextCopy.canTranslate ? (later ? "onboarding.keys.translate_later" : "onboarding.keys.translate_needs") : ready ? "onboarding.keys.works" : "onboarding.keys.only_here")).padding(.top, 26)
                    if Dictation.enabled { back.padding(.top, 22) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 392, alignment: .leading)
            .padding(.leading, 56).padding(.top, 92)
        }
        .foregroundStyle(Color(nsColor: BrandColor.Stage.ink))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { m.start() }
        .onDisappear { m.stop() }
    }

    private func small(_ s: String) -> some View {
        Text(s).font(.system(size: 13)).lineSpacing(3).foregroundStyle(Color(nsColor: BrandColor.Stage.soft))
    }

    /// "Press [fn] to go back to dictation", its key a button.
    private var back: some View {
        let mark = "\u{FFFC}", parts = T("onboarding.keys.back", mark).components(separatedBy: mark)
        return Button { m.shown = .fn } label: {
            HStack(spacing: 7) {
                if let a = parts.first?.trimmingCharacters(in: .whitespaces), !a.isEmpty { Text(a) }
                KeyCaps(Dictation.keyCaps, size: 14, tone: .mint)
                if parts.count > 1 { Text(parts[1].trimmingCharacters(in: .whitespaces)) }
            }
            .font(.system(size: 14)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// The page's field: where the words land. While a take listens, its level and its words so far stand in it.
struct KeyboardField: View {
    @ObservedObject var m: KeyboardModel
    @Binding var text: String
    var focused: FocusState<Bool>.Binding

    var body: some View {
        ZStack(alignment: .leading) {
            TextField(T("onboarding.keys.placeholder"), text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .lineLimit(1...3)
                .focused(focused)
                .opacity(m.listening ? 0 : 1)
            if m.listening {
                (Text(m.words) + Text(m.pending).foregroundColor(Color(nsColor: BrandColor.Stage.soft).opacity(0.75)))
                    .font(.system(size: 16)).lineLimit(3).truncationMode(.head)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, 44)         // the level's own column: the words stand where they will stay
        .overlay(alignment: .trailing) {
            if m.listening {
                HStack(spacing: 3) {
                    ForEach(0..<6, id: \.self) { i in
                        Capsule().fill(Color.brandInk)
                            .frame(width: 3, height: 5 + 17 * CGFloat(i < m.levels.count ? min(1, max(0, m.levels[i])) : 0))
                    }
                }
                .frame(height: 22)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: m.levels)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(width: 372, alignment: .leading).frame(minHeight: 72)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: BrandColor.Stage.field)))
        .contentShape(Rectangle())
        .onTapGesture { focused.wrappedValue = true }
    }
}
