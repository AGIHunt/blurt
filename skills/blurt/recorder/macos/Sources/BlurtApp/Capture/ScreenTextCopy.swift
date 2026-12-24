// ⌥C Copy Text from Screen, ⌥T Translate Text from Screen (docs/design/screen-text.md): a crosshair, one drag,
// let go — no dim over the screen, no window to click, no toolbar (as Bob's OCR and ⌘⇧4's drag). The text in the area
// (BlurtCore ScreenText: what the edges cut is left out, wrapped lines are one again, lists, tables and code keep
// their shape) — or its translation — is on the clipboard, and ⌘V'd into the app in front when it is ready by dictation's
// rules (BlurtCore ScreenTextPaste over DictationPastePolicy: also WeChat's input box and other fields Accessibility
// can't read, and an app the user switched to meanwhile, as a dictation's; never a password field, Blurt itself, or a
// focus Accessibility reads as no text field). The clipboard keeps it either way, as Bob's does. No picture is kept,
// no card, no sound; the text goes into the history (BlurtCore ScreenTextHistory: the Screen Text page, Home's
// timeline) for as long as Settings → Screen Text keeps it.
//
// ⌥C and ⌥T end the same way (2026-11-16): pasted into a field, the island's line says so and nothing else shows;
// only on the clipboard, the whole text is in a card under the island too (ScreenTextCard: ×, Copy).
//
// What the island says is true (2026-10-30): "Pasted" only once the field, read back, shows the text
// (DictationInsert.confirmLanding — dictation's landing check); a paste that can't be confirmed (an unreadable field,
// a field that didn't show it within 1.5 s) says "Copied · ⌘V to paste"; no paste says "Copied".
//
// The optional second pass (ScreenTextRefine) reads the same picture again: when it can answer within a moment (this
// Mac's model, warm) the copy waits for it before pasting; otherwise the draft goes at once and the merge replaces it
// on the clipboard only while the clipboard still holds the draft — never something the user copied since.
// Translate: the text, then polish.py's `translate` into Settings → Screen Text → "⌥T translates into" (⌥T's own:
// ScreenTranslateConfig; Auto = your own language ↔ English, anything else into your own, TranslateAutoPair; a fixed
// language always gives that language — a text already in it is copied as it is, and the island says so). The
// direction is decided here from the text's language (BlurtCore TranslateDirection: the local model, asked to pick
// it, gave English back as English), and the model gets one language. By the cloud model when it is set up and ⌥T's
// own cloud switch is on, else this Mac's polish model. "Translating…" in the island meanwhile, then one status line.
import AppKit
import BlurtCore
import Carbon.HIToolbox

final class ScreenTextCopy {
    static let shared = ScreenTextCopy()
    var app: App? { NSApp.delegate as? App }
    static let toastKey = "screen_text"
    private var drag: TextDragPicker?

    /// The clipboard the result goes on: the general one; a test build's own (DictationInsert.pasteboard:
    /// BLURT_TEST_PASTEBOARD, else one of the process's) — a test never touches the user's clipboard.
    static var pasteboard: NSPasteboard { DictationInsert.pasteboard }

    /// The app the key was pressed in (the drag's windows never take the focus from it). The result is pasted into the
    /// app in front when it is ready, also one the user switched to while it was read or translated (as a dictation's,
    /// 2026-10-31); whether it changed is only logged (`app_changed`). nil: the clipboard only (a failed translation's
    /// original, a text already in ⌥T's language).
    struct Target { let pid: pid_t? }

    static func target() -> Target { Target(pid: NSWorkspace.shared.frontmostApplication?.processIdentifier) }

    /// What ScreenTextPaste decides now, from what DictationInsert.situation() reads now (as a dictation's paste does
    /// at its paste: an Electron app's field woken at the key-down is readable by then). Test builds: the test pad when
    /// it is open (a text view of our own, never another app), else the clipboard only. → the decision, the focused
    /// element's role and whether the app in front isn't `t`'s any more (both for the log).
    static func decide(_ t: Target?) -> (decision: ScreenTextPaste.Decision, role: String?, appChanged: Bool) {
        guard let t = t else { return (.copy(reason: "no_target"), nil, false) }
        if DictationInsert.testMode {
            guard DictationTestPad.textView != nil else { return (.copy(reason: "test_mode"), nil, false) }
            return (ScreenTextPaste.decide(.init(hasFrontApp: true, frontIsBlurt: false, secureInput: false, accessibility: true,
                                                 focusIsText: true)), "test_pad", false)
        }
        let now = DictationInsert.situation()
        return (ScreenTextPaste.decide(now.situation), now.focus.role, now.front != nil && now.front?.processIdentifier != t.pid)
    }

    /// Esc on the crosshair (its own key window, or the system-wide Esc): it goes, and so does that Esc — close() doesn't
    /// call the picker's done, which was the only place it was unregistered (Esc stayed Blurt's in every app).
    func cancel() {
        guard let d = drag else { return }
        d.close()
        drag = nil
        if app?.picker == nil { unregisterHotkey(.pickEsc) }     // shared with the area picker: never take its Esc
    }

    /// ⌥C / ⌥T's crosshair is up. One screen picker at a time: ⌥A and ⌥R wait until it is done, as this one waits for
    /// theirs (`app.picker`).
    var picking: Bool { drag != nil }

    func hotkey(via: String, translate: Bool = false) {
        guard let app = app, app.resident, app.picker == nil, drag == nil else { return }
        guard Snapper.screenAllowed else {
            emit(["event": "screen_text_failed", "screen_recording": false, "stage": "picker", "translate": translate])
            return ScreenHelp.show(translate ? .translate : .text, grant: .missing)
        }
        if NoteBubble.shared.isOpen { NoteBubble.shared.commit() }
        ScreenTextCard.shared.close(why: "new_capture")
        // the second pass on this Mac (or the translation's model): asked to warm up while the user drags
        if ScreenTextRefine.mode == .local {
            if ScreenTextRefine.installed == true { ScreenTextRefine.shared.warm() } else { ScreenTextRefine.refreshInstalled { if ScreenTextRefine.installed == true { ScreenTextRefine.shared.warm() } } }
        }
        if translate { Self.warmTranslator() }
        // an Electron app's text field is only readable once its tree is asked for (as dictation's key-down does):
        // then the paste can be confirmed
        DictationField.wakeWebAccessibility(NSWorkspace.shared.frontmostApplication)
        let target = Self.target()
        let p = TextDragPicker(use: translate ? .translate : .text) { [weak self] r, crop in
            if self?.app?.picker == nil { unregisterHotkey(.pickEsc) }     // shared with the area picker: never take its Esc
            self?.drag = nil
            guard let r = r else { return }
            self?.read(r, via: via, translate: translate, target: target, still: crop)
        }
        drag = p
        registerHotkey(.pickEsc, key: kVK_Escape, mods: 0)
        p.show()
    }

    /// `region`: global top-left points. Tests call it directly (`screentext x,y,w,h [PNG]`, `screentranslate …`).
    func read(_ region: CGRect, via: String, translate: Bool = false, target: Target? = nil, still: CGImage? = nil) {
        let t0 = CACurrentMediaTime()
        // the drag's own still when it has one (what the user saw), else a capture of the region
        let take: (@escaping (CGImage?, CGFloat) -> Void) -> Void = { f in
            if let s = still { f(s, 2) } else { captureStill(rect: region, showsCursor: false, completion: f) }
        }
        take { [weak self] img, _ in
            guard let self = self else { return }
            guard let img = img else { return snapper.snapFailed(use: translate ? .translate : .text) }
            let words = Array(DictationVocabulary.shared.active().prefix(100).map(\.term))
            let shot = CACurrentMediaTime()
            // a busy Mac can take half a minute (measured 35 s at a load of 600): said once it's longer than a moment
            var done = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard !done else { return }
                var t = Island.Toast(text: Loc.t("capture.text.reading", table: "Capture"), actionTitle: nil, action: nil)
                t.key = Self.toastKey
                t.working = true
                t.seconds = Self.translateBudget
                island.toast(t)
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let got = Result { try ScreenText.reading(of: img, words: words, apart: ScreenTextApart.read) }
                DispatchQueue.main.async {
                    done = true
                    let r = try? got.get()
                    let text = r?.text ?? ""
                    var ev: [String: Any] = ["event": "screen_text", "via": via, "chars": text.count, "lines": text.split(separator: "\n").count,
                                             "capture_ms": Int((shot - t0) * 1000), "vision_ms": r?.ms ?? 0,
                                             "second_read": r?.secondRan ?? false, "second_kept": r?.secondKept ?? false,
                                             "ms": Int((CACurrentMediaTime() - t0) * 1000), "translate": translate,
                                             "target": target != nil]
                    if ProcessInfo.processInfo.environment["BLURT_TEST_COMMANDS"] == "1" { ev["text"] = text }   // never in a real run's log
                    if let how = r?.recovered { ev["recovered"] = how }
                    if case .failure(let e) = got { ev["error"] = "\((e as NSError).domain) \((e as NSError).code)" }
                    emit(ev)
                    guard r != nil else {
                        island.toast(Loc.t("capture.text.read_failed", table: "Capture"), key: Self.toastKey, icon: .warning)
                        return
                    }
                    guard !text.isEmpty else {
                        island.toast(Loc.t("capture.text.none", table: "Capture"), key: Self.toastKey, seconds: 3)
                        return
                    }
                    if translate { self.translate(text, image: img, target: target) } else { self.copy(text, image: img, target: target) }
                }
            }
        }
    }

    // MARK: copy

    private func copy(_ draft: String, image: CGImage, target: Target?) {
        let refine = ScreenTextRefine.shared
        var entry: String?
        let said = { [weak self] (t: String, o: ScreenTextPaste.Outcome) in
            island.toast(Loc.t(ScreenTextPaste.lineKey(o, translate: false), table: "Capture"), key: Self.toastKey, icon: .check,
                         seconds: o == .unconfirmed ? 5 : 2)
            if ScreenTextPaste.showsCard(o) { ScreenTextCard.shared.show(t) }
            entry = self?.remember(ScreenTextEntry(translated: false, text: t, outcome: o.rawValue))
        }
        // pasting: wait for a second pass that can answer at once, so the field gets the better text
        if ScreenTextRefine.quick, Self.decide(target).decision == .paste {
            var sent = false
            let send: (String) -> Void = { [weak self] t in
                guard !sent else { return }
                sent = true
                self?.deliver(t, target: target) { said(t, $0) }
            }
            refine.read(image: image, draft: draft) { r in send((r?["text"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? draft) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { send(draft) }
            return
        }
        let changeCount = deliver(draft, target: target) { said(draft, $0) }
        refine.read(image: image, draft: draft) { r in
            guard let t = r?["text"] as? String, !t.isEmpty, t != draft else { return }
            let pb = Self.pasteboard
            // only over our own draft: anything copied since is the user's
            guard pb.changeCount == changeCount else { return emit(["event": "screen_text_refine_applied", "applied": false, "why": "clipboard_changed"]) }
            pb.clearContents()
            pb.setString(t, forType: .string)
            if ScreenTextCard.shared.shown, ScreenTextCard.shared.text == draft.trimmingCharacters(in: .whitespacesAndNewlines) {
                ScreenTextCard.shared.show(t)
            }
            if let id = entry { ScreenTextHistory.shared.update(id, text: t) }
            var ev: [String: Any] = ["event": "screen_text_refine_applied", "applied": true]
            if ProcessInfo.processInfo.environment["BLURT_TEST_COMMANDS"] == "1" { ev["text"] = t }
            emit(ev)
        }
    }

    /// `text` on the clipboard, and ⌘V'd into the app in front when ScreenTextPaste says so → the clipboard's
    /// changeCount. `done` (main queue) gets what became of it — for a paste once the field, read back, shows the
    /// text, or once that can't be told (DictationInsert.confirmLanding; at most 1.5 s).
    @discardableResult
    private func deliver(_ text: String, target: Target?, done: @escaping (ScreenTextPaste.Outcome) -> Void) -> Int {
        let pb = Self.pasteboard
        let (decision, role, appChanged) = Self.decide(target)
        var pasted = false
        // the field as it is before the paste (dictation's way): read back after it, it says whether the text went in
        var field: DictationField?, before: (text: String, selection: NSRange)?
        if decision == .paste {
            field = DictationField.focused()
            before = field?.read()
            pasted = DictationInsert.pasteKeeping(text, on: pb)
        } else {
            pb.clearContents()
            pb.setString(text, forType: .string)
        }
        let count = pb.changeCount
        let t0 = CACurrentMediaTime()
        let finish = { (seen: Double?) in
            let o = ScreenTextPaste.outcome(pasted: pasted, seen: seen != nil)
            var ev: [String: Any] = ["event": "screen_text_delivered", "outcome": o.rawValue, "typed": o == .pasted,
                                     "pasted": pasted, "role": role ?? NSNull(), "readable": before != nil,
                                     "chars": text.count, "confirm_ms": Int((CACurrentMediaTime() - t0) * 1000),
                                     "app_changed": appChanged]
            if case .copy(let why) = decision { ev["why"] = why }
            emit(ev)
            done(o)
        }
        if pasted, let f = field, let b = before {
            DictationInsert.confirmLanding(text, field: f, before: b) { finish($0) }
        } else {
            finish(nil)
        }
        return count
    }

    // MARK: history

    /// How long the history keeps what was read (record.screen_text.history_days: 7, 30 — the default —, -1 forever,
    /// 0 not kept).
    static var historyDays: Int { (recordConfig()["screen_text"] as? [String: Any])?["history_days"] as? Int ?? ScreenTextHistory.defaultDays }
    static func setHistoryDays(_ d: Int) {
        var o = recordConfig()["screen_text"] as? [String: Any] ?? [:]
        o["history_days"] = d == ScreenTextHistory.defaultDays ? nil : d
        setRecordConfig("screen_text", o)
        DispatchQueue.global(qos: .utility).async {
            ScreenTextHistory.shared.prune(days: d)
            DispatchQueue.main.async { NotificationCenter.default.post(name: .blurtScreenTextChanged, object: nil) }
        }
    }

    /// The result into the history, with the app in front now → its id (nil: the history keeps nothing).
    @discardableResult
    func remember(_ e: ScreenTextEntry) -> String? {
        let days = Self.historyDays
        guard days != 0 else { return nil }
        var e = e
        if let a = NSWorkspace.shared.frontmostApplication, a.bundleIdentifier != Bundle.main.bundleIdentifier {
            e.app = a.localizedName
            e.bundle = a.bundleIdentifier
        }
        ScreenTextHistory.shared.append(e, days: days)
        NotificationCenter.default.post(name: .blurtScreenTextChanged, object: nil)
        return e.id
    }

    // MARK: translate

    /// When this run asked polish-serve to start (⌥T's key-down): the translation waits for it from then, rather than
    /// loading a second copy of the model through the CLI.
    private static var warmSpawned: CFTimeInterval?
    /// How long a translation waits for a server it started (its run file appears ~0.7 s after the spawn with a warm uv
    /// cache; the model loads after — the request's own allowance covers that).
    static let serverWait: CFTimeInterval = 4

    /// ⌥T's settings (record.screen_text.translate): its target and its cloud switch.
    static var translateConfig: ScreenTranslateConfig {
        ScreenTranslateConfig(json: (recordConfig()["screen_text"] as? [String: Any])?["translate"] as? [String: Any])
    }
    static func setTranslateConfig(_ c: ScreenTranslateConfig) {
        var o = recordConfig()["screen_text"] as? [String: Any] ?? [:]
        o["translate"] = c.json
        setRecordConfig("screen_text", o)
    }
    /// The first launch with ⌥T's own settings (2026-10-30): Auto, the cloud switch as dictation's was.
    static func migrateTranslateConfig() {
        guard (recordConfig()["screen_text"] as? [String: Any])?["translate"] == nil else { return }
        setTranslateConfig(ScreenTranslateConfig.migrated(from: Dictation.translateConfig))
        emit(["event": "screen_translate_migrated", "cloud": Dictation.translateConfig.cloud])
    }
    /// The cloud model ⌥T translates with: the Translate job's (Settings → Models), nil when it runs on this Mac.
    static var translateCloud: [String: Any]? { CloudStore.payload(.translate) }
    /// Something can translate: a cloud model or a local one (else ⌥T says what it needs; Home and the first run say it first).
    static var canTranslate: Bool { translateCloud != nil || Dictation.shared.polishModel != nil }

    static func warmTranslator() {
        guard translateCloud == nil, !WarmServer.running("polish-serve") else { return }
        if WarmSpawn.start("polish.py", ["serve", "--preload"], server: "polish-serve") != nil { warmSpawned = CACurrentMediaTime() }
    }

    /// How long a translation can take at most: the wait for a server this press started, the server's allowance, and
    /// the CLI's when there was no server. "Translating…" stays up that long (it went at 30 s while a cold model's
    /// translation landed at 42 s: the island said nothing for 12 s and looked failed).
    static let serverAllowance: Double = 40
    static let cliAllowance: Double = 60
    static var translateBudget: Double { serverWait + serverAllowance + cliAllowance + 5 }
    /// After this long, the line says "Still translating…" (a cold model; the spinner alone looked stuck).
    static let stillAfter: Double = 12

    /// Translations under way (quitting waits for them a moment: Captures.prepareForQuit), with their original text:
    /// one the quit cut short is kept in the history as the text read, marked interrupted (it went without a trace).
    private(set) var inFlight: [Int: (text: String, into: String)] = [:]
    private var nextFlight = 0

    /// A translation the quit didn't wait for: what was read goes into the history, marked interrupted (its row says
    /// so and offers Translate Again).
    func keepInterrupted() {
        for (_, f) in inFlight.sorted(by: { $0.key < $1.key }) {
            remember(ScreenTextEntry(translated: false, text: f.text, target: f.into, outcome: ScreenTextEntry.interrupted))
        }
        if !inFlight.isEmpty { emit(["event": "screen_translate_interrupted", "count": inFlight.count]) }
        inFlight.removeAll()
    }

    /// The Text & Translation page's Translate Again (an interrupted entry): the text as read, translated as a fresh
    /// ⌥T's would be, onto the clipboard only (no field is waiting for it).
    func translateAgain(_ text: String) {
        Self.warmTranslator()
        translate(text, image: nil, target: nil)
    }

    private func translate(_ text: String, image: CGImage?, target: Target?) {
        let working = { (key: String) in
            var t = Island.Toast(text: Loc.t(key, table: "Capture"), actionTitle: nil, action: nil)
            t.key = Self.toastKey
            t.working = true
            t.seconds = Self.translateBudget
            island.toast(t)
        }
        working("capture.text.translating")
        let cloud = Self.translateCloud
        // "⌥T translates into": Auto (your own language ↔ the other one, "auto:H|O"), or a language — always that
        // language: a text already in it comes back as it is (`X|keep`, 2026-10-30)
        let setting = Self.translateConfig.target
        let detected = TranslateDirection.language(of: text)
        let into: String
        switch TranslateDirection.plan(setting, detected: detected, pair: TranslateTargets.pair) {
        case .already(let x):
            emit(["event": "screen_translate", "ok": true, "ms": 0, "detected": detected ?? NSNull(), "already": x.rawValue])
            return alreadyIn(x, text)
        case .send(let r): into = r
        }
        let flight = nextFlight
        nextFlight += 1
        inFlight[flight] = (text, into)
        let t0 = CACurrentMediaTime()
        // a cold model: the line says it is still at it (the result's line replaces it, by its key)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stillAfter) { [weak self] in
            guard self?.inFlight[flight] != nil, island.toastLive(key: Self.toastKey) else { return }
            working("capture.text.still_translating")
        }
        // the server this press started: wait for it (from the key-down), not the CLI — the dogfood's first ⌥T after
        // every launch checked once, found nothing yet, and fell to the CLI
        let until = Self.warmSpawned.map { $0 + Self.serverWait } ?? 0
        DispatchQueue.global(qos: .userInitiated).async {
            var r: [String: Any]?
            var serverTimedOut = false
            while !WarmServer.running("polish-serve") && CACurrentMediaTime() < until { usleep(50_000) }
            if WarmServer.running("polish-serve") {
                var req: [String: Any] = ["cmd": "translate", "text": text, "target": into]
                if let c = cloud { req["cloud"] = c }
                let c0 = CACurrentMediaTime()
                // a server that goes away mid-request ends the wait at once (then the CLI below)
                r = WarmServer.call("polish-serve", req, timeout: Self.serverAllowance) { _ in !WarmServer.running("polish-serve") }.answer
                // a live server that didn't answer in time is still at it: a second copy of the model through the CLI
                // would double the memory and the wait — the translation failed (Try Again)
                serverTimedOut = r == nil && WarmServer.running("polish-serve") && CACurrentMediaTime() - c0 >= Self.serverAllowance - 1
            }
            if r == nil && !serverTimedOut {       // no server (or it went away): the CLI, the key on stdin
                var o: [String: Any] = ["text": text, "target": into]
                if let c = cloud { o["cloud"] = c }
                let body = try? JSONSerialization.data(withJSONObject: o)
                let sem = DispatchSemaphore(value: 0)
                Task {
                    do {
                        r = try await ScriptRunner.shared.json("polish.py", ["translate", "--stdin"], stdin: body, timeout: Self.cliAllowance)
                    } catch ScriptError.failed(_, let stdout, _) {
                        r = Scripts.json(stdout)        // {"ok": false, "code": …}: why, for the line below
                    } catch {}
                    sem.signal()
                }
                sem.wait()
            }
            DispatchQueue.main.async {
                // quitting kept it as interrupted already: nothing more to say
                guard self.inFlight.removeValue(forKey: flight) != nil else { return }
                let out = (r?["ok"] as? Bool == true ? r?["text"] as? String : nil) ?? ""
                let kept = out.isEmpty ? nil : DictationTranslateRoute.keptAsIs(request: into, source: text, output: out)
                var ev: [String: Any] = ["event": "screen_translate", "ok": !out.isEmpty, "ms": Int((CACurrentMediaTime() - t0) * 1000),
                                         "cloud": r?["cloud"] ?? NSNull(), "model": r?["model"] ?? NSNull(), "target": into,
                                         "detected": detected ?? NSNull(), "already": kept?.rawValue ?? NSNull(),
                                         "server_timed_out": serverTimedOut]
                if let e = r?["cloud_error"] { ev["cloud_error"] = e }
                if ProcessInfo.processInfo.environment["BLURT_TEST_COMMANDS"] == "1" { ev["text"] = out }
                emit(ev)
                guard !out.isEmpty else {
                    if serverTimedOut { return self.failed(text, image: image, target: target) }
                    let why = TranslateFailure(r?["code"] as? String)
                    // nothing here can translate (no cloud model, no local one downloaded yet): say what it takes, with
                    // the way there — "failed" with Try Again would only fail again
                    if why == .noModel { return self.needsModel() }
                    guard cloud == nil, why == .other else { return self.failed(text, image: image, target: target, why: why) }
                    return Dictation.shared.refreshPolishModel {
                        if Dictation.shared.polishModel == nil { self.needsModel() } else { self.failed(text, image: image, target: target) }
                    }
                }
                if let x = kept { return self.alreadyIn(x, text) }
                // the translation is on the clipboard (and pasted by dictation's rules), the island's one line says what
                // became of it, and when it went nowhere else the card under the island shows it whole, with Copy
                self.deliver(out, target: target) { o in
                    island.toast(Loc.t(ScreenTextPaste.lineKey(o, translate: true), table: "Capture"), key: Self.toastKey,
                                 icon: .check, seconds: 5)
                    if ScreenTextPaste.showsCard(o) { ScreenTextCard.shared.show(out) }
                    self.remember(ScreenTextEntry(translated: true, text: out, source: text, target: into, outcome: o.rawValue))
                }
            }
        }
    }

    /// The translation failed: the text itself still helps — copied, and said so, with Try Again on the same text (a
    /// server still loading answers the next try). Never pasted: it isn't what was asked for.
    /// `why`: the cloud's key refused (Settings, not Try Again), out of quota, unreachable — said in the line.
    private func failed(_ text: String, image: CGImage?, target: Target?, why: TranslateFailure = .other) {
        let key = [TranslateFailure.key: "capture.text.translate_key", .quota: "capture.text.translate_quota",
                   .offline: "capture.text.translate_offline"][why] ?? "capture.text.translate_failed"
        deliver(text, target: nil) { _ in
            if why.needsSettings {
                return island.toast(Loc.t(key, table: "Capture"), key: Self.toastKey, icon: .warning, seconds: 8,
                                    actionTitle: Loc.t("dictation.translate.toast.setup", table: "Dictation"), action: {
                    AppEnvironment.settings?.show(pane: "speech/speech.services")
                })
            }
            island.toast(Loc.t(key, table: "Capture"), key: Self.toastKey, icon: .warning, seconds: 8,
                         actionTitle: Loc.t("capture.text.try_again", table: "Capture"), action: { [weak self] in
                emit(["event": "screen_translate_retry"])
                Self.warmTranslator()
                self?.translate(text, image: image, target: target)
            })
        }
    }

    /// No model to translate with: where to get one (Settings → Models, its cloud services and the download).
    private func needsModel() {
        emit(["event": "screen_translate_unavailable"])
        island.toast(Loc.t("capture.text.translate_needs_model", table: "Capture"), key: Self.toastKey, icon: .warning, seconds: 8,
                     actionTitle: Loc.t("dictation.translate.toast.setup", table: "Dictation"), action: {
            AppEnvironment.settings?.show(pane: "speech/speech.services")
        })
    }

    /// A fixed language the text is in already: the original, copied as it is (not pasted: it isn't a translation),
    /// and the island says so — "Already in English · original copied". No card: the text is on the screen.
    private func alreadyIn(_ setting: DictationTranslateTarget, _ text: String) {
        deliver(text, target: nil) { [weak self] o in
            self?.remember(ScreenTextEntry(translated: false, text: text, outcome: o.rawValue))
            island.toast(Loc.t(ScreenTextPaste.lineKey(.alreadyInTarget, translate: true), table: "Capture", Dictation.languageName(setting)),
                         key: Self.toastKey, icon: .check, seconds: 5)
        }
    }
}

// MARK: - The drag

/// A crosshair and the loupe (Loupe.swift) until the drag starts, as Bob's: transparent windows over every screen take
/// the mouse, invisible until the screen's stills are in (so no still holds the picker itself); the selection is the
/// one solid line every area picker draws (BrandColor.Island.selection) with a faint fill of it, the same while it is
/// drawn and after; the loupe's label says the point, then the selection's size. Letting go reads the selection from
/// the same still (what the user saw, no second capture); Esc or a click without a drag cancels.
final class TextDragPicker {
    private var windows: [KeyWindow] = []
    private let done: (CGRect?, CGImage?) -> Void
    /// ⌥C's or ⌥T's: what a stale grant's line names
    private let use: ScreenHelp.Use
    private var finished = false
    var start: NSPoint?
    var current: NSPoint?
    /// the pointer, global AppKit points
    var pointer = NSEvent.mouseLocation
    let stills = LoupeStills()
    var selection: NSRect? {
        guard let a = start, let b = current else { return nil }
        return NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    init(use: ScreenHelp.Use = .text, done: @escaping (CGRect?, CGImage?) -> Void) { self.use = use; self.done = done }

    func show() {
        for screen in NSScreen.screens {
            let w = KeyWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.level = .screenSaver
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = false
            w.acceptsMouseMovedEvents = true
            w.alphaValue = 0
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let v = TextDragView(frame: NSRect(origin: .zero, size: screen.frame.size))
            v.picker = self
            w.contentView = v
            w.setFrame(screen.frame, display: false)
            w.orderFrontRegardless()
            windows.append(w)
        }
        stills.capture(NSScreen.screens) { [weak self] in
            guard let self = self, !self.finished else { return }
            self.windows.forEach { $0.alphaValue = 1 }
            self.redraw()
            // no still at all with Screen Recording allowed: a stale grant, said before the drag
            Snapper.checkStills(self.stills.stills.count, use: self.use) { [weak self] in
                guard let self = self, !self.finished else { return }
                self.start = nil
                self.finish()
            }
        }
        // the key window under the pointer takes Esc without activating Blurt; the crosshair from the first move
        windows.first { $0.frame.contains(NSEvent.mouseLocation) }?.makeKey()
        NSCursor.crosshair.push()
        emit(["event": "screen_text_picker", "screens": windows.count])
    }

    func moved(to p: NSPoint) {
        let old = pointer
        pointer = p
        for w in windows {
            guard let v = w.contentView else { continue }
            if selection != nil { v.needsDisplay = true; continue }
            v.setNeedsDisplay(Loupe.frame(for: old, in: v).insetBy(dx: -12, dy: -12))
            v.setNeedsDisplay(Loupe.frame(for: p, in: v).insetBy(dx: -12, dy: -12))
        }
    }

    func redraw() { windows.forEach { $0.contentView?.needsDisplay = true } }

    func finish() {
        let r = selection
        let crop = r.flatMap { stills.crop($0) }
        close()
        guard let s = r, s.width >= 4, s.height >= 4 else { return done(nil, nil) }
        done(toCG(s).integral, crop)
    }

    func close() {
        guard !finished else { return }
        finished = true
        stills.cancel()
        NSCursor.pop()
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }
}

final class TextDragView: NSView {
    weak var picker: TextDragPicker?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self))
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func keyDown(with event: NSEvent) { if event.keyCode == UInt16(kVK_Escape) { picker?.close(); ScreenTextCopy.shared.cancel() } }

    private func global(_ e: NSEvent) -> NSPoint { window!.convertPoint(toScreen: e.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { NSCursor.crosshair.set(); picker?.moved(to: global(event)) }
    override func mouseDown(with event: NSEvent) { picker?.start = global(event); picker?.current = global(event); picker?.moved(to: global(event)) }
    override func mouseDragged(with event: NSEvent) { picker?.current = global(event); picker?.moved(to: global(event)) }
    override func mouseUp(with event: NSEvent) { picker?.current = global(event); picker?.finish() }

    override func draw(_ dirty: NSRect) {
        guard let p = picker, let w = window else { return }
        if let s = p.selection {
            let r = s.offsetBy(dx: -w.frame.minX, dy: -w.frame.minY)
            if !r.intersection(bounds).isEmpty {
                BrandColor.Island.selection.withAlphaComponent(0.10).setFill()
                r.intersection(bounds).fill()
                // the one line, just outside the area (nothing of it lands in what is read)
                let edge = NSBezierPath(rect: r.insetBy(dx: -1, dy: -1))
                edge.lineWidth = 2
                BrandColor.Island.selection.setStroke()
                edge.stroke()
            }
        }
        Loupe.draw(pointer: p.pointer, in: self, stills: p.stills, label: p.selection.map(Loupe.sizeLabel))
    }
}
