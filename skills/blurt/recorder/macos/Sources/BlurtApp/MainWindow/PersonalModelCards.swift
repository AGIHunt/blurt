// The speaking cards (口述卡片; docs/design/personal-model.md): one at a time, large: two sentences to read aloud, and every
// fifth one something to talk about in one's own words. It takes the Dictation page over until Done
// (PersonalModelStore.focus).
//
// The take is NoteVoice's, with the microphone dictation uses (as Only my voice's passage): a pause never ends it, two
// minutes do. Started and stopped by the button, Space, or the dictation key, which Dictation hands to the page while
// the cards are in front (DictationKeySinks), so nothing is typed anywhere. Stopping saves the card (`add-card`) and goes
// on to the next one that isn't recorded; after every fifth card there is a place to stop, with the minutes so far.
// Leaving while one is being recorded (Done, another tab, another app, the window closed) saves it too; only Esc drops it.
// ← → move between cards. Test builds never open the microphone (BLURT_TEST_MIC_WAV, as every other take).
import AppKit
import SwiftUI
import BlurtCore

@MainActor
final class PersonalCardsModel: ObservableObject, DictationLabSink {
    enum Phase { case idle, starting, recording }

    @Published private(set) var cards: [PersonalModel.Card] = []
    @Published private(set) var index = 0
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var levels: [Float] = []
    @Published private(set) var elapsed = 0.0
    @Published private(set) var problem: String?
    /// a group of cards was just finished: the place to stop
    @Published private(set) var resting = false

    weak var store: PersonalModelStore?
    private var voice: NoteVoice?
    private var ticker: Timer?
    /// the next take replaces one already there: it stays on its card
    private var again = false
    /// this session's recordings, for playing them back (the script has its own copies)
    private var takes: [String: URL] = [:]
    /// cards whose recording the script is still copying: their files stay until it has
    private var saving: [String: Int] = [:]
    /// the cards are in front
    private var here = false
    private var away: [NSObjectProtocol] = []

    static let most = 120.0
    /// less talking than this is a slip of the key, not a card
    static let leastSpeech = 0.6

    var card: PersonalModel.Card? { cards.indices.contains(index) ? cards[index] : nil }
    var allRecorded: Bool { !cards.isEmpty && cards.allSatisfy { $0.seconds != nil } }
    /// The shortest of the free ones: where a minute more is won soonest.
    var shortestFree: Int? { cards.indices.filter { cards[$0].read == nil }.min { (cards[$0].seconds ?? 0) < (cards[$1].seconds ?? 0) } }
    var group: Range<Int> {
        let a = index / PersonalModel.cardGroup * PersonalModel.cardGroup
        return a..<min(cards.count, a + PersonalModel.cardGroup)
    }

    // MARK: in and out

    /// `again`: the page is shown again with the cards in front: the same card, with what was saved meanwhile.
    func enter(again: Bool = false) {
        here = true
        problem = nil
        if !again { resting = false }
        read { [weak self] in
            guard let self, !again || !self.cards.indices.contains(self.index) else { return }
            self.index = self.cards.firstIndex { $0.seconds == nil } ?? 0
        }
    }

    func leave() {
        stop()
        here = false
        for (id, u) in takes where saving[id] == nil {
            try? FileManager.default.removeItem(at: u)
            takes[id] = nil
        }
    }

    private func read(then: (() -> Void)? = nil) {
        store?.callCards(["cards", "--lang", PersonalModelStore.lang]) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let o):
                // one still being saved is recorded already, whatever this answer says
                let now = Dictionary(self.cards.filter { self.saving[$0.id] != nil }.map { ($0.id, $0.seconds) }, uniquingKeysWith: { a, _ in a })
                self.cards = (o["cards"] as? [[String: Any]] ?? []).compactMap(PersonalModel.Card.init).map { c in
                    var c = c
                    if let s = now[c.id] { c.seconds = s }
                    return c
                }
            case .failure(let f): self.problem = PersonalModelText.action(f.code)
            }
            then?()
        }
    }

    func go(_ i: Int) {
        guard phase == .idle, cards.indices.contains(i) else { return }
        store?.audio.stop()
        problem = nil
        resting = false
        index = i
    }

    func nextGroup() { go(PersonalModel.nextCard(after: index, in: cards) ?? min(index + 1, cards.count - 1)) }

    // MARK: recording

    var wantsKey: Bool {
        guard let s = store, s.visible, s.focus == .cards, !resting || phase != .idle, card != nil else { return false }
        if DictationInsert.testMode { return true }
        guard let w = MainWindowController.shared.window else { return false }
        return NSApp.isActive && w.isKeyWindow && w.attachedSheet == nil
    }
    func keyStart() { if phase == .idle { record() } }
    func keyStop() { stop() }
    func keyCancel() { cancel() }

    func toggle() { if phase == .idle { record() } else { stop() } }

    func record() {
        guard phase == .idle, !resting, let c = card else { return }
        store?.audio.stop()
        problem = nil
        again = c.seconds != nil
        levels = []
        elapsed = 0
        let v = NoteVoice(url: FileManager.default.temporaryDirectory.appendingPathComponent("blurt-card-\(UUID().uuidString).wav"))
        if DictationInsert.testMode { v.inject = Dictation.shared.testWav }
        v.builtInMic = Dictation.useBuiltInMic
        v.silenceToEnd = .infinity          // pauses are part of it
        v.noSpeechTimeout = .infinity
        v.maxLength = Self.most
        v.onLevel = { [weak self] l in Task { @MainActor in
            guard let self, self.phase == .recording else { return }
            self.levels = Array((self.levels + [l]).suffix(90))
        } }
        v.onEnd = { [weak self, weak v] _ in Task { @MainActor in
            guard let self, let v, self.voice === v else { return }
            self.stop()
        } }
        voice = v
        phase = .starting
        v.start { [weak self, weak v] ok in Task { @MainActor in
            guard let self, let v, self.voice === v else { return }
            guard ok else {
                self.cancel()
                self.problem = T("dictation.personal.cards.no_mic")
                return
            }
            self.phase = .recording
            self.watchLeaving()
        } }
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let s = self, let v = s.voice { s.elapsed = v.elapsed } }
        }
        emit(["event": "personal_model_card", "action": "record", "card": c.id])
    }

    /// Another app, another window: what was said is kept, and the microphone is let go. From when it records, not before:
    /// macOS asking for the microphone the first time takes the front too.
    private func watchLeaving() {
        away = [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification].map { n in
            NotificationCenter.default.addObserver(forName: n, object: n == NSWindow.didResignKeyNotification ? MainWindowController.shared.window : nil,
                                                   queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } }
        }
        guard !DictationInsert.testMode else { return }
        // left while it was starting: the front comes back by itself after macOS's question
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak v = voice] in
            MainActor.assumeIsolated { if let self, let v, self.voice === v, !NSApp.isActive { self.stop() } }
        }
    }

    func stop() {
        guard phase != .idle, let v = voice, let c = card else { return }
        let seconds = v.elapsed, heard = v.speechSeconds
        end()
        v.stop(keep: true)
        guard heard >= Self.leastSpeech else {
            try? FileManager.default.removeItem(at: v.url)
            if here { problem = T("dictation.personal.cards.nothing_heard") }
            emit(["event": "personal_model_card", "action": "nothing_heard", "card": c.id, "speech": heard])
            return
        }
        // recorded as far as the page goes; a save that fails takes it back
        let old = takes[c.id], was = c.seconds
        takes[c.id] = v.url
        saving[c.id, default: 0] += 1
        set(c.id, seconds)
        store?.callCards(["add-card", "--card", c.id, "--wav", v.url.path, "--lang", PersonalModelStore.lang]) { [weak self] r in
            guard let self else { return }
            self.saving[c.id] = self.saving[c.id].flatMap { $0 > 1 ? $0 - 1 : nil }
            let current = self.takes[c.id] == v.url         // not recorded again meanwhile
            switch r {
            case .success:
                if let o = old { try? FileManager.default.removeItem(at: o) }
                self.store?.ask(offline: true)          // the minutes
                if !self.here, current {
                    try? FileManager.default.removeItem(at: v.url)
                    self.takes[c.id] = nil
                }
            case .failure(let f):
                emit(["event": "personal_model_card", "action": "save_failed", "card": c.id, "code": f.code])
                try? FileManager.default.removeItem(at: v.url)
                guard current else { return }
                self.takes[c.id] = old
                self.set(c.id, was)
                guard self.here else { self.store?.problem = T("dictation.personal.cards.not_saved"); return }
                if let i = self.cards.firstIndex(where: { $0.id == c.id }), self.phase == .idle { self.resting = false; self.index = i }
                self.problem = T("dictation.personal.cards.not_saved")
            }
        }
        emit(["event": "personal_model_card", "action": "saved", "card": c.id, "seconds": (seconds * 10).rounded() / 10])
        if !again { advance() }
    }

    func cancel() {
        guard let v = voice else { return }
        end()
        v.stop(keep: false)
        try? FileManager.default.removeItem(at: v.url)
    }

    private func end() {
        ticker?.invalidate()
        ticker = nil
        voice = nil
        phase = .idle
        away.forEach(NotificationCenter.default.removeObserver)
        away = []
        Dictation.shared.labReset()         // stopped by the button: the key's next press starts again
    }

    private func set(_ id: String, _ seconds: Double?) {
        if let i = cards.firstIndex(where: { $0.id == id }) { cards[i].seconds = seconds }
    }

    private func advance() {
        let last = index == group.upperBound - 1
        guard let n = PersonalModel.nextCard(after: index, in: cards), !last else { resting = true; return }
        index = n
    }

    // MARK: a recorded card

    func canPlay(_ c: PersonalModel.Card) -> Bool { takes[c.id] != nil || c.audio != nil }

    func play(_ c: PersonalModel.Card) {
        guard let u = takes[c.id] ?? c.audio.map({ URL(fileURLWithPath: $0) }) else { return }
        store?.audio.toggle("card-" + c.id, u)
    }

    func delete(_ c: PersonalModel.Card) {
        guard phase == .idle else { return }
        store?.audio.stop()
        store?.callCards(["delete-card", c.id]) { [weak self] r in
            guard let self else { return }
            if case .failure(let f) = r { self.problem = PersonalModelText.action(f.code); return }
            if let u = self.takes.removeValue(forKey: c.id) { try? FileManager.default.removeItem(at: u) }
            self.set(c.id, nil)
            self.store?.ask(offline: true)
        }
    }

    // MARK: keys

    func owns(code: UInt16) -> Bool { [49, 123, 124, 53].contains(code) || resting && [36, 76].contains(code) }

    func key(code: UInt16) {
        switch code {
        case 49: if resting { onward() } else { toggle() }                                      // Space
        case 36, 76: if resting { onward() }                                                    // Return
        case 123: go(index - 1)                                                                 // ←
        case 124: go(index + 1)                                                                 // →
        case 53: if phase != .idle { cancel() } else { store?.focus = nil }                     // Esc
        default: break
        }
    }

    /// The place to stop's own button: the next group; with every card recorded, out — or to a card worth saying more on.
    func onward() {
        if !allRecorded { nextGroup() } else if store?.tally.enough == false, let i = shortestFree { go(i) } else { store?.focus = nil }
    }

    #if DEBUG || BLURT_TEST_HOOKS
    /// `dictation personal cards [N] | recording SECONDS | real | stop | group | problem`
    func test(_ a: [String]) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
            MainActor.assumeIsolated {
                switch a.first ?? "" {
                case "recording":       // a take as if under way, without a microphone
                    phase = .recording
                    elapsed = Double(a.count > 1 ? a[1] : "") ?? 8
                    levels = (0..<90).map { i in Float(0.18 + 0.62 * abs(sin(Double(i) * 0.37) * cos(Double(i) * 0.11))) }
                case "reset": phase = .idle; elapsed = 0; levels = []
                case "real": record()   // a real take, from the test wav
                case "stop": if voice == nil { phase = .idle } else { stop() }
                case "group": resting = true
                case "all": for i in cards.indices { cards[i].seconds = cards[i].read == nil ? 9 : 8 }; resting = true
                case "problem": problem = T("dictation.personal.cards.nothing_heard")
                case let n: if let i = Int(n) { go(i) }
                }
            }
        }
    }
    #endif
}

// MARK: - the view

struct PersonalCardsView: View {
    @ObservedObject var s: PersonalModelStore
    @ObservedObject var m: PersonalCardsModel
    @ObservedObject var audio: PersonalAudio

    var body: some View {
        VStack(spacing: 0) {
            PersonalFocusBar(title: T("dictation.personal.cards"), note: s.tally.cards > 0 ? T("dictation.personal.cards.total", PersonalModel.minutes(s.tally.cards)) : "") {
                Button(T("dictation.personal.done")) { s.focus = nil }.buttonStyle(SettingsOutlinedButtonStyle())
            }
            Spacer(minLength: 10)
            if m.resting { rest } else if let c = m.card { card(c) } else if let p = m.problem {
                Text(p).foregroundStyle(.secondary)
            } else { BrandSpinnerView(size: 16) }
            Spacer(minLength: 10)
            if !m.resting, m.card != nil { footer }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: one card

    private func card(_ c: PersonalModel.Card) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                if let r = c.read {
                    Text(c.say).font(.system(size: 13)).foregroundStyle(.secondary)
                    Text(r).font(.system(size: 22, weight: .medium)).lineSpacing(7)
                } else {
                    Text(c.topic).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    Text(c.say).font(.system(size: 22, weight: .medium)).lineSpacing(7)
                    Text(T("dictation.personal.cards.freely")).font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 480)
            .padding(.horizontal, 32).padding(.vertical, 24)
            .frame(maxWidth: 560, minHeight: 150, maxHeight: 230)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            recorder(c).padding(.top, 22)
        }
        .padding(.horizontal, 24)
        .layoutPriority(1)          // the card at its full height first; a small window takes it from the card
        .id(c.id)
    }

    /// The disc, and under it one line that is always there: the meter and the time while recording, else what starts it,
    /// else how long the card's recording is with what can be done with it. Nothing moves when one gives way to another.
    private func recorder(_ c: PersonalModel.Card) -> some View {
        VStack(spacing: 12) {
            Button { m.toggle() } label: {
                let rec = m.phase == .recording
                ZStack {
                    Circle().fill(rec ? Color.brandRec : Color.primary.opacity(0.07))
                    Circle().strokeBorder(rec ? Color.clear : Color.primary.opacity(0.12), lineWidth: 0.5)
                    if m.phase == .starting { BrandSpinnerView(size: 16) } else {
                        labGlyph(rec ? .stopFill : .mic, 21).foregroundStyle(rec ? Color.white : Color.primary)
                    }
                }
                .frame(width: 56, height: 56).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(m.phase == .idle ? T("dictation.lab.record") : T("dictation.lab.stop"))
            Group {
                if m.phase == .recording {
                    HStack(spacing: 10) {
                        LabLevelBars(levels: m.levels).frame(width: 180, height: 18)
                        Text(Island.clock(m.elapsed)).font(.system(size: 13).monospacedDigit()).foregroundStyle(.secondary)
                    }
                } else if let sec = c.seconds {
                    recorded(c, sec)
                } else {
                    Text(Dictation.enabled ? T("dictation.personal.cards.keys", Dictation.keyInline) : T("dictation.personal.cards.space"))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .frame(height: 24)
            Text(m.problem ?? (m.phase == .recording ? T("dictation.personal.cards.stop") : " "))
                .font(.system(size: 12)).foregroundStyle(m.problem == nil ? Color.secondary : Color.brandErr)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func recorded(_ c: PersonalModel.Card, _ sec: Double) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.brandOk).accessibilityHidden(true)
            Text(T("dictation.personal.cards.recorded", Island.clock(sec.rounded()))).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            if m.canPlay(c) {
                let on = audio.playing == "card-" + c.id
                Button(on ? T("dictation.personal.stop") : T("dictation.personal.play")) { m.play(c) }
            }
            Button(T("dictation.personal.cards.rerecord")) { m.record() }
            Button(T("dictation.personal.delete")) { m.delete(c) }
        }
        .buttonStyle(SettingsOutlinedButtonStyle(compact: true))
    }

    /// Where this card is in its group (five dots: recorded, this one, to come) and in all of them, between the two ways.
    private var footer: some View {
        HStack(spacing: 12) {
            Button(T("dictation.personal.cards.previous")) { m.go(m.index - 1) }.disabled(m.index == 0 || m.phase != .idle)
                .frame(width: 120, alignment: .leading)
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(m.group, id: \.self) { i in
                        let done = m.cards[i].seconds != nil
                        Circle().fill(done ? Color.brandAccent : Color.primary.opacity(0.14)).frame(width: 7, height: 7)
                            .overlay(Circle().strokeBorder(i == m.index ? Color.primary.opacity(0.55) : .clear, lineWidth: 1.5).padding(-3.5))
                    }
                }
                .accessibilityHidden(true)
                Text(T("dictation.personal.cards.place", m.index + 1, m.cards.count)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            // an unrecorded card is skipped, a recorded one is just left
            Button(m.card?.seconds == nil ? T("dictation.personal.skip") : T("dictation.personal.cards.next")) { m.go(m.index + 1) }
                .disabled(m.index >= m.cards.count - 1 || m.phase != .idle)
                .frame(width: 120, alignment: .trailing)
        }
        .buttonStyle(SettingsOutlinedButtonStyle())
        .frame(maxWidth: 560)
        .padding(.horizontal, 24).padding(.bottom, 24)
    }

    // MARK: after a group

    private var choosable: Bool { s.sourcesRead && !s.apps.isEmpty }

    private var rest: some View {
        let t = s.tally
        return VStack(spacing: 0) {
            Text(m.allRecorded ? T("dictation.personal.cards.all_done") : T("dictation.personal.cards.group_done")).font(.system(size: 20, weight: .semibold))
            PersonalMinutesBar(tally: t, says: true).frame(width: 300).padding(.top, 18)
            if m.allRecorded, !t.enough {
                Text(T(choosable ? "dictation.personal.cards.short" : "dictation.personal.cards.short.no_history")).font(.system(size: 13)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 480).padding(.top, 10)
            }
            HStack(spacing: 10) {
                if m.allRecorded, t.enough {
                    Button(T("dictation.personal.done")) { s.focus = nil }.buttonStyle(.brandTall)
                } else {
                    Button(T("dictation.personal.done")) { s.focus = nil }.buttonStyle(SettingsOutlinedButtonStyle())
                    if m.allRecorded, choosable {
                        Button(T("dictation.personal.cards.choose")) { s.focus = nil; s.sheet = .choose }.buttonStyle(SettingsOutlinedButtonStyle())
                    }
                    Button(m.allRecorded ? T("dictation.personal.cards.rerecord") : T("dictation.personal.cards.next_group")) { m.onward() }.buttonStyle(.brandTall)
                }
            }
            .padding(.top, 22)
        }
        .padding(24)
    }
}

/// The top of a view that takes the page over: its name, one quiet fact, and the way out at the trailing edge.
struct PersonalFocusBar<Trailing: View>: View {
    let title: String
    let note: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(.system(size: SettingsMetrics.headerSize, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(note).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            trailing
        }
        .padding(.leading, DictationPageHeader.inset).padding(.trailing, 18).padding(.top, 10)
    }
}
