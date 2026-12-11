// Settings → Dictation → Style by app: the apps the user dictates into (from the history, most used first) and the ones
// with a style of their own, each with a pop-up; the rest behind "More apps", any other through Add App…. Which apps,
// in what order, and what a choice stores: BlurtCore's DictationStyleApps. A dictation's detail changes the same
// setting (DictationAppStyleMenu, MainWindow/DictationPage.swift).
import AppKit
import SwiftUI
import BlurtCore

extension Dictation {
    /// The styles in effect (with polish off, every app is Verbatim whatever is stored for it).
    static var appStyles: DictationStyleConfig { DictationStyleApps.effective(styleConfig, polishOff: !polishOn) }

    /// An app's own style (nil: the default again), from Settings or a dictation's detail.
    static func setAppStyle(_ s: DictationStyle?, for bundle: String, via: String) {
        let r = DictationStyleApps.set(s, for: bundle, in: styleConfig, polishOff: !polishOn)
        setStyleConfig(r.config)
        set("polish", r.polish)
        shared.apply()
        emit(["event": "dictation_setting", "key": "styles.apps", "bundle": bundle, "value": s?.rawValue ?? "default", "via": via])
    }

    /// The pop-up's choices for an app: the default, named by the style it stands for, then the four styles.
    static func appStyleChoices(_ bundle: String, _ config: DictationStyleConfig) -> [(value: DictationStyle?, title: String)] {
        [(nil, T("dictation.style.follow", styleName(DictationStyleApps.inherited(bundle, config))))]
            + DictationStyle.allCases.map { ($0, styleName($0)) }
    }

    /// An app a style can be set for: on this Mac, and not Blurt itself.
    static func takesStyle(_ bundle: String) -> Bool {
        bundle != Bundle.main.bundleIdentifier && !bundle.hasPrefix(DictationInsert.productionBundleID)
            && NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil
    }
}

struct DictationAppStylesGroup: View {
    @ObservedObject var m: DictationSettings
    @State private var more = false

    var body: some View {
        let rows = DictationStyleApps.rows(used: m.usedApps.map(\.bundle), config: m.appStyles, kept: m.keptApps, added: m.addedApps)
        SettingsGroup("dictation.apps", content: {
            Group {
                if rows.shown.isEmpty { SettingsLine { Hint(T("dictation.style.apps.none")) } }
                ForEach(rows.shown, id: \.self) { row($0) }
                if !rows.more.isEmpty {
                    SettingsLine(padding: 0) { moreToggle(rows.more.count) }
                    if more { ForEach(rows.more, id: \.self) { row($0) } }
                }
            }
            .disabled(!m.enabled)
        }, accessory: {
            Button(T("dictation.style.apps.add")) { addApps() }.buttonStyle(SettingsOutlinedButtonStyle(compact: true))
                .disabled(!m.enabled)
        })
        .onReceive(NotificationCenter.default.publisher(for: DictationPane.scrollRequest)) { n in
            if n.object as? String == "more_apps" { more.toggle() }         // tests: `dictation settings-scroll more_apps`
        }
    }

    func row(_ b: String) -> some View {
        let name = AppNames.displayOrUnknown(name: m.usedApps.first { $0.bundle == b }?.name, bundle: b)
        return SettingsLine(padding: 8) {
            HStack(spacing: SettingsMetrics.iconGap) {
                DictationAppIcon(bundle: b, name: name, size: SettingsMetrics.iconSlot)
                Text(name).font(.system(size: SettingsMetrics.titleSize)).foregroundStyle(m.enabled ? .primary : .secondary)
                    .lineLimit(1).truncationMode(.tail)
                    .gridProbe(.iconText, name)
                if m.appStyles.learned.contains(b) { Badge(T("dictation.style.learned")) }
                Spacer(minLength: 8)
                ChoicePopup(label: name, choices: Dictation.appStyleChoices(b, m.appStyles),
                            selection: Binding(get: { m.appStyles.apps[b] }, set: { m.setStyle($0, forApp: b) }),
                            dividers: [1], quiet: m.appStyles.apps[b] == nil)
                    .gridProbe(.trailing, name)
            }
            .accessibilityElement(children: .contain)
        }
    }

    /// As the model library's "More models".
    func moreToggle(_ n: Int) -> some View {
        Button { withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.15)) { more.toggle() } } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(more ? 90 : 0))
                Text(T("dictation.style.apps.more", n)).font(.system(size: SettingsMetrics.detailSize))
                Spacer()
            }
            .foregroundStyle(.secondary)
            .padding(.vertical, SettingsMetrics.rowPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(more ? "1" : "0")
    }

    private func addApps() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = T("settings.general.agent_apps.add_prompt")
        let done: (NSApplication.ModalResponse) -> Void = { r in
            if r == .OK { m.addApps(panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }) }
        }
        if let w = NSApp.keyWindow { panel.beginSheetModal(for: w, completionHandler: done) } else { done(panel.runModal()) }
    }
}
