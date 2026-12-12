// Dictation → Settings → Saved info (常用信息): an address, a mailbox, a number kept under a name and typed when the name is
// said. One row each (the name, its content under it); Add… and Edit… are one small sheet. What is matched and where
// the content goes in: BlurtCore's DictationSavedInfo (docs/design/dictation.md §Saved info).
import SwiftUI
import BlurtCore

@MainActor
final class DictationSavedInfoModel: ObservableObject {
    @Published var items = DictationSavedInfoStore.shared.load()
    /// the sheet: a new one (empty), or the one being edited
    @Published var editing: SavedInfo?
    private var watch: NSObjectProtocol?

    init() {
        watch = NotificationCenter.default.addObserver(forName: DictationSavedInfoStore.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }
    deinit { watch.map(NotificationCenter.default.removeObserver) }

    func reload() { items = DictationSavedInfoStore.shared.load() }

    /// nil: stored; else what is wrong, for the line under the name.
    func save(_ i: SavedInfo) -> String? {
        let new = !items.contains { $0.id == i.id }
        switch DictationSavedInfoStore.shared.put(i) {
        case nil:
            emit(["event": "dictation_saved_info", "op": new ? "add" : "edit", "count": DictationSavedInfoStore.shared.load().count])
            reload()
            return nil
        case .nameTaken?: return T("dictation.saved.name_taken")
        case .empty?: return ""
        case .unreadable?: return T("dictation.saved.unreadable")
        }
    }

    func remove(_ i: SavedInfo) {
        guard let at = DictationSavedInfoStore.shared.remove(i.id) else { return }
        reload()
        emit(["event": "dictation_saved_info", "op": "remove", "count": items.count])
        var t = Island.Toast(text: T("dictation.words.removed", i.name), actionTitle: T("dictation.toast.undo"), action: { [weak self] in
            DictationSavedInfoStore.shared.put(i, at: at)
            self?.reload()
            emit(["event": "dictation_saved_info", "op": "undo_remove"])
        })
        t.overOpen = true
        t.key = "dictation.saved"
        t.seconds = 5
        island.toast(t)
    }
}

struct DictationSavedInfoGroup: View {
    @StateObject private var m = DictationSavedInfoModel()
    var enabled: Bool
    @State private var hovered: String?

    var body: some View {
        SettingsGroup("dictation.saved", footer: m.items.isEmpty ? nil : T("dictation.saved.note"), content: {
            Group {
                if m.items.isEmpty { SettingsLine { Hint(T("dictation.saved.none")) } }
                ForEach(m.items) { row($0) }
            }
            .disabled(!enabled)
        }, accessory: {
            Button(T("dictation.saved.add")) { m.editing = SavedInfo(name: "", text: "") }
                .buttonStyle(SettingsOutlinedButtonStyle(compact: true)).disabled(!enabled)
        })
        .sheet(item: $m.editing) { i in DictationSavedInfoSheet(m: m, item: i) { m.editing = nil }.buttonStyle(.automatic) }
        .onReceive(NotificationCenter.default.publisher(for: DictationPane.scrollRequest)) { n in
            // tests: `dictation settings-scroll saved:add` | `saved:edit` (the first one) | `saved:close`
            switch n.object as? String {
            case "saved:add": m.editing = SavedInfo(name: "", text: "")
            case "saved:edit": m.editing = m.items.first
            case "saved:close": m.editing = nil
            default: break
            }
        }
    }

    func row(_ i: SavedInfo) -> some View {
        SettingsLine(padding: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(i.name).font(.system(size: SettingsMetrics.titleSize)).foregroundStyle(enabled ? .primary : .secondary)
                    Text(i.text.split(whereSeparator: \.isNewline).joined(separator: " "))
                        .font(.system(size: SettingsMetrics.detailSize)).foregroundStyle(.secondary)
                }
                .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                RowMenu(label: T("dictation.saved.more", i.name), visible: true) {
                    Button(T("dictation.saved.edit")) { m.editing = i }
                    Divider()
                    Button(T("dictation.saved.remove"), role: .destructive) { m.remove(i) }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { if enabled { m.editing = i } }
            .contextMenu {
                Button(T("dictation.saved.edit")) { m.editing = i }
                Button(T("dictation.saved.remove"), role: .destructive) { m.remove(i) }
            }
            .accessibilityElement(children: .contain)
        }
    }
}

/// Add or edit one: its name and its text. Return saves from the name; the text may have lines of its own.
struct DictationSavedInfoSheet: View {
    @ObservedObject var m: DictationSavedInfoModel
    @State var item: SavedInfo
    var close: () -> Void
    @State private var problem: String?
    @FocusState private var focus: Int?

    private var new: Bool { !m.items.contains { $0.id == item.id } }
    private var ready: Bool {
        !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(T(new ? "dictation.saved.title.add" : "dictation.saved.title.edit"))
                .font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(T("dictation.saved.note")).font(.system(size: SettingsMetrics.detailSize)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text(T("dictation.saved.name")).gridColumnAlignment(.trailing)
                    VStack(alignment: .leading, spacing: 4) {
                        TextField(T("dictation.saved.name.placeholder"), text: $item.name)
                            .textFieldStyle(.roundedBorder).focused($focus, equals: 0).onSubmit(save)
                            .accessibilityLabel(T("dictation.saved.name"))
                        if let p = problem, !p.isEmpty {
                            Text(p).font(.system(size: SettingsMetrics.detailSize)).foregroundStyle(.red)
                        }
                    }
                }
                GridRow {
                    Text(T("dictation.saved.text"))
                    TextField(T("dictation.saved.text.placeholder"), text: $item.text, axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(2...6).focused($focus, equals: 1)
                        .accessibilityLabel(T("dictation.saved.text"))
                }
            }
            .font(.system(size: 13)).padding(.top, 16)
            HStack {
                Spacer()
                Button(T("dictation.saved.cancel"), action: close).keyboardShortcut(.cancelAction)
                Button(T("dictation.saved.save"), action: save).keyboardShortcut(.defaultAction).disabled(!ready)
            }
            .padding(.top, 18)
        }
        .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 18)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { focus = new ? 0 : 1 }
        .onChange(of: item.name) { _ in problem = nil }
    }

    private func save() {
        guard ready else { focus = item.name.isEmpty ? 0 : 1; return }
        problem = m.save(item)
        if problem == nil { close() } else { focus = 0 }
    }
}
