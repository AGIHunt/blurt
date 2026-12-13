// What dictation reads from the text field it types into (docs/design/dictation.md §Context, §Auto-learn), read-only:
//   • at the start: ≈ 500 characters before and after the cursor, the selection, the window title and the app's name.
//     They go to polish as spelling hints; the history keeps them only with record.dictation.keep_audio (on unless
//     turned off), for the Lab and feedback reports — with the entry, so for record.dictation.retention_days (30),
//     deleted with it (DictationHistory.prune, daily and at launch);
//   • after the text is typed: the same field, every 1.5 s for 60 s, to see whether the user fixed a word. Only a few
//     dozen characters around the typed text are held while it is watched, then dropped; what is learned is the
//     word pair (DictationLearn → DictationVocabulary), never the text around it — once, when the watch ends (its
//     minute, the focus or the text moving away), from what was typed to what the field says then: never a state in
//     the middle of an edit.
// Password fields (AXSecureTextField, or secure input on) are skipped entirely. Accessibility is needed (it is for
// pasting anyway). Test builds never read another app: their field is the test pad, a window of this app.
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import BlurtCore

/// A text field dictation types into: another app's, through Accessibility, or the test pad's text view.
final class DictationField {
    private let element: AXUIElement?
    private weak var textView: NSTextView?
    let app: String?
    let pid: pid_t?
    /// "line": a one-line text field (a name, an address, a form's field); "search": a search field; "": a text area,
    /// a document, or not known. Polish writes a value, not a sentence, into a one-line field and the fit drops its
    /// final full stop (the founder's "谷歌邮箱。" in Blurt's own Saved Info name field, 2026-12-12).
    var kind = ""

    private init(element: AXUIElement?, textView: NSTextView?, app: String?, pid: pid_t?) {
        self.element = element; self.textView = textView; self.app = app; self.pid = pid
    }

    /// One of our own text views (a paste's landing check reads it).
    static func of(_ tv: NSTextView) -> DictationField {
        DictationField(element: nil, textView: tv, app: "Blurt", pid: ProcessInfo.processInfo.processIdentifier)
    }

    /// The field with the keyboard focus now, or nil (none, no Accessibility, a password field, an element without
    /// readable text). Test builds: the test pad, only when it is open.
    static func focused() -> DictationField? {
        if DictationInsert.testMode {
            guard let tv = DictationTestPad.textView else { return nil }
            let f = DictationField(element: nil, textView: tv, app: "Blurt", pid: ProcessInfo.processInfo.processIdentifier)
            if tv.isFieldEditor { f.kind = "line" }
            return f
        }
        // one of our own windows (Settings' Saved Info, the pages' search fields): its first responder, read on the main
        // thread — Accessibility asked of this process from itself only waits for its own main thread
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier { return own() }
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return nil }
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.25)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &ref) == .success, let r = ref,
              CFGetTypeID(r) == AXUIElementGetTypeID() else { return nil }
        let el = r as! AXUIElement   // swiftlint:disable:this force_cast
        AXUIElementSetMessagingTimeout(el, 0.25)
        var pid: pid_t = 0
        guard AXUIElementGetPid(el, &pid) == .success, pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        let role = string(el, kAXRoleAttribute), sub = string(el, kAXSubroleAttribute)
        if role == "AXSecureTextField" || sub == "AXSecureTextField" { return nil }
        let app = NSRunningApplication(processIdentifier: pid)?.localizedName
        let f = DictationField(element: el, textView: nil, app: app, pid: pid)
        f.kind = sub == "AXSearchField" ? "search" : role == "AXTextField" || role == "AXComboBox" ? "line" : ""
        return f
    }

    /// The text view with the keyboard in this app's key window (a text field's field editor: "line", or "search").
    private static func own() -> DictationField? {
        let read = { () -> DictationField? in
            guard let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isEditable else { return nil }
            let f = DictationField.of(tv)
            if tv.isFieldEditor { f.kind = tv.delegate is NSSearchField ? "search" : "line" }
            return f
        }
        if Thread.isMainThread { return read() }
        final class Box: @unchecked Sendable { var f: DictationField? }
        let box = Box(), done = DispatchSemaphore(value: 0)
        DispatchQueue.main.async { MainActor.assumeIsolated { box.f = read() }; done.signal() }
        return done.wait(timeout: .now() + 0.25) == .success ? box.f : nil
    }

    /// Electron apps (Claude, Slack, VS Code, Notion, Obsidian…) build their Accessibility tree only once a client asks
    /// for it (`AXManualAccessibility`); until then the focused element is the window and its text can't be read — so
    /// the fit at the cursor couldn't see the 。 already after it and typed another (「结尾。。」, v1.0.4 report). Asked on
    /// the key-down (`Dictation.arm`), once per process: the tree is there by the time the context is read. Read-only for
    /// the app; Chromium only turns its tree on. Never our own process, never test builds.
    /// Asked again after `reask` (2026-11-23): Chromium turns a tree off again after a while nobody reads it — Claude's
    /// went dark mid-session, every later dictation read only its window ("Claude — |") and cards dropped into its Code
    /// tab went in as files. `force`: a drag asks now (its own `reask` rule decides when).
    private static var woken: [pid_t: CFTimeInterval] = [:]
    static let reask: CFTimeInterval = 20
    static func wakeWebAccessibility(_ app: NSRunningApplication?, force: Bool = false) {
        let now = CACurrentMediaTime()
        guard !DictationInsert.testMode, let a = app, a.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              force || woken[a.processIdentifier].map({ now - $0 >= reask }) ?? true, isElectron(a), AXIsProcessTrusted() else { return }
        let first = woken[a.processIdentifier] == nil
        woken[a.processIdentifier] = now
        let el = AXUIElementCreateApplication(a.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.25)
        let r = AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if first || r != .success {
            emit(["event": "dictation_web_ax", "app": a.localizedName ?? "", "ok": r == .success, "code": Int(r.rawValue)])
        }
    }

    static func isElectron(_ a: NSRunningApplication) -> Bool {
        guard let u = a.bundleURL else { return false }
        return FileManager.default.fileExists(atPath: u.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
    }

    /// Test builds: the text box called `label` in the app `pid`, wherever the focus is (a browser the test started, behind everything).
    static func labelled(_ label: String, pid: pid_t) -> DictationField? {
        guard DictationInsert.testMode else { return nil }
        func look(_ e: AXUIElement, _ depth: Int) -> AXUIElement? {
            if string(e, kAXRoleAttribute) == kAXTextAreaRole, string(e, kAXDescriptionAttribute) == label { return e }
            var v: CFTypeRef?
            guard depth < 40, AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v) == .success else { return nil }
            for c in v as? [AXUIElement] ?? [] { if let f = look(c, depth + 1) { return f } }
            return nil
        }
        return look(AXUIElementCreateApplication(pid), 0).map { DictationField(element: $0, textView: nil, app: label, pid: pid) }
    }

    /// The focused element has a text value (a field), not just a window or a web area around one.
    var readable: Bool { textView != nil || element.map { DictationField.string($0, kAXValueAttribute) != nil } ?? false }

    private static func string(_ el: AXUIElement, _ attr: String) -> String? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success ? v as? String : nil
    }

    /// The whole value and the selection (UTF-16), or nil when the field doesn't expose them.
    /// `selection` is in `text`, also where the field counts otherwise (`positions`).
    func read() -> (text: String, selection: NSRange)? { counted().map { ($0.text, $0.selection) } }

    private func counted() -> (text: String, selection: NSRange, positions: FieldPositions?, markers: DictationMarkers?)? {
        if let tv = textView { return (tv.string, tv.selectedRange(), nil, nil) }
        guard let el = element else { return nil }
        guard let text = DictationField.string(el, kAXValueAttribute) else { return nil }
        let end = NSRange(location: (text as NSString).length, length: 0)
        if let m = DictationMarkers(el, text: text) { return (text, m.selection() ?? end, nil, m) }
        let p = positions(text), s = selection() ?? end
        return (text, p?.inText(s) ?? s, p, nil)
    }

    /// What became of a selection asked for: the field says so; it was asked and never said so (it may well have it); it won't be asked.
    enum Selected { case yes, unsaid, no }

    /// Selects `range` (UTF-16) for a write over it (reformat-last, a voice edit). `done`, on the main queue.
    /// Chromium takes a selection in its page's own process: it has it within 60 ms (24 of 24) and says so 3–16 ms later when it keeps its
    /// Accessibility tree fresh. At times it doesn't: then more than half of the selections were never reported within 0.6 s, the one before was.
    /// Asked the same again every 40 ms, 159 of 160 were (2026-12-10). Reading back once, at once, refused every first edit in Claude, Lark and
    /// VS Code and left the words selected. Where the field can say which words it has selected, those must be the words of `range`.
    func select(_ range: NSRange, patience: CFTimeInterval = 0.5, done: @escaping (Selected) -> Void) {
        guard let was = counted(), NSMaxRange(range) <= (was.text as NSString).length else { return done(.no) }
        let text = was.text as NSString
        if let m = was.markers { return select(range, by: m, patience: patience, done: done) }
        guard was.selection != range || !has(text.substring(with: range)) else { return done(.yes) }
        let whole = was.positions?.inField(range) ?? range
        let short = shortOfTheEnd(range, in: was.text, was.positions)
        let first = short.map { was.positions?.inField($0) ?? $0 } ?? whole
        guard ask(first) else { return done(.no) }
        // another app's field may be slow to answer: not on the main queue
        let queue = textView == nil ? DispatchQueue.global(qos: .userInitiated) : DispatchQueue.main
        func wait(_ at: NSRange, _ words: String, askAgain: Bool, until: CFTimeInterval, _ then: @escaping (Selected) -> Void) {
            var asked = CACurrentMediaTime()
            func look() {
                if selection() == at, has(words) { return then(.yes) }
                let now = CACurrentMediaTime()
                guard now < until else { return then(.unsaid) }
                if askAgain, now - asked > 0.04, textView == nil { _ = ask(at); asked = now }
                queue.asyncAfter(deadline: .now() + 0.005, execute: look)
            }
            queue.async(execute: look)
        }
        let finish = { (r: Selected) in DispatchQueue.main.async { done(r) } }
        wait(first, text.substring(with: short ?? range), askAgain: true, until: CACurrentMediaTime() + patience) { r in
            guard short != nil else { return finish(r) }
            // once, and only after the rest is there: one press more would reach into the next paragraph, and the field couldn't tell
            DictationInsert.press(kVK_RightArrow, range.length == 0 ? [] : .maskShift)
            wait(whole, text.substring(with: range), askAgain: false, until: CACurrentMediaTime() + 0.25, finish)
        }
    }

    /// Safari's rich text boxes: the markers say what is really selected.
    private func select(_ range: NSRange, by m: DictationMarkers, patience: CFTimeInterval, done: @escaping (Selected) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let finish = { (r: Selected) in DispatchQueue.main.async { done(r) } }
            if m.has(range) { return finish(.yes) }
            guard m.select(range) else { return finish(.no) }
            let until = CACurrentMediaTime() + patience
            while !m.has(range) {
                guard CACurrentMediaTime() < until else { return finish(.unsaid) }
                usleep(5_000)
            }
            finish(.yes)
        }
    }

    /// The cursor (or a selection) put somewhere, unchecked: back where it was after a write that can't be done.
    func put(cursor range: NSRange) {
        guard let now = counted() else { return }
        if let m = now.markers { _ = m.select(range); return }
        let short = shortOfTheEnd(range, in: now.text, now.positions)
        guard ask(now.positions?.inField(short ?? range) ?? range), short != nil else { return }
        usleep(20_000)
        DictationInsert.press(kVK_RightArrow, range.length == 0 ? [] : .maskShift)
    }

    /// At the end of a paragraph one place is, as a web page counts, also the start of the next, and the next is where it goes: a paste over the
    /// last words of a paragraph would join the two. So: one character short of it, then the arrow key, which stays in the paragraph. nil: not there.
    private func shortOfTheEnd(_ range: NSRange, in text: String, _ p: FieldPositions?) -> NSRange? {
        guard let p = p, NSMaxRange(range) > 0, p.endsParagraph(NSMaxRange(range)) else { return nil }
        let last = (text as NSString).rangeOfComposedCharacterSequence(at: NSMaxRange(range) - 1).location
        let start = range.length == 0 ? last : min(range.location, last)
        return NSRange(location: start, length: last - start)
    }

    /// The words selected are `words`, as far as the field can say. Breaks between paragraphs are told in its own way.
    private func has(_ words: String) -> Bool {
        guard let el = element, let s = DictationField.string(el, kAXSelectedTextAttribute) else { return true }
        return DictationEditTarget.sameWords(s, words)
    }

    /// Test builds: the test pad takes a selection this much later, as a web page does (`BLURT_TEST_SELECT_LAG`, milliseconds).
    private static let testLag = DictationInsert.testMode ? Double(ProcessInfo.processInfo.environment["BLURT_TEST_SELECT_LAG"] ?? "") ?? 0 : 0

    private func ask(_ range: NSRange) -> Bool {
        if let tv = textView {
            guard NSMaxRange(range) <= (tv.string as NSString).length else { return false }
            guard DictationField.testLag > 0 else { tv.setSelectedRange(range); return true }
            DispatchQueue.main.asyncAfter(deadline: .now() + DictationField.testLag / 1000) { tv.setSelectedRange(range) }
            return true
        }
        guard let el = element else { return false }
        var cf = CFRange(location: range.location, length: range.length)
        guard let v = AXValueCreate(.cfRange, &cf) else { return false }
        return AXUIElementSetAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, v) == .success
    }

    /// The selection as the field counts it.
    private func selection() -> NSRange? {
        if let tv = textView { return tv.selectedRange() }
        var v: CFTypeRef?
        var range = CFRange()
        guard let el = element, AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &v) == .success, let val = v,
              CFGetTypeID(val) == AXValueGetTypeID(), AXValueGetValue(val as! AXValue, .cfRange, &range) else { return nil }   // swiftlint:disable:this force_cast
        return NSRange(location: range.location, length: range.length)
    }

    /// How the field counts, when that isn't as `text` does (FieldPositions). Only a text of several lines can differ.
    private func positions(_ text: String) -> FieldPositions? {
        guard let el = element, text.contains(where: \.isNewline) else { return nil }
        func at(_ n: Int) -> String? {
            var cf = CFRange(location: 0, length: n), out: CFTypeRef?
            guard let v = AXValueCreate(.cfRange, &cf),
                  AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString, v, &out) == .success else { return nil }
            return out as? String
        }
        let n = (text as NSString).length
        if let all = at(n) { return all == text ? nil : FieldPositions(text: text, own: all) }
        // longer than the field counts: the longest it has
        guard at(1) != nil else { return nil }
        var lo = 1, hi = n
        while lo + 1 < hi { let m = (lo + hi) / 2; if at(m) != nil { lo = m } else { hi = m } }
        return at(lo).flatMap { FieldPositions(text: text, own: $0) }
    }

    /// Where the caret is (global Cocoa points), for the live transcript to stay off it: the selection's bounds, else
    /// the field itself when it is a small one (a search box, a chat line). nil: can't tell. Read-only.
    func caretRect() -> NSRect? {
        if let tv = textView {
            guard tv.window != nil else { return nil }
            let r = tv.firstRect(forCharacterRange: tv.selectedRange(), actualRange: nil)
            return r.isEmpty && r.origin == .zero ? nil : r.insetBy(dx: 0, dy: -2)
        }
        guard let el = element else { return nil }
        if let r = DictationMarkers.caret(el) { return toNS(CGRect(x: r.minX, y: r.minY, width: max(r.width, 2), height: r.height)) }
        var v: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &v) == .success, let range = v,
           CFGetTypeID(range) == AXValueGetTypeID() {
            var b: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(el, kAXBoundsForRangeParameterizedAttribute as CFString, range, &b) == .success,
               let bv = b, CFGetTypeID(bv) == AXValueGetTypeID() {
                var r = CGRect.zero
                if AXValueGetValue(bv as! AXValue, .cgRect, &r), r.width >= 0, r.height > 0 {   // swiftlint:disable:this force_cast
                    return toNS(CGRect(x: r.minX, y: r.minY, width: max(r.width, 2), height: r.height))
                }
            }
        }
        let f = AXProbe.frame(el)
        return f.height > 1 && f.height < 160 ? toNS(f) : nil
    }

    /// The focused window's title.
    var windowTitle: String? {
        if let tv = textView { return tv.window?.title }
        guard let p = pid else { return nil }
        let app = AXUIElementCreateApplication(p)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var w: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &w) == .success, let win = w,
              CFGetTypeID(win) == AXUIElementGetTypeID() else { return nil }
        return DictationField.string(win as! AXUIElement, kAXTitleAttribute)   // swiftlint:disable:this force_cast
    }

    /// Same element (the watch stops when the focus has moved to another field).
    func isFocused() -> Bool {
        if let tv = textView { return tv.window?.firstResponder === tv }
        guard let mine = element, let now = DictationField.focusedElement() else { return false }
        return CFEqual(mine, now)
    }

    private static func focusedElement() -> AXUIElement? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.25)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &ref) == .success, let r = ref,
              CFGetTypeID(r) == AXUIElementGetTypeID() else { return nil }
        return (r as! AXUIElement)   // swiftlint:disable:this force_cast
    }
}

/// The text around the cursor when the dictation started: polish's spelling hints, and the speech model's context.
struct DictationContext {
    static let chars = 500
    var before = "", after = "", selection = "", title = "", app = ""
    /// DictationField.kind
    var field = ""

    /// Saved info out of it, its name instead (DictationSavedInfo.mask): the context goes to models, some of them a
    /// cloud service's, and into the history.
    var masked: DictationContext {
        let items = DictationSavedInfoStore.shared.load()
        guard !items.isEmpty else { return self }
        var c = self
        c.before = DictationSavedInfo.mask(before, items)
        c.after = DictationSavedInfo.mask(after, items)
        c.selection = DictationSavedInfo.mask(selection, items)
        return c
    }

    var isEmpty: Bool { before.isEmpty && after.isEmpty && selection.isEmpty && title.isEmpty && app.isEmpty && field.isEmpty }
    var payload: [String: Any] { ["before": before, "after": after, "selection": selection, "title": title, "app": app, "field": field] }
    /// For the speech model's request: the title and 300 characters each side of the cursor. Only which custom words
    /// appear in it is used (their order in the model's word list, the near-miss pass); none of it goes to the model.
    var hint: String {
        [title, String(before.suffix(300)), selection, String(after.prefix(300))].filter { !$0.isEmpty }.joined(separator: "\n")
    }
    /// For the speech model's context (docs/design/dictation.md §Field context): the last 300 characters before the
    /// cursor. The server gives them to a model that takes them (asr_models.json field_context_chars: Qwen3-ASR 1.7B,
    /// Qwen3-ASR Flash), ahead of the text so far; never logged, never in its answer. Never from a password field
    /// (DictationField.focused skips them, so `before` is empty).
    static let asrChars = 300
    var asrBefore: String { String(before.suffix(DictationContext.asrChars)).trimmingCharacters(in: .whitespacesAndNewlines) }
    /// for the history, only with keep_audio (the Lab, feedback reports)
    var debugText: String { "\(title) — \(before)|\(selection.isEmpty ? "" : "[\(selection)]")\(after)" }

    static func capture() -> DictationContext? {
        var field = DictationField.focused()
        // an Electron app asked for its tree a moment ago (the key-down): the first time, it can take a few hundred ms
        if field?.readable != true, let a = NSWorkspace.shared.frontmostApplication, DictationField.isElectron(a),
           !DictationInsert.testMode {
            usleep(300_000)
            field = DictationField.focused() ?? field
        }
        guard let f = field else { return titleOnly() }
        var c = DictationContext()
        c.app = f.app ?? ""
        c.title = f.windowTitle ?? ""
        c.field = f.kind
        if let (text, sel) = f.read() {
            let ns = text as NSString
            let lo = min(max(0, sel.location), ns.length), hi = min(ns.length, lo + max(0, sel.length))
            c.before = ns.substring(with: NSRange(location: max(0, lo - chars), length: lo - max(0, lo - chars)))
            c.selection = String(ns.substring(with: NSRange(location: lo, length: hi - lo)).prefix(chars))
            c.after = ns.substring(with: NSRange(location: hi, length: min(chars, ns.length - hi)))
        }
        return c.isEmpty ? nil : c
    }

    /// Apps whose focused element Accessibility can't read (WeChat's input box, some Electron apps): the front app's
    /// name and its focused window's title (often the chat or document name — still a spelling hint). Never Blurt,
    /// never with secure input on; test builds never read another app.
    static func titleOnly() -> DictationContext? {
        guard !DictationInsert.testMode, AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var w: CFTypeRef?
        var c = DictationContext()
        c.app = front.localizedName ?? ""
        if AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &w) == .success, let win = w,
           CFGetTypeID(win) == AXUIElementGetTypeID() {
            var t: CFTypeRef?
            if AXUIElementCopyAttributeValue(win as! AXUIElement, kAXTitleAttribute as CFString, &t) == .success {   // swiftlint:disable:this force_cast
                c.title = (t as? String) ?? ""
            }
        }
        return c.isEmpty ? nil : c     // the app's name alone still tells the speech model what the words are about
    }
}

/// Watches the field a dictation was typed into, and learns the user's fixes of it.
final class DictationWatch {
    static let shared = DictationWatch()
    static var seconds: Double = 60
    static var every: Double = DictationInsert.testMode ? 0.5 : 1.5
    static let anchor = 40

    private var timer: Timer?
    private var field: DictationField?
    private var prefix = "", suffix = ""
    private var near = 0
    /// typed → the field's latest state of it (BlurtCore's DictationLearn.EditWatch: one diff, at the end)
    private var edit: DictationLearn.EditWatch?
    private var until = Date()
    private(set) var watching = false
    /// a fix was turned into a word (the island says so; tests read it)
    var onLearned: ((String) -> Void)?
    /// fixes that named new words, kept as suggestions: the island offers Add to Words (user report 2026-11-26: the
    /// first fix said nothing, so it looked as if Blurt didn't learn)
    var onSuggested: (([String]) -> Void)?
    /// the list the take was typed as was taken apart in the field (a style-learning signal, dictation-styles.md §3.5)
    var onReverted: (() -> Void)?

    /// `location`: where the cursor was when the text went in (UTF-16), read just before pasting.
    func start(field: DictationField, inserted: String, location: Int) {
        finish("next")              // the next dictation: what the user did to the last one is learned now
        guard let (text, _) = field.read() else { return }
        let ns = text as NSString, len = (inserted as NSString).length
        // the typed text where the cursor was, else nearby (a field that trims or reflows it)
        guard let at = TypedTextFind.find(inserted, in: text, near: location) else {
            return emit(["event": "dictation_watch", "state": "not_found"])
        }
        prefix = ns.substring(with: NSRange(location: max(0, at - DictationWatch.anchor), length: at - max(0, at - DictationWatch.anchor)))
        let end = at + len
        suffix = ns.substring(with: NSRange(location: end, length: min(DictationWatch.anchor, ns.length - end)))
        near = at
        edit = DictationLearn.EditWatch(typed: inserted)
        self.field = field
        until = Date().addingTimeInterval(DictationWatch.seconds)
        watching = true
        emit(["event": "dictation_watch", "state": "start", "seconds": DictationWatch.seconds])
        timer = Timer.scheduledTimer(withTimeInterval: DictationWatch.every, repeats: true) { [weak self] _ in self?.tick() }
    }

    /// `why` "cleared" (the history went) and "reformat" (the text is being replaced) learn nothing.
    func stop(_ why: String? = nil) {
        timer?.invalidate()
        timer = nil
        if watching, let w = why { emit(["event": "dictation_watch", "state": "stop", "why": w]) }
        watching = false
        field = nil
        prefix = ""; suffix = ""; edit = nil                     // nothing of the document stays
    }

    /// The watch ends and learns what the user changed: its time, the focus or the text moved, the next dictation.
    private func finish(_ why: String) {
        if watching, let e = edit?.end() { learn(e.typed, e.edited) }
        stop(watching ? why : nil)
    }

    private func tick() {
        guard let f = field, let typed = edit?.typed else { return stop("gone") }
        if Date() > until { return finish("time") }
        guard f.isFocused(), let (text, _) = f.read() else { return finish("focus") }
        let maxLen = (typed as NSString).length * 3 + 200
        guard let now = DictationLearn.locate(in: text, prefix: prefix, suffix: suffix, near: near, maxLength: maxLen) else {
            return finish("moved")
        }
        // nothing is learned mid-edit: a pause while typing isn't the user's final word (Kubernetes → Kuberneetes →
        // K8s once taught "Kuberneetes" and never K8s). The watch learns once, when it ends.
        edit?.saw(now)
    }

    /// typed → the field's last state, once.
    private func learn(_ typed: String, _ edited: String) {
        if DictationReformat.reverted(typed: typed, edited: edited) { onReverted?() }
        let fixes = DictationLearn.fixes(typed: typed, edited: edited, isCommonWord: DictationLearn.isCommonWord)
        emit(["event": "dictation_watch", "state": "learn", "fixes": fixes.count])
        // A fix that would add a word fixed a name or a term, or only ordinary words (可以签 → 可以迁, 一边 → 以便): the
        // polish model says which (polish.py `term`, given the sentence), and ordinary words stay fixed where they are
        // without joining the list. Asked only here, a few times a day; no answer in time: learned as before
        // (dictation.md §Learning from corrections).
        let asked = fixes.indices.filter { !DictationVocabulary.shared.isActive(fixes[$0].fixed) }
        guard !asked.isEmpty else { return keep(fixes, plain: []) }
        let ns = edited as NSString
        let items: [[String: String]] = asked.map { i in
            let r = ns.range(of: fixes[i].fixed)
            guard r.location != NSNotFound else { return ["heard": fixes[i].heard, "fixed": fixes[i].fixed] }
            let from = max(0, r.location - 50), end = NSMaxRange(r)
            return ["heard": fixes[i].heard, "fixed": fixes[i].fixed,
                    "before": ns.substring(with: NSRange(location: from, length: r.location - from)),
                    "after": ns.substring(with: NSRange(location: end, length: min(50, ns.length - end)))]
        }
        let cloud = DictationCloud.payload()
        DispatchQueue.global(qos: .utility).async {
            let t0 = CACurrentMediaTime()
            let verdict = Dictation.areTerms(items, cloud: cloud)
            let ms = Int((CACurrentMediaTime() - t0) * 1000)
            DispatchQueue.main.async {
                let plain = Set(zip(asked, verdict ?? []).filter { !$0.1 }.map(\.0))
                emit(["event": "dictation_term", "asked": asked.count, "plain": plain.count, "answered": verdict != nil, "ms": ms])
                self.keep(fixes, plain: plain)
            }
        }
    }

    /// The fixes into the word list, but those at `plain` (ordinary words): a new word, a suggestion, a known one.
    private func keep(_ fixes: [DictationLearn.Fix], plain: Set<Int>) {
        var suggested: [String] = []
        for (i, fx) in fixes.enumerated() {
            if plain.contains(i) {
                emit(["event": "dictation_learn", "heard": fx.heard, "fixed": fx.fixed, "kind": fx.kind.rawValue, "result": "plain"])
                continue
            }
            let r = DictationVocabulary.shared.learn(heard: fx.heard, fixed: fx.fixed)
            emit(["event": "dictation_learn", "heard": fx.heard, "fixed": fx.fixed, "kind": fx.kind.rawValue,
                  "result": r.map { "\($0)" } ?? "ignored"])
            if case .learned(let t)? = r { onLearned?(t) }
            if case .suggested(let t)? = r, !suggested.contains(t) { suggested.append(t) }
        }
        if !suggested.isEmpty { onSuggested?(suggested) }
    }
}
