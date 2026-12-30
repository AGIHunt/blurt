// Voice edit (docs/design/voice-edit.md): say what to change, and the text in the field changes. ⌥E (tap to start, tap to finish, or held), or the
// phone's 修改 key. A take that listens like any other (Dictation.startEdit), whose words are the instruction: never typed, never in the history.
// Finding the text is BlurtCore's DictationEditTarget; what the instruction means is the model's (polish.py `edit`); this reads, asks and writes.
//
// Where it writes, and how it can tell that the text is still the same:
//  • a field Accessibility reads: read when the words are in, read again before writing, one span selected and pasted over;
//  • a terminal (its value is the whole screen) or a focus that reads blank though a dictation just went in there: the last dictation, while
//    nothing was typed or clicked since, taken back with ⌫;
//  • a field it can't read (WeChat): copied: the user's selection, else everything, when the last dictation is in it.
import AppKit
import BlurtCore
import BlurtRemoteKit
import Carbon.HIToolbox

/// What dictation put in last, for "the sentence I just said". `touched`: a key or a click came since.
struct DictationTyped {
    var text: String
    let bundle: String?
    let frontKey: String
    var touched = false
    /// what the dictations right before it put in, with nothing typed in between: "several takes, then one edit", also in a terminal
    var earlier = ""
}

/// One edit, from its words to Undo.
final class DictationEdit {
    enum Place {
        case field(DictationField)
        /// the last dictation, at the cursor: ⌫ and type
        case typed
        /// the text is selected (by the user, or by ⌘A: `all`) in a field that can't be read
        case selected(all: Bool)
    }
    let id: String
    let phone: Bool
    let frontKey: String
    var place: Place = .typed
    var byKeys: Bool { if case .typed = place { return true }; return false }
    var target = DictationEditTarget.Target(kind: .beforeCursor, range: NSRange(location: 0, length: 0), text: "")
    var answer = Answer()
    var cancelled = false
    /// which of its preview's lines is up (one replaced by the same without its keys isn't a Discard)
    var shown = 0
    /// a key or a click came since this edit last looked at the text (fields that can't be read)
    var touched = false

    struct Answer {
        var rewrite = false
        var span = NSRange(location: 0, length: 0)
        var text = "", result = ""
        var changes: [(old: String, new: String)] = []
        /// the first of them, cut to fit a line
        var brief: [(old: String, new: String)] = []
        var remember: [String] = []
    }
    init(id: String, phone: Bool, frontKey: String) { self.id = id; self.phone = phone; self.frontKey = frontKey }

    /// the old and new text of the span, and where it starts in the field
    var old: String { (target.text as NSString).substring(with: answer.span) }
    var start: Int { target.range.location + answer.span.location }
}

extension Dictation {
    static let editHold = 0.3       // a key held this long before it comes up was held to talk
    private static let editTimeout = 10.0

    private func say(_ key: String) -> String { Loc.t("dictation.edit.\(key)", table: "Dictation") }

    // MARK: the key

    /// ⌥E or the phone's key. Down: start, or finish the edit that listens. Up after a hold: finish.
    func editKey(down: Bool, phone: Bool, click: Bool = false) {
        guard down else {
            let at = editDownAt
            editDownAt = nil
            if editListening, let t = at, CACurrentMediaTime() - t >= Dictation.editHold { toggle() }
            return
        }
        if listening {
            editDownAt = nil
            if editListening { toggle() }          // a dictation listening keeps its words: the key does nothing
            return
        }
        guard editWork == nil else { return }      // the last one is still being made
        guard Dictation.enabled else { return editEnded(.failed, phone: phone) }
        guard DictationCloud.editPayload() != nil else {
            editLine("needs_cloud", icon: .warning, action: ("dictation.translate.toast.setup", {
                AppEnvironment.settings?.show(pane: "speech/speech.services")
            }))
            return editEnded(.failed, phone: phone, notice: "needs_cloud")
        }
        dropPreview(phoneKnows: phone)
        editDownAt = CACurrentMediaTime()
        guard startEdit(phone: phone) else { editDownAt = nil; return editEnded(.failed, phone: phone) }
        if click {
            editDownAt = nil                     // a click isn't held
            countTip("edit_offered", to: 0)
        } else if !phone {
            countTip("edit_key", to: min(3, ((Config.shared["app.dictation_tips"] as? [String: Int])?["edit_key"] ?? 0) + 1))
        }
        nothingToEdit()
    }

    /// The phone went away with its key held: half an instruction isn't one. (A dictation keeps what was said: the words are right as far as they go.)
    func dropPhoneEdit() {
        editDownAt = nil
        guard editListening, editFromPhone else { return }
        cancel(quietly: true)
    }

    /// An empty field is said at once, not after the user has spoken an instruction for it.
    private func nothingToEdit() {
        let id = entryID, typed = usableTyped() != nil
        readField { [weak self] _, now in
            guard let self = self, self.editListening, self.entryID == id, !typed, self.takes.isEmpty, let f = now,      // a dictation may still be on its way
                  DictationEditTarget.find(in: f.text, selection: f.selection, lastTyped: nil) == .blank else { return }
            let phone = self.editFromPhone
            self.cancel(quietly: true)
            let bundle = DictationInsert.testMode ? self.testStyleBundle : NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            let why = DictationAppCategory.isTerminal(bundle: bundle) ? "terminal" : "nothing_here"
            self.editLine(why)
            self.editEnded(.failed, phone: phone, notice: why)
        }
    }

    /// The field with the focus and its text, read off the main thread (a test build's on it).
    private func readField(_ then: @escaping (DictationField?, (text: String, selection: NSRange)?) -> Void) {
        if let own = DictationInsert.ownTextField() { return then(own, own.read()) }
        if DictationInsert.testMode { let f = DictationField.focused(); return then(f, f?.read()) }
        DispatchQueue.global(qos: .userInitiated).async {
            let f = DictationField.focused(), now = f?.read()
            DispatchQueue.main.async { then(f, now) }
        }
    }

    /// The last dictation, when it can be taken back: the same app in front, nothing typed or clicked since, and a listener that would know.
    private func usableTyped() -> DictationTyped? {
        guard let t = lastTyped, !t.touched, t.frontKey == currentFrontKey, hearsKeys || DictationInsert.testMode,
              DictationEditTarget.canRetype(t.text) else { return nil }
        return t
    }

    // MARK: the words are in

    func runEdit(_ take: DictationTake, instruction: String) {
        let e = DictationEdit(id: take.id, phone: take.editFromPhone, frontKey: currentFrontKey)
        editWork = e
        updatePhase()
        try? FileManager.default.removeItem(at: take.wav)
        LiveTranscript.shared.hold(instruction, session: take.liveSession)
        LiveTranscript.shared.setFoot(editFoot(listening: false), session: take.liveSession)
        // a remote computer's window in front: its text is on that computer, and so is its edit key
        if !DictationInsert.testMode, ViewerWindowController.dictationTarget() != nil { return fail(e, "unsupported") }
        find(e) { [weak self] in self?.ask(e, instruction) }
    }

    /// Where the text is: the rules at the top of this file.
    private func find(_ e: DictationEdit, _ then: @escaping () -> Void) {
        let bundle = DictationInsert.testMode ? testStyleBundle : NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        func typed() -> Bool {
            guard let t = usableTyped() else { return false }
            let all = t.earlier + t.text, run = !t.earlier.isEmpty && DictationEditTarget.canRetype(all)
            e.place = .typed
            e.target = .init(kind: run ? .beforeCursor : .lastInsertion, range: NSRange(location: 0, length: ((run ? all : t.text) as NSString).length),
                             text: run ? all : t.text, justSaid: run ? t.text : "")
            if run { lastTyped?.text = all; lastTyped?.earlier = "" }       // what ⌫ takes back, from here on
            return true
        }
        if DictationAppCategory.isTerminal(bundle: bundle) {
            guard typed() else { return fail(e, "terminal") }   // a selection there is never read: "select it first" was no help
            // ⌫ only over words the screen shows (a paste vim took for commands isn't there); a screen that can't be read is trusted
            return readField { [weak self] _, now in
                guard let self = self, !e.cancelled else { return }
                if !DictationInsert.testMode, let s = now?.text, !DictationEditTarget.blank(s), !DictationEditTarget.shows(s, e.target.text) {
                    return self.fail(e, "terminal")
                }
                then()
            }
        }
        let said = lastTyped?.frontKey == currentFrontKey ? lastTyped?.text : nil
        readField { [weak self] field, now in
            guard let self = self, !e.cancelled else { return }
            if let f = field, let n = now {
                switch DictationEditTarget.find(in: n.text, selection: n.selection, lastTyped: said) {
                case .target(let t):
                    e.place = .field(f)
                    e.target = t
                    return then()
                case .tooLong: return self.fail(e, "too_long")
                // reads blank though words just went in (a terminal inside an editor): those words
                case .blank: return typed() ? then() : self.fail(e, "nothing_here")
                }
            }
            // code editors copy the whole line when nothing is selected: what came back couldn't be told from a selection
            guard !DictationInsert.testMode, !DictationInsert.effectiveSecureInput(), DictationInsert.focusedElement().secure == false,
                  DictationAppCategory.of(bundle: bundle) != .code else { return typed() ? then() : self.fail(e, "unsupported") }
            DictationInsert.copySelection(all: said) { text, all in
                guard !e.cancelled else { return }
                guard let t = text else { return typed() ? then() : self.fail(e, "unreadable") }
                e.place = .selected(all: all)
                let n = (t as NSString).length
                guard n <= DictationEditTarget.selectionMax else { return self.fail(e, "too_long") }
                e.target = .init(kind: all ? .beforeCursor : .selection, range: NSRange(location: 0, length: n), text: t,
                                 justSaid: all && said != t && t.hasSuffix(said ?? "\0") ? said ?? "" : "")
                then()
            }
        }
    }

    private func ask(_ e: DictationEdit, _ instruction: String) {
        guard !e.cancelled else { return }
        let t = e.target
        var req: [String: Any] = ["cmd": "edit", "target": DictationEditTarget.plainBreaks(t.text), "kind": t.kind.rawValue, "instruction": instruction, "before": DictationSavedInfo.mask(t.before, DictationSavedInfoStore.shared.load()),
                                  "after": DictationSavedInfo.mask(t.after, DictationSavedInfoStore.shared.load()), "just_said": t.justSaid, "vocab": DictationVocabulary.shared.payload(),
                                  "timeout": Dictation.editTimeout]
        if let c = DictationCloud.editPayload() { req["cloud"] = c }
        let t0 = CACurrentMediaTime()
        DispatchQueue.global(qos: .userInitiated).async {
            let until = Date().addingTimeInterval(Dictation.loadBudget)
            while !WarmServer.running("polish-serve"), Date() < until, !e.cancelled { usleep(50_000) }
            let r = WarmServer.call("polish-serve", req, timeout: Dictation.editTimeout + 2)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !e.cancelled, self.editWork === e else { return }
                emit(["event": "dictation_edit", "id": e.id, "kind": r?["kind"] ?? NSNull(), "reason": r?["reason"] ?? r?["code"] ?? NSNull(),
                      "target": t.kind.rawValue, "chars": t.text.count, "ms": Int((CACurrentMediaTime() - t0) * 1000), "tries": r?["tries"] ?? NSNull()])
                self.answered(e, r)
            }
        }
    }

    private func answered(_ e: DictationEdit, _ r: [String: Any]?) {
        guard let r = r else { return fail(e, "no_answer") }
        guard r["ok"] as? Bool == true else {
            switch r["code"] as? String {
            case "cloud_network"?: return fail(e, "offline")
            case "cloud_timeout"?: return fail(e, "no_answer")
            case "cloud_auth"?, "cloud_config"?: return fail(e, "key", settings: true)
            case "cloud_rate_limited"?: return fail(e, "quota", settings: true)
            default: return fail(e, "failed")
            }
        }
        let n = (e.target.text as NSString).length
        guard let kind = r["kind"] as? String, kind != "none", let a = r["start"] as? Int, let b = r["end"] as? Int, 0 <= a, a <= b, b <= n,
              let text = r["text"] as? String, let result = r["result"] as? String else {
            switch r["reason"] as? String {
            case "no_change"?: return fail(e, "no_change", outcome: .nothing)
            case "not_found"?: return fail(e, "not_found")
            case "too_long"?: return fail(e, "too_long")
            default: return fail(e, "failed")
            }
        }
        e.answer = .init(rewrite: kind == "rewrite", span: NSRange(location: a, length: b - a), text: text, result: result,
                         changes: (r["changes"] as? [[String: Any]] ?? []).map { ($0["old"] as? String ?? "", $0["new"] as? String ?? "") },
                         brief: (r["brief"] as? [[String: Any]] ?? []).map { ($0["old"] as? String ?? "", $0["new"] as? String ?? "") },
                         remember: r["remember"] as? [String] ?? [])
        e.answer.rewrite ? preview(e) : write(e)
    }

    // MARK: a rewrite is shown first

    private func preview(_ e: DictationEdit) {
        finishWork(e)
        editPreview = e
        showPreview(e, keys: holdPreviewKeys(e))
        editEnded(.preview, phone: e.phone, changes: max(1, e.answer.changes.count), text: e.answer.result)
    }

    private func showPreview(_ e: DictationEdit, keys: Bool) {
        e.shown += 1
        let n = e.shown
        var t = Island.Toast(text: say("preview"), actionTitle: say("apply") + (keys ? "  ↩" : ""), action: { [weak self] in self?.applyEdit(via: "island") })
        // its line breaks are part of what is judged
        t.quote = e.answer.result.count > 400 ? String(e.answer.result.prefix(400)) + "…" : e.answer.result
        t.quoteLines = 8
        t.secondTitle = say("discard") + (keys ? "  Esc" : "")
        t.second = { [weak self] in self?.discardEdit(via: "island") }
        t.gone = { [weak self] in if self?.editPreview === e, e.shown == n { self?.discardEdit(via: "gone") } }
        t.seconds = .infinity
        t.key = Dictation.toastKey
        island.toast(t)
    }

    /// ↩ writes the rewrite and Esc drops it, for as long as nothing else is typed or clicked and the same app is in front: the eye is on the preview,
    /// and a ↩ that went to the chat behind it would send the old text. Not when the phone asked (its own buttons do it), nor where nothing would
    /// tell Blurt that the user went on to something else.
    private func holdPreviewKeys(_ e: DictationEdit) -> Bool {
        guard !e.phone, hearsKeys || DictationInsert.testMode, !e.touched, e.frontKey == currentFrontKey, !DictationInsert.effectiveSecureInput() else { return false }
        // a test build says it has them but never takes them: they are the real user's, in every app
        if !DictationInsert.testMode || ProcessInfo.processInfo.environment["BLURT_TEST_REAL_HOTKEYS"] == "1" {
            guard registerHotkey(.editApply, key: kVK_Return, mods: 0) == noErr else { return false }
            guard registerHotkey(.editDiscard, key: kVK_Escape, mods: 0) == noErr else { unregisterHotkey(.editApply); return false }
        }
        previewKeys = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self, let e = self.editPreview, e.frontKey != self.currentFrontKey else { return }
            self.previewKeysGo()
        }
        return true
    }

    private func dropPreviewKeys() -> Bool {
        guard let o = previewKeys else { return false }
        NSWorkspace.shared.notificationCenter.removeObserver(o)
        previewKeys = nil
        unregisterHotkey(.editApply)
        unregisterHotkey(.editDiscard)
        return true
    }

    /// The user went on: ↩ and Esc are the app's again, and the buttons stop naming them.
    private func previewKeysGo() {
        guard dropPreviewKeys(), let e = editPreview else { return }
        showPreview(e, keys: false)
    }

    func applyEdit(via: String) {
        guard let e = editPreview, editWork == nil, !listening else { return }
        if via == "key" { previewReturnAt = CACurrentMediaTime() }
        _ = dropPreviewKeys()
        editPreview = nil
        emit(["event": "dictation_edit_apply", "id": e.id, "via": via])
        island.dropToasts(key: Dictation.toastKey)
        editWork = e
        updatePhase()
        write(e)
    }

    func discardEdit(via: String) {
        guard let e = editPreview else { return }
        _ = dropPreviewKeys()
        editPreview = nil
        emit(["event": "dictation_edit_discard", "id": e.id, "via": via])
        island.dropToasts(key: Dictation.toastKey)
        if case .selected(all: true) = e.place, !e.touched, e.frontKey == currentFrontKey { DictationInsert.press(kVK_RightArrow) }
        editEnded(.nothing, phone: e.phone)
    }

    /// Another take starts: the preview goes, the text it selected stays selected for it.
    /// `phoneKnows`: the phone's own key did it, and its preview is gone already.
    func dropPreview(phoneKnows: Bool) {
        guard let e = editPreview else { return }
        _ = dropPreviewKeys()
        editPreview = nil
        island.dropToasts(key: Dictation.toastKey)
        editEnded(.nothing, phone: e.phone && !phoneKnows)
    }

    // MARK: writing

    private func write(_ e: DictationEdit) {
        let a = e.answer
        DictationWatch.shared.stop("edit")
        inserting = true
        put(e, at: NSRange(location: e.start, length: a.span.length), old: e.old, new: a.text, whole: a.result, tail: e.target.text) { [weak self] why in
            guard let self = self else { return }
            self.inserting = false
            if let w = why {
                guard w == "refused" else { return self.fail(e, w) }
                // the place can't be written: the user still gets what they asked for
                DictationInsert.copy(a.result)
                self.finishWork(e)
                self.editLine("copied", icon: .copy)
                return self.editEnded(.copied, phone: e.phone)
            }
            self.finishWork(e)
            self.lastPaste = nil                // ⌥L's versions are of the words before the edit
            self.lastEdit = e
            e.touched = false
            self.follow(e, e.byKeys ? a.result : DictationEditTarget.justSaid(after: e.target, start: a.span.location, result: a.result))
            let n = max(1, a.changes.count)
            // where the write was one paste, the app's own undo takes it back too
            let byPaste: Bool = { if case .typed = e.place { return false }; return true }()
            self.editLine(self.editDone(a), icon: .check, key: byPaste ? "⌘Z" : nil,
                          action: ("dictation.toast.undo", { [weak self] in self?.undoEdit(via: "island") }))
            self.editEnded(.applied, phone: e.phone, changes: n, text: n == 1 ? a.brief.first.flatMap(self.change) : nil)
            self.learn(a)
        }
    }

    /// “三点 → 四点”: a word put in place of another needs no language of its own (the phone may speak another).
    private func change(_ c: (old: String, new: String)) -> String? { c.old.isEmpty || c.new.isEmpty ? nil : c.old + " → " + c.new }

    /// What was changed, not only how much: a wrong one is seen without looking for it.
    private func editDone(_ a: DictationEdit.Answer) -> String {
        guard !a.rewrite, let c = a.brief.first else { return say("applied") }
        let one = change(c) ?? Loc.t(c.old.isEmpty ? "dictation.edit.added" : "dictation.edit.removed", table: "Dictation", c.old.isEmpty ? c.new : c.old)
        return a.changes.count > 1 ? one + " · " + Loc.plural("dictation.edit.changes", table: "Dictation", count: a.changes.count) : one
    }

    // MARK: the buttons under the live line

    private var editKeyLabel: String? { Hotkeys.shared.shortcut(.edit)?.label }

    /// While it listens: that this is an edit, how it ends, how it's dropped. While the answer is on its way: only the last.
    func editFoot(listening on: Bool) -> LiveFoot {
        var b = [LiveButton(title: say("cancel"), key: Dictation.cancelKey.label) { [weak self] in
            guard let self = self else { return }
            if self.editListening { self.cancel() } else { _ = self.cancelEdit() }
        }]
        if on {
            b.append(LiveButton(title: say("done"), key: editKeyLabel, primary: true) { [weak self] in
                guard let self = self, self.editListening else { return }
                self.toggle()
            })
        }
        return LiveFoot(label: say(on ? "title" : "working"), buttons: b)
    }

    /// A dictation went in: 修改 beside its words, where the eye is and nobody has to know a key for it. Not for good: whoever has used the key
    /// three times knows it, and whoever let it pass twenty times doesn't want it. A click on it starts that count again.
    func offerEdit(session s: Int) {
        let tips = Config.shared["app.dictation_tips"] as? [String: Int] ?? [:]
        guard DictationCloud.editPayload() != nil, (tips["edit_key"] ?? 0) < 3, (tips["edit_offered"] ?? 0) < 20, LiveTranscript.shared.offer(
            LiveButton(title: say("title"), key: editKeyLabel) { [weak self] in
                guard let self = self, !self.listening else { return }
                self.editKey(down: true, phone: false, click: true)
            }, session: s, seconds: 6) else { return }
        countTip("edit_offered", to: (tips["edit_offered"] ?? 0) + 1)
    }

    func countTip(_ k: String, to n: Int) {
        var tips = Config.shared["app.dictation_tips"] as? [String: Int] ?? [:]
        guard tips[k] ?? 0 != n else { return }
        tips[k] = n
        Config.shared.set("app.dictation_tips", tips)
    }

    /// `new` in place of `old`. `done(nil)`: written; "changed": the text isn't what it was, nothing was written; "refused": it can't be written there.
    private func put(_ e: DictationEdit, at r: NSRange, old: String, new: String, whole: String, tail: String, done: @escaping (String?) -> Void) {
        switch e.place {
        case .field(let f):
            guard f.isFocused(), let now = f.read()?.text as NSString?, NSMaxRange(r) <= now.length, now.substring(with: r) == old,
                  same(e, now) else { return done("changed") }
            let was = now as String
            DictationInsert.overwrite(new, in: f, range: r) { ok in
                guard ok else { return done("refused") }
                self.wrote(f, was: was, over: r, cursor: r.location + (new as NSString).length) { done($0 ? nil : "refused") }
            }
        case .typed:
            guard let t = usableTyped(), t.text == tail else { return done("changed") }
            // only from the first character that changes: the rest stays as it is on the line
            let keep = t.text.commonPrefix(with: whole, options: .literal)
            let gone = t.text.count - keep.count
            DictationInsert.retype(deleting: gone, typing: String(whole.dropFirst(keep.count))) { done($0 ? nil : "refused") }
        case .selected:
            guard !e.touched, e.frontKey == currentFrontKey, hearsKeys else { return done("changed") }
            DictationInsert.overSelection(whole) { done($0 ? nil : "refused") }
        }
    }

    /// A field may take the keystroke and change nothing (read-only, a filter): it still reads exactly as before half a second later. A field that
    /// can't be read any more counts as written.
    /// Nor does a web page always say at once what it has (DictationField.select). Asked again to select what is being replaced, it does: a paste still
    /// on its way goes where it was going, and after one that is in, the cursor is put back behind it.
    private func wrote(_ f: DictationField, was: String, over r: NSRange, cursor: Int, until: CFTimeInterval = CACurrentMediaTime() + 0.6, asked: Bool = false,
                       _ done: @escaping (Bool) -> Void) {
        let ask = !asked && until - CACurrentMediaTime() < 0.35
        let judge = { [weak self] (now: String?) in
            guard let self = self, let t = now, t == was else { return done(true) }
            guard CACurrentMediaTime() < until else {
                f.put(cursor: NSRange(location: NSMaxRange(r), length: 0))
                return done(false)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.wrote(f, was: was, over: r, cursor: cursor, until: until, asked: asked || ask, done) }
        }
        if DictationInsert.testMode { return judge(f.read()?.text) }
        DispatchQueue.global(qos: .userInitiated).async {
            var now = f.read()?.text
            if now == was, ask {
                f.put(cursor: r)
                usleep(20_000)
                now = f.read()?.text
                if now != was { f.put(cursor: NSRange(location: cursor, length: 0)) }
            }
            DispatchQueue.main.async { judge(now) }
        }
    }

    /// The whole target is still where it was (before the write; afterwards only the span is compared).
    private func same(_ e: DictationEdit, _ now: NSString) -> Bool {
        if lastEdit === e { return true }
        return NSMaxRange(e.target.range) <= now.length && now.substring(with: e.target.range) == e.target.text
    }

    /// What was dictated last reads this now.
    private func follow(_ e: DictationEdit, _ text: String?) {
        guard let t = text else { lastTyped = nil; return }
        lastTyped?.text = t
        lastTyped?.touched = false
    }

    func undoEdit(via: String) {
        guard let e = lastEdit, editWork == nil, !listening, !inserting else { return }
        let a = e.answer
        emit(["event": "dictation_edit_undo", "id": e.id, "via": via])
        island.dropToasts(key: Dictation.toastKey)
        inserting = true
        let done = { [weak self] (why: String?) in
            guard let self = self else { return }
            self.inserting = false
            self.lastEdit = nil
            guard why == nil else {
                self.editLine("undo_changed", icon: .warning)
                return self.editEnded(.failed, phone: e.phone, notice: "undo_changed")
            }
            if !e.target.justSaid.isEmpty || e.byKeys { self.follow(e, e.byKeys ? e.target.text : e.target.justSaid) }
            self.editLine("undone", icon: .check)
            self.editEnded(.undone, phone: e.phone)
        }
        if case .selected = e.place {
            // the paste was one step of the app's own undo
            guard !e.touched, e.frontKey == currentFrontKey, hearsKeys else { return done("changed") }
            DictationInsert.press(kVK_ANSI_Z, .maskCommand)
            return done(nil)
        }
        put(e, at: NSRange(location: e.start, length: (a.text as NSString).length), old: a.text, new: e.old, whole: e.target.text, tail: a.result, done: done)
    }

    /// A name the instruction spelled out: learned as the user's own fix in the field is.
    private func learn(_ a: DictationEdit.Answer) {
        guard Dictation.learnOn else { return }
        for term in a.remember {
            guard let c = a.changes.first(where: { $0.new.contains(term) }), !c.old.isEmpty else { continue }
            let r = DictationVocabulary.shared.learn(heard: c.old, fixed: term)
            emit(["event": "dictation_learn", "fixed": term, "kind": "edit", "result": r.map { "\($0)" } ?? "ignored"])
        }
    }

    // MARK: how it ended

    /// Esc while the answer is on its way. true: there was one to stop.
    func cancelEdit() -> Bool {
        guard let e = editWork, !inserting else { return false }
        e.cancelled = true
        emit(["event": "dictation_cancel", "id": e.id, "phase": "editing"])
        finishWork(e)
        if case .selected(all: true) = e.place { DictationInsert.press(kVK_RightArrow) }
        toast("dictation.toast.cancelled", key: Dictation.toastKey, seconds: 1.2)
        editEnded(.nothing, phone: e.phone)
        return true
    }

    private func fail(_ e: DictationEdit, _ why: String, outcome: RemoteEditOutcome = .failed, settings: Bool = false) {
        guard !e.cancelled else { return }
        emit(["event": "dictation_edit_failed", "id": e.id, "why": why])
        if case .selected(all: true) = e.place, !e.touched { DictationInsert.press(kVK_RightArrow) }
        finishWork(e)
        editLine(why, icon: why == "no_change" ? .pencil : .warning, action: settings ? ("dictation.translate.toast.setup", {
            AppEnvironment.settings?.show(pane: "speech/speech.services")
        }) : nil)
        editEnded(outcome, phone: e.phone, notice: outcome == .failed ? why : nil)
    }

    private func finishWork(_ e: DictationEdit) {
        guard editWork === e else { return }
        editWork = nil
        LiveTranscript.shared.endNow()
        takes[e.id] = nil
        queue.delivered(e.id)
        updatePhase()
        pump()
    }

    /// `key`: one of `dictation.edit.*`, or a line made already (the count of changes).
    private func editLine(_ key: String, icon: BlurtIcon = .pencil, key shortcut: String? = nil, action: (title: String, run: () -> Void)? = nil) {
        let name = "dictation.edit.\(key)", line = Loc.string(name, table: "Dictation")
        island.toast(line == name ? key : line, key: Dictation.toastKey, icon: icon, seconds: action == nil ? 5 : 8,
                     actionTitle: action.map { Loc.t($0.title, table: "Dictation") + (shortcut.map { "  " + $0 } ?? "") }, action: action?.run)
    }

    /// The phone that asked hears how it went (`ToPhone.edited`), and why when it didn't.
    func editEnded(_ outcome: RemoteEditOutcome, phone: Bool, changes: Int = 0, text: String? = nil, notice: String? = nil) {
        guard phone else { return }
        if let n = notice { RemoteServer.shared.notice(say(n)) }
        RemoteServer.shared.edited(outcome, changes: changes, text: text)
    }

    /// A key or a click, from this Mac or the phone: what a field that can't be read holds is no longer known.
    func touched() {
        lastTyped?.touched = true
        editWork?.touched = true
        editPreview?.touched = true
        lastEdit?.touched = true
        if editPreview != nil { previewKeysGo() }
        LiveTranscript.shared.dropOffer()
    }

    /// The app's own ⌘Z took the edit back: the line's Undo has nothing left to do.
    func undoneByApp() {
        guard let e = lastEdit, !inserting else { return }
        if case .typed = e.place { return }
        lastEdit = nil
        lastTyped = nil
        island.dropToasts(key: Dictation.toastKey)
    }
}
