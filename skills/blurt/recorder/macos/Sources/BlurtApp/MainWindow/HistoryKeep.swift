// How long a history is kept, said over the history itself on every page that has one (2026-12-12; before, over
// Dictation's, in Cards' options, and in both places for Text & Translation): a quiet menu at the right end of the line
// over the list — "Keep for 30 days ⌄" — whose last item, where the history can be cleared, clears it.
//   Dictation            DictationHistoryLine (DictationKeep.swift)
//   Cards                at the end of History's heading; with no card at all, of the page's one line (CardsPage.swift)
//   Text & Translation   the line over the list (ScreenTextPage.swift)
// The settings search and links land on it (SettingsCatalog: `cards.history`, `screentext.history_keep`, …).
import AppKit
import SwiftUI
import BlurtCore

struct HistoryKeepMenu: View {
    /// what it sets, for VoiceOver and the tooltip ("Keep history for")
    let label: String
    /// the periods on offer, in days: -1 forever, 0 not kept; one set by hand in the config leads them
    let choices: [Int]
    let days: Int
    let choose: (Int) -> Void
    /// the last item: "Clear History…" (nil: this history isn't cleared as a whole)
    var clear: (title: String, enabled: Bool, action: () -> Void)?
    @State private var hover = false

    /// a period in the menu: "30 days", "Forever", "Don't keep"
    static func title(_ d: Int) -> String {
        d == 0 ? T("dictation.history.dont_keep") : d < 0 ? T("settings.screen_text.history.forever") : T("dictation.history.days", d)
    }
    /// the one in force, in the page's own words: "Keep for 30 days", "Keep forever", "Not saved"
    static func state(_ d: Int) -> String {
        d == 0 ? T("dictation.history.summary.off") : d < 0 ? T("dictation.history.kept_forever") : T("dictation.history.kept", T("dictation.history.days", d))
    }

    var body: some View {
        Menu {
            Picker(label, selection: Binding(get: { days }, set: { choose($0) })) {
                ForEach(choices.contains(days) ? choices : [days] + choices, id: \.self) { d in Text(Self.title(d)).tag(d) }
            }
            .pickerStyle(.inline)
            if let c = clear {
                Divider()
                Button(c.title, action: c.action).disabled(!c.enabled)
            }
        } label: {
            HStack(spacing: 4) {
                Text(Self.state(days)).font(.system(size: 12)).monospacedDigit()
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
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(Self.title(days))
    }
}

// MARK: - Cards

/// How long cards used in other apps stay in History (record.cards.history_days: 7, the default, 30, -1; BlurtCore
/// TakenCaptures). A shorter choice moves what is past it to the Trash at once (Snapper.expireTaken).
struct CardsKeepMenu: View {
    @State private var days = Snapper.historyDays

    var body: some View {
        HistoryKeepMenu(label: T("settings.cards.history"), choices: TakenCaptures.choices, days: days) { days = $0; Self.keep($0) }
            .settingAnchor("cards.history", "cards.history_section")
            .padding(.trailing, -6)         // the chevron on the column's edge, its wash past it
            .onAppear { days = Snapper.historyDays }
            .onReceive(NotificationCenter.default.publisher(for: .blurtTakenChanged)) { _ in days = Snapper.historyDays }
    }

    static func keep(_ d: Int) {
        setRecordConfig("cards.history_days", TakenCaptures.configValue(d))
        emit(["event": "cards_history_days", "days": d])
        // what is past the new days goes now; the page reads them again either way
        if snapper.expireTaken() == 0 {
            NotificationCenter.default.post(name: .blurtTakenChanged, object: nil, userInfo: ["count": snapper.recentlyTaken.count])
        }
    }
}

// MARK: - Text & Translation

/// record.screen_text.history_days: 7, 30 (the default), -1, 0. A shorter period, or Don't keep, that would delete entries
/// asks first ("Delete 12 entries?", the founder 2026-11-21); so does Clear History….
struct ScreenTextKeepMenu: View {
    @ObservedObject var m: ScreenTextPageModel

    var body: some View {
        HistoryKeepMenu(label: T("settings.screen_text.history.keep"), choices: [7, 30, -1, 0], days: m.keepDays, choose: m.pickKeepDays,
                        clear: (T("settings.screen_text.history.clear"), !m.entries.isEmpty, m.askClear))
            .settingAnchor("screentext.history_keep", "screentext.history", "screentext.history_section")
            .padding(.trailing, -6)         // the chevron on the column's edge, its wash past it
    }
}

extension ScreenTextPageModel {
    func pickKeepDays(_ d: Int) {
        guard d != keepDays else { return }
        let n = ScreenTextHistory.shared.wouldPrune(days: d)
        emit(["event": "screen_text_setting", "key": "history_days_asked", "days": d, "would_delete": n])
        if n > 0, !ask(T("settings.screen_text.history.shorten.title", n),
                       d == 0 ? T("settings.screen_text.history.shorten.off", n)
                           : T("settings.screen_text.history.shorten.message", T("dictation.history.days", d)),
                       confirm: T("settings.screen_text.history.shorten.confirm")) {
            objectWillChange.send()         // the menu shows the period kept again
            emit(["event": "screen_text_setting", "key": "history_days_cancelled", "days": d])
            return
        }
        ScreenTextCopy.setHistoryDays(d)
        emit(["event": "screen_text_setting", "key": "history_days", "days": d])
        reload()        // (and again once the older ones are gone: .blurtScreenTextChanged)
    }

    func askClear() {
        guard !entries.isEmpty, ask(T("settings.screen_text.history.clear.title"), T("settings.screen_text.history.clear.message", entries.count),
                                    confirm: T("settings.screen_text.history.clear.confirm")) else { return }
        ScreenTextHistory.shared.clear()
        NotificationCenter.default.post(name: .blurtScreenTextChanged, object: nil)
        emit(["event": "screen_text_setting", "key": "history_clear"])
    }

    /// Cancel is the default. Test builds answer with BLURT_TEST_CONFIRM (yes | no) instead of the alert.
    private func ask(_ title: String, _ message: String, confirm: String) -> Bool {
        let env = ProcessInfo.processInfo.environment
        if let a = env["BLURT_TEST_CONFIRM"], env["BLURT_TEST_COMMANDS"] == "1" { return a == "yes" }
        let a = NSAlert()
        a.alertStyle = .warning
        a.icon = NSApp.applicationIconImage
        a.messageText = title
        a.informativeText = message
        a.addButton(withTitle: T("settings.screen_text.history.cancel")).keyEquivalent = "\r"
        let yes = a.addButton(withTitle: confirm)
        yes.hasDestructiveAction = true
        yes.keyEquivalent = ""
        return a.runModal() == .alertSecondButtonReturn
    }
}
