// The line over the dictation history: how many there are on the left ("3 of 9 dictations" while searching), how long they
// are kept on the right, in a menu whose last item clears them (2026-12-11; before, two rows of Settings → Dictation that
// none of seven simulated users found). The one place these are, next to what they are about; the settings search lands
// here (SettingsCatalog "dictation.history"). Keeping the audio is an option of the page (Settings/DictationPane.swift).
// A shorter period, Don't keep or Clear History… that would delete something asks first, in a sheet
// (DictationQuestionSheet): Cancel is the default.
// Tests: `dictation settings-scroll retention:N | answer:yes|no | clear` (DictationPane.scrollRequest), as a person would
// pick in the menu and answer.
import AppKit
import SwiftUI
import BlurtCore

@MainActor
final class DictationHistoryKeep: ObservableObject {
    static let shared = DictationHistoryKeep()
    @Published private(set) var days = Dictation.retentionDays
    /// the question showing (Clear History…, a shorter period), as a sheet on the window
    @Published var question: DictationQuestion?
    private var answered: ((Bool) -> Void)?
    private var keys: Any?

    static let choices = [7, 30, 90, 365, 0]

    private init() {
        NotificationCenter.default.addObserver(forName: Dictation.settingsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        let d = Dictation.retentionDays
        if d != days { days = d }
    }

    /// A shorter period, or Don't keep, that would delete saved dictations asks first ("Delete 12 dictations?", Cancel
    /// the default) — before, the choice deleted them at once while Clear History… asked (the founder, 2026-11-21). A
    /// longer one, or one that deletes nothing, applies at once.
    func choose(_ d: Int) {
        guard d != days else { return }
        let n = d < days || d == 0 ? DictationHistory.shared.wouldPrune(days: d) : 0
        guard n > 0, question == nil else { return set(d) }
        emit(["event": "dictation_retention_ask", "days": d, "count": n])
        ask(DictationQuestion(title: TP("dictation.history.shorten.title", n),
                              message: Self.paragraph(d == 0 ? T("dictation.history.shorten.off")
                                                      : T("dictation.history.shorten.days", T("dictation.history.days", d)),
                                                      T("dictation.history.clear.undo")),
                              confirm: T("dictation.history.shorten.confirm"))) { [weak self] yes in
            emit(["event": "dictation_retention", "days": d, "deleted": yes ? n : 0, "answer": yes ? "delete" : "cancel"])
            if yes { self?.set(d) } else { self?.objectWillChange.send() }      // the menu shows the old period again
        }
    }

    private func set(_ d: Int) {
        days = d
        Dictation.set("retention_days", d == 30 ? nil : d)
        Dictation.shared.apply()
        emit(["event": "dictation_setting", "key": "retention_days", "value": d == 30 ? "default" : "\(d)"])
        DictationHistory.shared.keepNothing = d == 0
        DispatchQueue.global(qos: .utility).async { DictationHistory.shared.prune(days: d) }
    }

    /// Saved dictations whose recording is still on disk (Keep the audio, a failed take kept for Retry, the Lab's
    /// "keep the next N"): the clear question names recordings only when there are some.
    private func savedRecordings(_ entries: [DictationEntry]) -> Int {
        let h = DictationHistory.shared, fm = FileManager.default
        return entries.filter { e in e.audio.map { fm.fileExists(atPath: h.resolve($0).path) } ?? false }.count
    }

    /// Clear History…: the app icon, the question, then in one short paragraph what goes (the count; the recordings only
    /// when some are kept) and that it can't be undone. Cancel is the default (↩ and Esc both keep the history).
    func askClear() {
        let saved = DictationHistory.shared.load()
        guard !saved.isEmpty, question == nil else { return }
        let audio = savedRecordings(saved)
        emit(["event": "dictation_clear_ask", "count": saved.count, "recordings": audio])
        ask(DictationQuestion(title: T("dictation.history.clear.title"),
                              message: Self.paragraph(TP(audio > 0 ? "dictation.history.clear.message_audio" : "dictation.history.clear.message", saved.count),
                                                      T("dictation.history.clear.undo")),
                              confirm: T("dictation.history.clear.confirm"))) { yes in
            emit(["event": "dictation_clear", "cleared": yes])
            guard yes else { return }
            DictationHistory.shared.clear()
            DictationHistoryWindow.shared.reloadIfOpen()
        }
    }

    /// Two sentences as one paragraph: a space between them in English, none in Chinese.
    private static func paragraph(_ a: String, _ b: String) -> String { a + (Loc.isChinese ? "" : " ") + b }

    private func ask(_ q: DictationQuestion, then: @escaping (Bool) -> Void) {
        answered = then
        question = q
        // ↩ and Esc both answer Cancel, wherever the focus is in the sheet (a SwiftUI button takes only one of the two)
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard [36, 53, 76].contains(e.keyCode), e.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                  e.window?.sheetParent is MainWindow, let self = self, self.question != nil else { return e }
            self.answer(false)
            return nil
        }
    }

    /// The answer, once: the sheet closes and the asker hears yes (the destructive button) or no (Cancel, ↩, Esc, or
    /// the sheet closed any other way).
    func answer(_ yes: Bool) {
        if let k = keys { NSEvent.removeMonitor(k); keys = nil }
        let then = answered
        answered = nil
        question = nil
        then?(yes)
    }
}

struct DictationHistoryLine: View {
    @ObservedObject var m: DictationHistoryModel
    @ObservedObject private var keep = DictationHistoryKeep.shared
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Text(m.subtitle).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 8)
            menu
        }
        .frame(height: 24)
        .padding(.leading, DictationPageHeader.titleInset).padding(.trailing, 12)
        .padding(.bottom, 2)
        .modifier(FlashLanding(place: SettingsPlace("dictation", .main)))
        .sheet(item: Binding(get: { keep.question }, set: { if $0 == nil, keep.question != nil { keep.answer(false) } })) { q in
            DictationQuestionSheet(q: q) { keep.answer($0) }
        }
        .onAppear { keep.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: DictationPane.scrollRequest)) { n in
            guard let id = n.object as? String else { return }
            if id.hasPrefix("retention:"), let d = Int(id.dropFirst("retention:".count)) { keep.choose(d) }
            else if id.hasPrefix("answer:") { keep.answer(id == "answer:yes") }
            else if id == "clear" { keep.askClear() }
        }
    }

    static func title(_ d: Int) -> String {
        d == 0 ? T("dictation.history.dont_keep") : T("dictation.history.days", d)
    }

    private var menu: some View {
        Menu {
            Picker(T("dictation.history.keep"), selection: Binding(get: { keep.days }, set: { keep.choose($0) })) {
                // a period set by hand in the config is one of the choices too
                ForEach(DictationHistoryKeep.choices.contains(keep.days) ? DictationHistoryKeep.choices : [keep.days] + DictationHistoryKeep.choices,
                        id: \.self) { d in Text(Self.title(d)).tag(d) }
            }
            .pickerStyle(.inline)
            Divider()
            Button(T("dictation.history.clear")) { keep.askClear() }.disabled(m.entries.isEmpty)
        } label: {
            HStack(spacing: 4) {
                Text(keep.days == 0 ? T("dictation.history.summary.off") : T("dictation.history.kept", T("dictation.history.days", keep.days)))
                    .font(.system(size: 12)).monospacedDigit()
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(hover ? .primary : .secondary)
            .padding(.horizontal, 6).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(hover ? 0.06 : 0)))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize()
        .onHover { hover = $0 }
        .help(T("dictation.history.keep"))
        .accessibilityLabel(T("dictation.history.keep"))
        .accessibilityValue(Self.title(keep.days))
        .settingAnchor("dictation.history_keep", "dictation.history_saved", "dictation.history")
    }
}
