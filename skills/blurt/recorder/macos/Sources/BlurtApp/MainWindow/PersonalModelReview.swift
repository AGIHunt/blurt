// The sentences to check (核对句子; docs/design/personal-model.md): where the recognizers disagree on what was said, one
// sentence at a time. It asks what the user said, not what the recording sounds like: with an accent the misspelling may
// well be what it sounds like.
//
// A click chooses, Confirm or ↩ goes on. Nothing is chosen before the sentence has been played to its end or the user
// chose, so a sentence nobody listened to is never an answer: until then Play is the prominent button and ↩ plays. It
// plays by itself unless the sound would come out of the Mac's own speakers.
// Keys: 1–3 answer and go on at once, ↑↓ choose, Tab writes the right sentence (beginning with the chosen answer, so only
// the wrong word is typed), R or ⌘R plays again, ⌘⌫ skips, ← the one before, Esc leaves with the answers so far kept.
// After the last sentence, or Skip the Rest, one page says how many were checked: nothing is sent before its Submit. A
// sentence never reached is left out.
import AppKit
import SwiftUI
import BlurtCore

@MainActor
final class PersonalReviewModel: ObservableObject {
    @Published private(set) var items: [PersonalModel.ReviewItem] = []
    @Published private(set) var runs: [[PersonalModel.Run]] = []
    @Published private(set) var index = 0
    @Published private(set) var answers: [String: PersonalModel.Answer] = [:]
    /// what Confirm takes: an index into the options, `options.count` the sentence written by hand, nil nothing yet
    @Published private(set) var chosen: Int?
    /// sentences played to their end
    @Published private(set) var played: Set<String> = []
    /// the sentence written by hand, and whether its field has the keyboard
    @Published var text = ""
    @Published var writing = false { didSet { if writing != oldValue { writingChanged() } } }
    /// every sentence is answered or skipped: how many, and Submit
    @Published private(set) var summing = false
    @Published private(set) var sending = false
    @Published private(set) var failed = false
    /// an answer given by its number, for the moment before the next sentence
    @Published private(set) var picked: Int?

    weak var store: PersonalModelStore?

    var item: PersonalModel.ReviewItem? { items.indices.contains(index) ? items[index] : nil }
    var heard: Bool { item.map { played.contains($0.id) } ?? false }
    var checked: Int { answers.values.filter { $0 != .drop }.count }
    private var written: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var own: Int { item?.options.count ?? 0 }
    private var busy: Bool { picked != nil || sending || summing }
    var canConfirm: Bool { !busy && chosen.map { $0 < own || !written.isEmpty } ?? false }
    /// Play is what comes next.
    var wantsPlay: Bool { chosen == nil && !heard }

    /// Goes with the training's own folder, so it is gone when that is.
    static var draftURL: URL { PersonalModelStore.root.appendingPathComponent("job/answers-draft.json") }

    func load(_ new: [PersonalModel.ReviewItem]) {
        items = new
        answers = Self.draft().filter { d in new.contains { $0.id == d.key } }
        played = []
        sending = false
        failed = false
        summing = false
        if new.isEmpty { return submit() }       // nothing to ask after all: on with the training
        if let n = new.firstIndex(where: { answers[$0.id] == nil }) { show(n) } else { index = new.count - 1; runs = []; summing = true }
    }

    private func show(_ i: Int) {
        guard items.indices.contains(i) else { return }
        summing = false
        failed = false
        index = i
        let it = items[i]
        runs = PersonalModel.options(it.options)
        writing = false
        picked = nil
        text = ""
        chosen = nil
        if case .said(let s)? = answers[it.id] {
            chosen = it.options.firstIndex(of: s)
            if chosen == nil { text = s; chosen = it.options.count }
        }
        if !Self.aloud { play() } else { store?.audio.stop() }
    }

    /// The sound would be heard by everyone in the room.
    private static var aloud: Bool {
        #if DEBUG || BLURT_TEST_HOOKS
        if let t = testAloud { return t }
        #endif
        return AudioDevices.outputIsBuiltInSpeakers
    }

    func leave() { items = []; runs = []; index = 0; writing = false; summing = false }

    func play() {
        guard let it = item, !summing else { return }
        store?.audio.play("review-" + it.id, URL(fileURLWithPath: it.audio), from: it.start, to: it.end > it.start ? it.end : nil) { [weak self] in
            guard let self else { return }
            self.played.insert(it.id)
            // heard: the likeliest answer is ready for ↩
            if self.item?.id == it.id, self.chosen == nil { self.chosen = 0 }
        }
    }

    // MARK: answers

    /// A click on an answer, ↑↓: only which one.
    func choose(_ n: Int) {
        guard let it = item, it.options.indices.contains(n), !busy else { return }
        writing = false
        chosen = n
    }

    /// Its number: that answer, and on.
    func pick(_ n: Int) {
        guard let it = item, it.options.indices.contains(n), !busy else { return }
        chosen = n
        picked = n
        answer(it, .said(it.options[n]), after: 0.18)
    }

    func confirm() {
        guard canConfirm, let it = item, let n = chosen else { return }
        answer(it, .said(n < it.options.count ? it.options[n] : written))
    }

    func skip() {
        guard let it = item, !busy else { return }
        answer(it, .drop)
    }

    func back() {
        guard picked == nil, !sending else { return }
        if summing { show(index) } else if index > 0 { show(index - 1) }
    }

    /// To the last page with what is answered so far; Back returns to this sentence.
    func skipRest() {
        guard !busy else { return }
        sum()
    }

    private func sum() {
        store?.audio.stop()
        writing = false
        picked = nil
        summing = true
    }

    private func answer(_ it: PersonalModel.ReviewItem, _ a: PersonalModel.Answer, after: Double = 0) {
        answers[it.id] = a
        keep()
        emit(["event": "personal_model_review", "n": index + 1, "of": items.count, "drop": a == .drop])
        let go = { [weak self] in
            guard let self, self.item?.id == it.id else { return }
            if let n = PersonalModel.nextItem(after: self.index, in: self.items, answered: { self.answers[$0] != nil }) { self.show(n) } else { self.sum() }
        }
        if after == 0 { go() } else { DispatchQueue.main.asyncAfter(deadline: .now() + after) { MainActor.assumeIsolated { go() } } }
    }

    /// The field has the keyboard: it begins with the chosen answer (the first, when none is), most of which is right.
    private func writingChanged() {
        guard let it = item else { return }
        if writing {
            if text.isEmpty { text = it.options[min(chosen ?? 0, it.options.count - 1)] }
            chosen = it.options.count
        } else if chosen == it.options.count, written.isEmpty { chosen = nil }
    }

    func submit() {
        guard !sending else { return }
        picked = nil
        sending = true
        failed = false
        store?.audio.stop()
        store?.submit(PersonalModel.answers(items, answers)) { [weak self] ok in
            self?.sending = false
            self?.failed = !ok
            if ok { try? FileManager.default.removeItem(at: Self.draftURL) }
        }
    }

    // MARK: what was answered before the page was left

    private func keep() {
        #if DEBUG || BLURT_TEST_HOOKS
        if ProcessInfo.processInfo.environment["BLURT_TEST_PERSONAL_DIR"] != nil { return }
        #endif
        guard FileManager.default.fileExists(atPath: Self.draftURL.deletingLastPathComponent().path),
              let d = try? JSONSerialization.data(withJSONObject: PersonalModel.answers(items, answers)) else { return }
        FilePrivacy.writePrivate(d, to: Self.draftURL)
    }

    private static func draft() -> [String: PersonalModel.Answer] {
        guard let d = try? Data(contentsOf: draftURL), let a = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [:] }
        var out: [String: PersonalModel.Answer] = [:]
        for o in a { if let i = o["id"] as? String { out[i] = (o["said"] as? String).map { .said($0) } ?? .drop } }
        return out
    }

    // MARK: keys

    func owns(code: UInt16, ch: String, command: Bool, plain: Bool, editing: Bool) -> Bool {
        if summing { return !command && plain && [36, 76, 123, 53].contains(code) }
        if command { return ch == "r" || code == 51 && !editing }
        // the field's own keys, but for Esc (out of it); ↩ is the field's submit
        guard plain, !editing else { return plain && code == 53 }
        return [36, 76, 48, 53, 123, 125, 126].contains(code) || ch == "r" || Int(ch).map { $0 >= 1 && $0 <= own } ?? false
    }

    func key(code: UInt16, ch: String, command: Bool, editing: Bool) {
        switch code {
        case 36, 76: if summing { submit() } else if canConfirm { confirm() } else if store?.audio.playing == nil { play() }
        case 48: if !busy { writing = true }
        case 51: skip()
        case 53: if editing { writing = false } else { store?.focus = nil }
        case 123: back()
        case 125: choose(chosen.map { min($0 + 1, own - 1) } ?? 0)
        case 126: choose(chosen.map { max(0, min($0, own) - 1) } ?? 0)
        default: if ch == "r" { play() } else if let n = Int(ch) { pick(n - 1) }
        }
    }

    #if DEBUG || BLURT_TEST_HOOKS
    static var testAloud: Bool?
    func test(_ n: Int) { show(n) }
    #endif
}

// MARK: - the view

struct PersonalReviewView: View {
    @ObservedObject var s: PersonalModelStore
    @ObservedObject var m: PersonalReviewModel
    @ObservedObject var audio: PersonalAudio
    @FocusState private var field: Bool

    var body: some View {
        VStack(spacing: 0) {
            PersonalFocusBar(title: T("dictation.personal.review"),
                             note: m.summing ? "" : T("dictation.personal.review.place", min(m.index + 1, m.items.count), m.items.count)) {
                Button(T("dictation.personal.review.skip_rest")) { m.skipRest() }
                    .buttonStyle(SettingsOutlinedButtonStyle()).opacity(m.summing ? 0 : 1).disabled(m.summing)
            }
            if m.summing { sum } else { asking }
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: field) { on in if m.writing != on { m.writing = on } }
        .onChange(of: m.writing) { on in if field != on { field = on } }
    }

    /// Hung from the top, so the play button and the answers stay put from one sentence to the next; long sentences in a
    /// small window scroll.
    private var asking: some View {
        GeometryReader { g in
            ScrollView {
                if let it = m.item {
                    sentence(it).padding(.top, min(88, max(16, (g.size.height - 300) / 2))).padding(.bottom, 16)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// After the last one: how many were checked, what becomes of the others, and Submit (in the footer, where Confirm was).
    private var sum: some View {
        VStack(spacing: 8) {
            Text(TP("dictation.personal.review.checked", m.checked)).font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Group {
                if m.items.count > m.checked { Text(TP("dictation.personal.review.unused", m.items.count - m.checked)) }
                Text(T("dictation.personal.review.sum"))
            }
            .font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(24)
    }

    private func sentence(_ it: PersonalModel.ReviewItem) -> some View {
        let playing = audio.playing == "review-" + it.id
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button { playing ? audio.stop() : m.play() } label: {
                    // in the accent while it is what comes next
                    let first = m.wantsPlay
                    Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 14)).foregroundStyle(first ? Color.white : Color.primary)
                        .frame(width: 36, height: 36).background(Circle().fill(first ? Color.brandAccent : Color.primary.opacity(0.07))).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playing ? T("dictation.personal.stop") : T("dictation.personal.play"))
                .help(T("dictation.personal.review.play.tip"))
                VStack(alignment: .leading, spacing: 2) {
                    Text(T("dictation.personal.review.ask")).font(.system(size: 15, weight: .semibold))
                    Text(m.wantsPlay && !playing ? T("dictation.personal.review.listen") : T("dictation.personal.review.meant")).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 14)
            VStack(spacing: 8) {
                ForEach(Array(it.options.enumerated()), id: \.offset) { n, o in option(n, o) }
                own
            }
        }
        .frame(maxWidth: 600)
        .padding(.horizontal, 24)
        .disabled(m.sending)
    }

    private func option(_ n: Int, _ o: String) -> some View {
        let on = m.chosen == n
        return Button { m.choose(n) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                key("\(n + 1)")
                Text(PersonalDiff.text(m.runs.indices.contains(n) ? m.runs[n] : [.init(o, false)])).font(.system(size: 15)).lineSpacing(4)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.brandInk)
                    .opacity(on ? 1 : 0).accessibilityHidden(true)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .modifier(PersonalOptionBox(on: on))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(o)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// None of them: the right sentence, written.
    private var own: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            key("⇥")
            TextField("", text: $m.text, prompt: Text(T("dictation.personal.review.none")), axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 15)).lineLimit(1...5)
                .focused($field)
                .onSubmit { m.confirm() }
                .accessibilityLabel(T("dictation.personal.review.none"))
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .modifier(PersonalOptionBox(on: m.chosen == m.item?.options.count))
        .contentShape(Rectangle())
        .onTapGesture { field = true }
    }

    private func key(_ k: String) -> some View {
        Text(k).font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
            .frame(width: 20, height: 18)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.07)))
            .accessibilityHidden(true)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button(T("dictation.personal.review.back")) { m.back() }.disabled(m.index == 0 && !m.summing || m.sending)
            Spacer(minLength: 0)
            if m.sending {
                BrandSpinnerView(size: 12)
                Text(T("dictation.personal.review.sending")).font(.system(size: 12)).foregroundStyle(.secondary)
            } else if m.failed {
                Text(PersonalModelText.action("network")).font(.system(size: 12)).foregroundStyle(Color.brandErr)
            }
            if m.summing {
                Button(T("dictation.personal.review.submit")) { m.submit() }.buttonStyle(.brandTall).help("↩").disabled(m.sending)
            } else {
                Button(T("dictation.personal.skip")) { m.skip() }.help("⌘⌫")
                Button(T("dictation.personal.review.confirm")) { m.confirm() }.buttonStyle(.brandTall).help("↩").disabled(!m.canConfirm)
            }
        }
        .buttonStyle(SettingsOutlinedButtonStyle())
        .frame(maxWidth: 600)
        .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 24)
    }
}

private struct PersonalOptionBox: ViewModifier {
    var on: Bool
    @State private var hover = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return content
            .background(shape.fill(on ? Color.brandTint : Color.primary.opacity(hover ? 0.06 : 0.03)))
            .overlay(shape.strokeBorder(on ? Color.brandInk.opacity(0.55) : Color.primary.opacity(0.09), lineWidth: on ? 1 : 0.5))
            .contentShape(shape)
            .onHover { hover = $0 }
    }
}

/// Sentences with the words that differ marked.
enum PersonalDiff {
    /// among answers: weight and an underline, in the colour a diff has everywhere in the app
    static func text(_ runs: [PersonalModel.Run]) -> AttributedString {
        runs.reduce(into: AttributedString()) { out, r in
            guard r.changed else { out += AttributedString(r.text); return }
            var a = DictationChanges.mark(r.text, removed: false)
            a.inlinePresentationIntent = .stronglyEmphasized
            out += a
        }
    }

    static func before(_ runs: [PersonalModel.Run]) -> AttributedString {
        runs.reduce(into: AttributedString()) { $0 += $1.changed ? DictationChanges.mark($1.text, removed: true) : AttributedString($1.text) }
    }
}
