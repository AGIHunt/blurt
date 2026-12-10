// The Dictation page's Personal Model tab (专属模型; docs/design/personal-model.md): one column, one state, one primary
// button (PersonalModel.screen decides which) — choosing recordings, a training under way, what came of it, or why it
// didn't finish — then the trainings so far, and Delete All Data… at the foot. The speaking cards and the sentences to
// check take the whole page over while they are worked in (PersonalModelCards.swift, PersonalModelReview.swift).
// The page has no detail column: DictationPage folds it away for this tab.
import AppKit
import SwiftUI
import BlurtCore

struct PersonalModelPage: View {
    static let testAll = Notification.Name("BlurtPersonalAll")
    static let width: CGFloat = 680

    @ObservedObject var s: PersonalModelStore
    @ObservedObject private var models = DictationModels.shared
    @ObservedObject private var downloads = ModelDownloads.shared
    @State private var allCases = false

    var body: some View {
        Group {
            switch s.focus {
            case .cards: PersonalCardsView(s: s, m: s.cards, audio: s.audio)
            case .review: PersonalReviewView(s: s, m: s.review, audio: s.audio)
            case nil: page
            }
        }
        .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $s.sheet) { sh in
            switch sh {
            case .choose: PersonalChooseSheet(s: s)
            case .start: PersonalStartSheet(s: s)
            }
        }
        .alert(Text(questionTitle), isPresented: Binding(get: { s.question != nil }, set: { if !$0 { s.question = nil } }), presenting: s.question) { q in
            Button(questionYes(q), role: .destructive) { s.answer(q) }
            Button(q == .cancelTraining ? T("dictation.personal.ask.keep") : T("dictation.feedback.cancel"), role: .cancel) {}
        } message: { q in Text(questionText(q)) }
        .onChange(of: s.screen) { _ in allCases = false }
        .onReceive(NotificationCenter.default.publisher(for: Self.testAll)) { _ in allCases = true }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch s.screen {
                case .loading: BrandSpinnerView(size: 16).frame(maxWidth: .infinity).padding(.top, 120)
                case .unreadable: message(T("dictation.personal.unreadable"), T("dictation.personal.unreadable.detail"))
                case .unavailable(.chip): message(T("dictation.personal.unavailable.chip"))
                case .unavailable(.disk(let mb)): message(T("dictation.personal.unavailable.disk", modelSize(mb)))
                case .start: start
                case .running(let step): running(step)
                case .finished(let id): if let m = s.status?.models.first(where: { $0.id == id }) { finished(m) }
                case .failed(let code): failed(code)
                }
                if let p = s.problem { line(p, .brandErr).padding(.top, 14) }
                if let ms = s.status?.models, !ms.isEmpty { history(ms) }
                if s.hasData, s.screen != .loading, !s.packing { deleteAll }
            }
            // centred, as the app's other one-column pages (FullPageFrame); the tabs above stay where they are
            .frame(maxWidth: Self.width, alignment: .leading)
            .padding(.horizontal, 32).padding(.top, 16).padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: pieces

    private func title(_ t: String) -> some View {
        Text(t).font(.system(size: 20, weight: .semibold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    private func line(_ t: String, _ c: Color = .secondary) -> some View {
        Text(t).font(.system(size: 13)).foregroundStyle(c).fixedSize(horizontal: false, vertical: true)
    }

    /// A state that is one sentence (and at most one more).
    private func message(_ t: String, _ detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t).font(.system(size: 15, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            if let d = detail { line(d) }
        }
        .padding(.top, 4)
    }

    // MARK: choosing recordings

    @ViewBuilder private var start: some View {
        let t = s.tally, lib = s.status?.library ?? .init()
        line(T("dictation.personal.about"))
        line(T("dictation.personal.about.where")).padding(.top, 3)
        // side by side, each with its own button under what it is about
        HStack(alignment: .top, spacing: 12) {
            source("waveform", T("dictation.personal.source.dictations"), dictationsLine(lib)) {
                if s.sourcesFailed, !s.sourcesRead {
                    Button(T("dictation.personal.retry")) { s.loadSources() }
                } else if lib.dictations > 0 { Button(T("dictation.personal.choose")) { s.sheet = .choose }.disabled(!s.sourcesRead) }
            }
            source("rectangle.on.rectangle", T("dictation.personal.cards"),
                   t.cards > 0 ? T("dictation.personal.cards.minutes", PersonalModel.minutes(t.cards)) : T("dictation.personal.cards.about")) {
                Button(T("dictation.personal.record")) { s.focus = .cards }
            }
        }
        .fixedSize(horizontal: false, vertical: true)       // both as tall as the taller
        .padding(.top, 14)
        PersonalMinutesBar(tally: t).padding(.top, 20)
        if t.set > 0 { line(T("dictation.personal.source.set", PersonalModel.minutes(t.set))).padding(.top, 6) }
        if t.over(s.mostMinutes) { line(T("dictation.personal.most", PersonalModel.minutes(s.mostMinutes))).padding(.top, 6) }
        HStack(alignment: .center, spacing: 14) {
            Button(T("dictation.personal.start.button")) { s.sheet = .start }
                .buttonStyle(.brandTall).disabled(!t.enough || !canStart)
            if s.again, s.status?.models.isEmpty == false {
                Button(T("dictation.feedback.cancel")) { s.again = false }.buttonStyle(SettingsOutlinedButtonStyle())
            }
            // what is missing comes first: it is the user's to do; then the wait, or what the service says
            if let gap = PersonalMinutesBar.gap(t) { line(gap, .primary) } else { service }
        }
        .padding(.top, 18)
        if !t.enough, s.status?.service.map({ !$0.open }) == true || usedUp { service.padding(.top, 12) }
    }

    /// One place recordings come from: what it is, how much there is, and its button.
    private func source<B: View>(_ symbol: String, _ name: String, _ detail: String, @ViewBuilder button: () -> B) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 20, height: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.system(size: 13.5, weight: .medium))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 10)
                button().buttonStyle(SettingsOutlinedButtonStyle())
            }
            Spacer(minLength: 0)
        }
        .phoneCard()
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }

    private func dictationsLine(_ lib: PersonalModel.Library) -> String {
        if s.sourcesFailed, !s.sourcesRead { return T("dictation.personal.source.unreadable") }
        if lib.dictations == 0, lib.setMinutes > 0 { return T("dictation.personal.source.none_new") }       // all used already
        if lib.dictations == 0 { return Dictation.keepAudio && Dictation.retentionDays > 0 ? T("dictation.personal.source.none") : T("dictation.personal.source.not_kept") }
        let all = PersonalModel.minutes(s.sourcesRead ? s.apps.reduce(0) { $0 + $1.seconds } / 60 : lib.dictationMinutes)
        let picked = s.tally.chosen
        return picked > 0 ? T("dictation.personal.source.chosen", PersonalModel.minutes(picked), all) : T("dictation.personal.source.available", all)
    }

    /// Before starting: the wait is the user's own training's, had it begun now.
    private func aheadOfStart(_ n: Int, _ minutes: Int?) -> String {
        minutes.map { TP("dictation.personal.ahead.start", n, PersonalModelText.duration($0)) } ?? TP("dictation.personal.ahead", n)
    }

    private func ahead(_ n: Int, _ minutes: Int?) -> String {
        minutes.map { TP("dictation.personal.ahead.wait", n, PersonalModelText.duration($0)) } ?? TP("dictation.personal.ahead", n)
    }

    private var canStart: Bool { s.status?.service?.open == true && !usedUp }
    private var usedUp: Bool { s.status?.service?.left == 0 }

    /// Beside the button: how long it will really take, or why it can't start now.
    @ViewBuilder private var service: some View {
        if let v = s.status?.service {
            if !v.reachable {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    line(T("dictation.personal.service.unreachable"), .brandAttnInk)
                    InkLink(T("dictation.personal.retry")) { s.ask(offline: false) }.font(.system(size: 13))
                }
            } else if !v.open {
                line(T("dictation.personal.service.closed"), .brandAttnInk)
            } else if usedUp {
                line(PersonalModelText.failure("monthly_limit"), .brandAttnInk)
            } else if s.tally.enough {
                switch PersonalModel.Wait(ahead: v.ahead, minutes: v.minutes, workerOnline: v.workerOnline) {
                case .offline: line(T("dictation.personal.service.offline"))
                case .unknown: EmptyView()
                case .minutes(let m): line(T("dictation.personal.wait.start", PersonalModelText.duration(m)))
                case .ahead(let n, let m): line(aheadOfStart(n, m))
                }
            }
        }
    }

    // MARK: under way

    @ViewBuilder private func running(_ step: PersonalModel.Step) -> some View {
        let j = s.status?.job
        PersonalSteps(current: step)
        title(runningTitle(step, j)).padding(.top, 30)
        if step == .check, let j {
            line(checkLine(j)).padding(.top, 6)
        } else {
            if let f = fraction(step, j) { PersonalBar(value: f).frame(height: 6).padding(.top, 14) }
            line(runningLine(step, j)).padding(.top, 10)
            // the notification is the app's own: whoever quits now wouldn't hear of the sentences to check
            if step == .prepare { line(T("dictation.personal.run.check_soon")).padding(.top, 4) }
        }
        if let t = s.trouble, let why = PersonalModelText.trouble(t) {
            HStack(alignment: .center, spacing: 12) {
                line(why, .brandAttnInk)
                if t == "no_base", let b = s.status?.base {
                    if let p = downloads.progress(b.id) {
                        line("\(modelSize(p.done)) / \(modelSize(p.total))")
                    } else {
                        Button(T("dictation.personal.download", b.name, modelSize(b.sizeMB))) { s.downloadBase() }
                            .buttonStyle(SettingsOutlinedButtonStyle(compact: true))
                    }
                }
            }
            .padding(.top, 14)
        }
        if !s.packing {
            HStack(spacing: 10) {
                if step == .check { Button(TP("dictation.personal.check.button", max(1, j?.review ?? 1))) { s.openReview() }.buttonStyle(.brandTall) }
                Button(T("dictation.personal.cancel")) { s.question = .cancelTraining }
                    .buttonStyle(SettingsOutlinedButtonStyle()).disabled(s.work != nil)
                if s.work == .cancel { BrandSpinnerView(size: 14) }
            }
            .padding(.top, step == .check ? 18 : 24)
        }
    }

    private func runningTitle(_ step: PersonalModel.Step, _ j: PersonalModel.Job?) -> String {
        if s.packing || j == nil { return T("dictation.personal.run.packing") }
        switch step {
        case .upload: return s.trouble == "network" ? T("dictation.personal.run.upload_paused") : T("dictation.personal.run.upload")
        case .check: return TP("dictation.personal.run.check", max(1, j?.review ?? 1))
        case .prepare: return j?.state == "preparing" ? T("dictation.personal.run.prepare") : T("dictation.personal.run.waiting")
        case .train: return j?.state == "training" ? T("dictation.personal.run.train") : T("dictation.personal.run.waiting")
        }
    }

    /// Bytes sent, or the service's own progress; no bar where there is neither.
    private func fraction(_ step: PersonalModel.Step, _ j: PersonalModel.Job?) -> Double? {
        guard !s.packing, let j else { return nil }
        return step == .upload ? (j.total > 0 ? min(1, j.sent / j.total) : nil) : j.progress
    }

    private func runningLine(_ step: PersonalModel.Step, _ j: PersonalModel.Job?) -> String {
        guard !s.packing, let j else { return T("dictation.personal.run.keep_open") }
        if step == .upload {
            return Self.sentences([T("dictation.personal.run.sent", byteString(Int64(j.sent)), byteString(Int64(j.total))), T("dictation.personal.run.keep_open")])
        }
        let leave = step == .train ? T("dictation.personal.run.leave") : ""
        switch PersonalModel.Wait(ahead: j.ahead, minutes: j.minutes, workerOnline: j.workerOnline) {
        case .offline: return T("dictation.personal.run.offline")
        case .unknown: return leave
        case .minutes(let m): return Self.sentences([T("dictation.personal.wait", PersonalModelText.duration(m)), leave])
        case .ahead(let n, let m): return Self.sentences([ahead(n, m), leave])
        }
    }

    /// Whole sentences in a row: a space between them where the language has one.
    private static func sentences(_ s: [String]) -> String { s.filter { !$0.isEmpty }.joined(separator: Loc.isChinese ? "" : " ") }

    private func checkLine(_ j: PersonalModel.Job) -> String {
        let what = T("dictation.personal.check.detail")
        guard let d = j.reviewUntil else { return Self.sentences([what, T("dictation.personal.check.unchecked")]) }
        let f = DateFormatter()
        f.locale = Loc.locale
        f.setLocalizedDateFormatFromTemplate("MMMdjmm")
        return Self.sentences([what, T("dictation.personal.check.until", f.string(from: d))])
    }

    // MARK: what came of it

    @ViewBuilder private func finished(_ m: PersonalModel.Model) -> some View {
        if m.ready {
            title(m.active ? T("dictation.personal.done.active") : T("dictation.personal.done.ready"))
            if m.tested > 0 {
                line(m.broke > 0 ? T("dictation.personal.done.count.worse", m.tested, m.fixed, m.broke) : T("dictation.personal.done.count", m.tested, m.fixed)).padding(.top, 6)
            }
            HStack(spacing: 10) {
                if m.active {
                    Button(T("dictation.personal.use_stock")) { s.use(nil) }.buttonStyle(SettingsOutlinedButtonStyle())
                } else {
                    Button(T("dictation.personal.use")) { s.use(m.id) }.buttonStyle(.brandTall)
                }
                Button(T("dictation.personal.again")) { trainAgain() }.buttonStyle(SettingsOutlinedButtonStyle())
                if s.work == .use(m.id) || s.work == .stock { BrandSpinnerView(size: 14) }
            }
            .disabled(s.work != nil)
            .padding(.top, 18)
            if let c = s.cases[m.id], !c.isEmpty { cases(c) }
        } else {
            title(T("dictation.personal.done.no_gain"))
            line(T("dictation.personal.done.no_gain.detail")).padding(.top, 6)
            Button(T("dictation.personal.again")) { trainAgain() }.buttonStyle(SettingsOutlinedButtonStyle()).disabled(s.work != nil).padding(.top, 18)
        }
    }

    private func trainAgain() {
        s.again = true
        s.loadSources()
        s.ask(offline: false)
    }

    private func cases(_ all: [PersonalModel.Case]) -> some View {
        PhoneSection(T("dictation.personal.cases")) {
            ForEach(Array((allCases ? all : Array(all.prefix(5))).enumerated()), id: \.offset) { i, c in
                let d = PersonalModel.change(c.before, c.after)
                PhoneLine {
                    HStack(alignment: .center, spacing: SettingsMetrics.iconGap) {
                        PersonalPlayButton(audio: s.audio, id: "case-\(i)", url: c.audio.map { URL(fileURLWithPath: $0) }, from: c.start, to: c.end)
                            .frame(width: SettingsMetrics.iconSlot)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(PersonalDiff.before(d.before)).foregroundStyle(.secondary)
                            Text(PersonalDiff.text(d.after))
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(T("dictation.personal.cases.spoken", c.before, c.after))
                        .font(.system(size: 13)).lineSpacing(2).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if all.count > 5, !allCases {
                PhoneLine {
                    InkLink(T("dictation.personal.cases.all", all.count)) { allCases = true }.font(.system(size: 13))
                        .padding(.leading, SettingsMetrics.iconSlot + SettingsMetrics.iconGap)
                }
            }
        }
    }

    // MARK: it didn't finish

    @ViewBuilder private func failed(_ code: String) -> some View {
        title(T("dictation.personal.failed"))
        line(PersonalModelText.failure(code)).padding(.top, 6)
        HStack(spacing: 10) {
            Button(T("dictation.personal.retry")) { s.dropTraining(.retry) }.buttonStyle(.brandTall).disabled(s.work != nil)
            if s.work == .retry { BrandSpinnerView(size: 14) }
        }
        .padding(.top, 18)
    }

    // MARK: the trainings so far

    private func history(_ ms: [PersonalModel.Model]) -> some View {
        PhoneSection(T("dictation.personal.history")) {
            ForEach(ms) { m in
                PhoneRow(symbol: "waveform", title: day(m.created),
                         detail: [models.asrName(m.base), T("dictation.personal.minutes", PersonalModel.minutes(m.minutes))].joined(separator: " · ")) {
                    HStack(spacing: 10) {
                        if s.work == .delete(m.id) { BrandSpinnerView(size: 12) }
                        if m.active { StatusDot(tone: .good) }
                        Text(m.active ? T("dictation.personal.state.active") : m.ready ? T("dictation.personal.state.ready") : T("dictation.personal.state.no_gain"))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        RowMenu(label: T("dictation.lab.more"), visible: true) {
                            if m.ready, !m.active { Button(T("dictation.personal.menu.use")) { s.use(m.id) } }
                            if m.active { Button(T("dictation.personal.use_stock")) { s.use(nil) } }
                            Button(T("dictation.personal.menu.finder")) { s.showInFinder(m.id) }
                            Divider()
                            Button(T("dictation.personal.menu.delete"), role: .destructive) { s.question = .delete(m.id) }
                        }
                        .disabled(s.work != nil)
                    }
                }
            }
        }
    }

    private func day(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Loc.locale
        f.setLocalizedDateFormatFromTemplate(Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? "MMMdjmm" : "yMMMd")
        return f.string(from: d)
    }

    private var deleteAll: some View {
        HStack(spacing: 8) {
            Button(T("dictation.personal.delete_all")) { s.question = .deleteAll }
                .buttonStyle(SettingsOutlinedButtonStyle(compact: true)).disabled(s.work != nil)
            if s.work == .deleteAll { BrandSpinnerView(size: 12) }
        }
        .padding(.top, 36)
    }

    // MARK: questions

    private var questionTitle: String {
        switch s.question {
        case .cancelTraining?: return T("dictation.personal.ask.cancel")
        case .delete?: return T("dictation.personal.ask.delete")
        case .deleteAll?: return T("dictation.personal.ask.delete_all")
        case nil: return ""
        }
    }

    private func questionText(_ q: PersonalModelStore.Question) -> String {
        switch q {
        case .cancelTraining: return T("dictation.personal.ask.cancel.detail")
        case .delete(let id):
            return s.status?.active?.id == id ? T("dictation.personal.ask.delete.active") : T("dictation.personal.ask.delete.detail")
        case .deleteAll: return T("dictation.personal.ask.delete_all.detail")
        }
    }

    private func questionYes(_ q: PersonalModelStore.Question) -> String {
        switch q {
        case .cancelTraining: return T("dictation.personal.ask.cancel.yes")
        case .delete: return T("dictation.personal.delete")
        case .deleteAll: return T("dictation.personal.ask.delete_all.yes")
        }
    }
}

// MARK: - the minutes, the steps

/// The minutes against the least there has to be: the bar, and at its end "5.4 / 10 min"; once there is enough, the total.
/// `says`: what is still missing under it too (where no button says it).
struct PersonalMinutesBar: View {
    let tally: PersonalModel.Tally
    var says = false

    /// "4.6 more min needed"; nil: there is enough.
    static func gap(_ t: PersonalModel.Tally) -> String? {
        guard !t.enough else { return nil }
        return T(t.needsNew ? "dictation.personal.gap.new" : "dictation.personal.gap", PersonalModel.minutesUp(t.missing))
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                PersonalBar(value: tally.needsNew ? tally.fresh / PersonalModel.leastNewMinutes : tally.fraction).frame(height: 6)
                Text(tally.enough || tally.needsNew ? T("dictation.personal.minutes", PersonalModel.minutes(tally.total))
                     : T("dictation.personal.minutes.of", PersonalModel.minutes(tally.total), PersonalModel.minutes(tally.least)))
                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            }
            if says, let g = Self.gap(tally) { Text(g).font(.system(size: 13).monospacedDigit()) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A bar in the brand accent (a native one turns grey while the window isn't key).
struct PersonalBar: View {
    var value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(nsColor: .quaternaryLabelColor))
                Capsule().fill(Color.brandAccent).frame(width: value <= 0 ? 0 : max(g.size.height, g.size.width * CGFloat(min(1, value))))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: value)
        .accessibilityValue("\(Int(value * 100))%")
    }
}

/// Upload — Prepare — Check — Train: done ones with a check, the current one filled.
struct PersonalSteps: View {
    let current: PersonalModel.Step
    var body: some View {
        HStack(spacing: 10) {
            ForEach(PersonalModel.Step.allCases, id: \.rawValue) { st in
                if st != .upload { Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1).frame(minWidth: 16, maxWidth: 44) }
                step(st)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func step(_ st: PersonalModel.Step) -> some View {
        let done = st.rawValue < current.rawValue, now = st == current
        return HStack(spacing: 7) {
            ZStack {
                if done { Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).foregroundStyle(Color.brandOk) } else {
                    Circle().fill(now ? Color.brandAccent : Color.primary.opacity(0.08))
                    Text("\(st.rawValue + 1)").font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(now ? Color.white : Color.secondary)
                }
            }
            .frame(width: 18, height: 18)
            Text(name(st)).font(.system(size: 13, weight: now ? .semibold : .regular)).foregroundStyle(now ? Color.primary : Color.secondary)
        }
        .fixedSize()
        .accessibilityAddTraits(now ? .isSelected : [])
    }

    private func name(_ st: PersonalModel.Step) -> String {
        switch st {
        case .upload: return T("dictation.personal.step.upload")
        case .prepare: return T("dictation.personal.step.prepare")
        case .check: return T("dictation.personal.step.check")
        case .train: return T("dictation.personal.step.train")
        }
    }
}
