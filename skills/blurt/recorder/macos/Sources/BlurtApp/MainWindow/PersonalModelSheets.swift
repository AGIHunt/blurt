// The personal model's two sheets. Choosing the dictations to train on, by app and one by one: nothing is chosen until the
// user does, a click on a dictation shows all of its text (only its box chooses it), and an app chosen whole opens, so
// what was just chosen is in sight. The apps chosen whole are remembered: Choose Last Time's Apps chooses them again.
// Start Training's: what is sent, to whom, when it is deleted, what it costs, what the user will be asked for, and the
// choices that belong to it (the Words; DeepSeek; an e-mail, where the service can send one). Nothing leaves the Mac
// before its Start Training.
import AppKit
import SwiftUI
import BlurtCore

struct PersonalChooseSheet: View {
    static let testExpand = Notification.Name("BlurtPersonalExpand")

    @ObservedObject var s: PersonalModelStore
    @ObservedObject var audio: PersonalAudio
    @State private var chosen: Set<String>
    @State private var open: Set<String> = []
    /// dictations showing all of their text
    @State private var full: Set<String> = []
    /// last time's apps aren't all chosen already as the sheet opens
    private let offersLast: Bool

    init(s: PersonalModelStore) {
        self.s = s
        audio = s.audio
        _chosen = State(initialValue: s.chosen)
        let l = PersonalModel.chosen(s.apps, remembered: PersonalModelStore.remembered)
        offersLast = !l.isEmpty && !l.isSubset(of: s.chosen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(T("dictation.personal.choose.title")).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                if offersLast {
                    Button(T("dictation.personal.choose.last")) { chooseLast() }.buttonStyle(SettingsOutlinedButtonStyle(compact: true))
                        .disabled(last.allSatisfy { whole($0) })
                }
            }
            Text(T("dictation.personal.choose.note")).font(.system(size: SettingsMetrics.detailSize)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            list.padding(.top, 14)
            footer.padding(.top, 16)
        }
        .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 18)
        .frame(width: 600)
        .onExitCommand { s.sheet = nil }
        .onDisappear { audio.stop() }
        #if DEBUG || BLURT_TEST_HOOKS
        .onReceive(NotificationCenter.default.publisher(for: Self.testExpand)) { n in
            let a = (n.object as? String ?? "").split(separator: " ", maxSplits: 1).map(String.init), v = a.last ?? ""
            switch a.first {
            case "expand": open.formSymmetricDifference([v])
            case "full": full.formSymmetricDifference([v])
            case "check": if let x = s.apps.first(where: { $0.id == v }) { check(x) }
            case "last": chooseLast()
            default: break
            }
        }
        #endif
    }

    /// The apps chosen whole last time that have dictations now.
    private var last: [PersonalModel.SourceApp] { s.apps.filter { PersonalModelStore.remembered.contains($0.id) } }
    private func whole(_ a: PersonalModel.SourceApp) -> Bool { a.takes.allSatisfy { chosen.contains($0.id) } }

    private func chooseLast() {
        chosen.formUnion(PersonalModel.chosen(s.apps, remembered: PersonalModelStore.remembered))
        open.formUnion(last.map(\.id))
    }

    /// The app's own box: all of it, or none. Chosen, it opens: what was chosen is there to look through.
    private func check(_ a: PersonalModel.SourceApp) {
        if whole(a) { chosen.subtract(a.takes.map(\.id)) } else { chosen.formUnion(a.takes.map(\.id)); open.insert(a.id) }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(s.apps) { a in
                    app(a)
                    if open.contains(a.id) { ForEach(a.takes) { take($0) }; Color.clear.frame(height: 6) }
                }
            }
            .padding(.vertical, 6)
        }
        .frame(height: 340)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    private func app(_ a: PersonalModel.SourceApp) -> some View {
        let n = a.takes.filter { chosen.contains($0.id) }.count, isOpen = open.contains(a.id)
        let name = AppNames.display(name: a.name, bundle: a.bundle) ?? T("dictation.personal.choose.other")
        let picked = PersonalModel.minutes([a], chosen: chosen), all = a.seconds / 60
        return HStack(spacing: 8) {
            Button { check(a) } label: {
                DictationFeedbackSheet.box(n == 0 ? .off : n == a.takes.count ? .on : .some).contentShape(Rectangle())
            }
            .accessibilityLabel(name)
            .accessibilityAddTraits(n == a.takes.count ? .isSelected : [])
            Button { if isOpen { open.remove(a.id) } else { open.insert(a.id) } } label: {
                HStack(spacing: 8) {
                    DictationAppIcon(bundle: a.bundle, name: name, size: 18)
                    Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                    Spacer(minLength: 8)
                    Text(n > 0 && n < a.takes.count ? T("dictation.personal.minutes.of", PersonalModel.minutes(picked), PersonalModel.minutes(all))
                         : T("dictation.personal.minutes", PersonalModel.minutes(all)))
                        .font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel(name)
            .accessibilityValue(isOpen ? "1" : "0")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12).frame(height: 32)
    }

    private func take(_ t: PersonalModel.SourceApp.Take) -> some View {
        let on = chosen.contains(t.id), url = Self.recordings[t.id], all = full.contains(t.id)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { chosen.formSymmetricDifference([t.id]) } label: {
                DictationFeedbackSheet.box(on ? .on : .off).contentShape(Rectangle())
            }
            .accessibilityLabel(t.text)
            .accessibilityAddTraits(on ? .isSelected : [])
            Button { full.formSymmetricDifference([t.id]) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Self.when(t.time)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                        .lineLimit(1).frame(width: Loc.isChinese ? 72 : 96, alignment: .leading)
                    Text(all ? t.text : DictationEntry.preview(t.text)).font(.system(size: 13)).lineLimit(all ? nil : 2).frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(Island.clock(t.seconds.rounded())).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .help(all ? T("dictation.personal.choose.less") : T("dictation.personal.choose.more"))
            .accessibilityLabel(t.text)
            PersonalPlayButton(audio: audio, id: "take-" + t.id, url: url)
        }
        .buttonStyle(.plain)
        .padding(.leading, 33).padding(.trailing, 12).padding(.vertical, 4)
    }

    /// The recordings, from the history itself (read when the sheet opens).
    private static var recordings: [String: URL] {
        if let r = cached { return r }
        let h = DictationHistory.shared
        let r = Dictionary(h.load().compactMap { e in e.audio.map { (e.id, h.resolve($0)) } }, uniquingKeysWith: { a, _ in a })
        cached = r
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { cached = nil }
        return r
    }
    private static var cached: [String: URL]?

    private static func when(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Loc.locale
        f.setLocalizedDateFormatFromTemplate(Calendar.current.isDateInToday(d) ? "jmm" : "Mdjmm")
        return f.string(from: d)
    }

    private var footer: some View {
        let m = PersonalModel.minutes(s.apps, chosen: chosen)
        return HStack(spacing: 10) {
            Text(T("dictation.personal.chosen", PersonalModel.minutes(m))).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            Spacer()
            Button(T("dictation.feedback.cancel")) { s.sheet = nil }.keyboardShortcut(.cancelAction)
            Button(T("dictation.personal.done")) { s.choose(chosen); s.sheet = nil }.keyboardShortcut(.defaultAction)
        }
    }
}

/// Play / stop one recording, small, at a row's end; its slot stays when there is nothing to play.
struct PersonalPlayButton: View {
    @ObservedObject var audio: PersonalAudio
    let id: String
    let url: URL?
    var from = 0.0
    var to: Double?
    var body: some View {
        let on = audio.playing == id
        Button { if let u = url { audio.toggle(id, u, from: from, to: to) } } label: {
            Image(systemName: on ? "stop.fill" : "play.fill").font(.system(size: 10)).foregroundStyle(on ? Color.primary : .secondary)
                .frame(width: 22, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(url == nil ? 0 : 1).disabled(url == nil)
        .accessibilityLabel(on ? T("dictation.personal.stop") : T("dictation.personal.play"))
        .accessibilityHidden(url == nil)
    }
}

struct PersonalStartSheet: View {
    @ObservedObject var s: PersonalModelStore
    @ObservedObject private var downloads = ModelDownloads.shared
    @State private var llm = PersonalModel.deepSeekAtFirst
    @State private var words = true
    @State private var showsWords = false
    @State private var email = ""

    private var address: String { email.trimmingCharacters(in: .whitespaces) }
    /// empty, or something@something.something: the service checks the rest
    private var emailFine: Bool { address.isEmpty || address.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil }
    private var list: [String] { s.status?.library.words ?? [] }
    private var sendsWords: Bool { words && !list.isEmpty }
    private var left: Int? { s.status?.service?.left }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(T("dictation.personal.start.title")).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 11) {
                row(T("dictation.personal.start.sent")) {
                    VStack(alignment: .leading, spacing: 6) {
                        value(sent)
                        if !list.isEmpty { wordsChoice }
                    }
                }
                row(T("dictation.personal.start.who")) {
                    VStack(alignment: .leading, spacing: 4) {
                        value(T("dictation.personal.start.who.text"))
                        if llm { value(T("dictation.personal.start.who.llm")) }
                    }
                }
                row(T("dictation.personal.start.deleted")) { value(T("dictation.personal.start.deleted.text")) }
                row(T("dictation.personal.start.cost")) { value(cost) }
                row(T("dictation.personal.start.check")) { value(T("dictation.personal.start.check.text")) }
                if let b = s.status?.base, !b.installed, downloads.progress(b.id) == nil {
                    row(T("dictation.personal.start.download")) { value(T("dictation.personal.start.download.text", b.name, modelSize(b.sizeMB))) }
                }
            }
            .padding(.top, 16)
            Divider().padding(.vertical, 14)
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(T("dictation.personal.start.llm")).font(.system(size: 13))
                    detail(sendsWords ? T("dictation.personal.start.llm.detail.words") : T("dictation.personal.start.llm.detail"))
                }
                Spacer(minLength: 12)
                Toggle(T("dictation.personal.start.llm"), isOn: $llm).labelsHidden()
                    .toggleStyle(BrandSwitchStyle(label: T("dictation.personal.start.llm")))
            }
            if s.status?.service?.email == true {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(T("dictation.personal.start.email")).font(.system(size: 13)).fixedSize()
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("", text: $email, prompt: Text(T("dictation.personal.start.email.hint")))
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(T("dictation.personal.start.email"))
                        detail(T("dictation.personal.start.email.detail"))
                    }
                }
                .padding(.top, 12)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.circle").font(.system(size: 12)).foregroundStyle(Color.brandAttn).accessibilityHidden(true)
                Text(T("dictation.personal.start.warning")).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 16)
            HStack(spacing: 10) {
                Spacer()
                Button(T("dictation.feedback.cancel")) { s.sheet = nil }.keyboardShortcut(.cancelAction)
                Button(T("dictation.personal.start")) { s.sheet = nil; s.start(email: address, llm: llm, words: sendsWords) }
                    .keyboardShortcut(.defaultAction).disabled(!emailFine || left == 0)
            }
            .padding(.top, 18)
        }
        .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 18)
        .frame(width: 540)
        .onExitCommand { s.sheet = nil }
        #if DEBUG || BLURT_TEST_HOOKS
        .onReceive(NotificationCenter.default.publisher(for: PersonalChooseSheet.testExpand)) { n in
            if n.object as? String == "words" { showsWords.toggle() }
            if n.object as? String == "nollm" { llm.toggle() }
        }
        #endif
    }

    private func row<V: View>(_ k: String, @ViewBuilder _ v: () -> V) -> some View {
        GridRow {
            Text(k).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize()
            v()
        }
    }

    private func value(_ v: String) -> some View {
        Text(v).font(.system(size: 13)).lineSpacing(2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detail(_ t: String) -> some View {
        Text(t).font(.system(size: SettingsMetrics.detailSize)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    /// The Words go along or not, and which they are: they hold names.
    private var wordsChoice: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button { words.toggle() } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        DictationFeedbackSheet.box(words ? .on : .off)
                        Text(TP("dictation.personal.start.words", list.count)).font(.system(size: 13))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(words ? .isSelected : [])
                InkLink(showsWords ? T("dictation.personal.start.words.hide") : T("dictation.personal.start.words.show")) { showsWords.toggle() }
                    .font(.system(size: 13))
            }
            if showsWords {
                ScrollView {
                    Text(list.joined(separator: T("dictation.vocab.list_sep"))).font(.system(size: 12)).lineSpacing(3).foregroundStyle(.secondary)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 8)
                }
                .frame(height: 84)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.035)))
            }
        }
    }

    /// Everything that goes, by name: only what there is (the Words have their own line).
    private var sent: String {
        let t = s.tally
        var parts: [String] = []
        if !s.chosen.isEmpty { parts.append(TP("dictation.personal.start.sent.takes", s.chosen.count)) }
        if t.cards > 0 { parts.append(T("dictation.personal.start.sent.cards")) }
        if t.set > 0 { parts.append(T("dictation.personal.start.sent.set")) }
        let all = parts.joined(separator: T("dictation.vocab.list_sep"))
        return all.prefix(1).uppercased() + all.dropFirst()
    }

    private var cost: String {
        let free = T("dictation.personal.start.free")
        if left == 0 { return PersonalModelText.failure("monthly_limit") }
        if let n = left { return free + " · " + TP("dictation.personal.start.left", n) }
        return s.status?.service?.perMonth.map { free + " · " + TP("dictation.personal.start.per_month", $0) } ?? free
    }
}
