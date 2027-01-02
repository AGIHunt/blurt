// Dictation's test hooks (BLURT_TEST_COMMANDS=1, the `dictation …` command of SnapApp.swift's channel). Nothing here
// posts an event to any app: the key script goes straight into DictationTrigger (the path the event tap feeds), and
// the only text view a test pastes into is the test pad — a window of this app, focused by it.
import AppKit
import BlurtCore
import Carbon.HIToolbox

extension App {
    func dictationCommand(_ arg: String) {
        let parts = arg.split(separator: " ", maxSplits: 1).map(String.init)
        let rest = parts.count > 1 ? parts[1] : ""
        let d = Dictation.shared
        switch parts.first ?? "" {
        case "keys":
            // each event at its scripted time from now, through the same path the event tap uses
            let base = CACurrentMediaTime()
            for e in DictationTrigger.parse(rest) {
                let (t, shifted): (Double, DictationTrigger.Event) = {
                    switch e {
                    case let .flags(c, f, t): return (t, .flags(keyCode: c, flags: f, time: base + t))
                    case let .press(down, t): return (t, .press(down: down, time: base + t))
                    case let .keyDown(c, t): return (t, .keyDown(keyCode: c, time: base + t))
                    case let .mouseDown(t): return (t, .mouseDown(time: base + t))
                    case let .islandClick(t): return (t, .islandClick(time: base + t))
                    case let .islandTranslateClick(t): return (t, .islandTranslateClick(time: base + t))
                    case let .tick(t): return (t, .tick(time: base + t))
                    }
                }()
                DispatchQueue.main.asyncAfter(deadline: .now() + t) { d.handle(shifted) }
            }
        case "toggle": d.toggle()
        case "set":                 // set KEY true|false|NUMBER|-: record.dictation.KEY (- = unset)
            let a = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard a.count == 2 else { return }
            var v: Any? = a[1]
            if a[1] == "-" { v = nil } else if a[1] == "true" { v = true } else if a[1] == "false" { v = false } else if let n = Double(a[1]) { v = n }
            Dictation.set(a[0], v)
            emit(["event": "dictation_test_set", "key": a[0], "value": v.map { "\($0)" } ?? "default"])
        case "stop-after":          // stop-after SECONDS: the next dictation stops (as the key-up would) at that point of the wav
            d.testStopAfter = Double(rest)
            emit(["event": "dictation_test_stop_after", "seconds": d.testStopAfter ?? NSNull()])
        case "wav":                 // wav PATH: the "microphone" for the next dictations (a file, never the real mic)
            d.testWav = rest.isEmpty ? nil : rest
            emit(["event": "dictation_test_wav", "wav": d.testWav ?? NSNull()])
        case "paste-policy":
            // paste-policy front=other|self|none secure=0|1 ax=0|1 text=yes|no|unknown: what DictationInsert would do
            var kv: [String: String] = [:]
            for p in rest.split(separator: " ") { let a = p.split(separator: "=", maxSplits: 1).map(String.init); if a.count == 2 { kv[a[0]] = a[1] } }
            let decision = DictationPastePolicy.decide(.init(
                hasFrontApp: kv["front"] != "none", frontIsBlurt: kv["front"] == "self", secureInput: kv["secure"] == "1",
                accessibility: kv["ax"] != "0", focusIsText: kv["text"] == "yes" ? true : kv["text"] == "no" ? false : nil))
            emit(["event": "dictation_paste_policy", "decision": "\(decision)"])
        case "send-policy":
            // send-policy front=other|self|none secure=0|1 ax=0|1: whether a double tap would press Return (a test
            // build never does: a double tap through `keys` logs "would press Return" in dictation_test_send)
            var kv: [String: String] = [:]
            for p in rest.split(separator: " ") { let a = p.split(separator: "=", maxSplits: 1).map(String.init); if a.count == 2 { kv[a[0]] = a[1] } }
            let decision = DictationSendPolicy.decide(hasFrontApp: kv["front"] != "none", frontIsBlurt: kv["front"] == "self",
                                                      secureInput: kv["secure"] == "1", accessibility: kv["ax"] != "0")
            emit(["event": "dictation_send_policy", "decision": "\(decision)"])
        case "cancel": d.cancel()
        case "no-field": DictationInsert.testNoField = rest == "on"   // no-field on|off: the test pad's paste found no text field
        case "keep": d.keepText(rest, id: "test")                       // keep TEXT: the island keeps TEXT with Copy
        case "memory-pressure": DispatchQueue.global().async { MemoryPressure.shared.relieve(critical: rest == "critical") }  // as macOS would
        case "front":               // front NAME: the app in front as the paste check sees it (a slow take's user moved on)
            d.testFront = rest.isEmpty ? "test-pad" : rest
            emit(["event": "dictation_test_front", "front": d.testFront])
        case "models":
            // models missing|vad|installed|-: what dictation-models said (- = ask it again; vad = the model is there,
            // the VAD isn't) · models reload|state: dictation's recogniser as the key sees it (reload: read the list
            // again first). One case: a second `case "models"` further down was never reached, and `state` faked an
            // installed model. Anything else is an error, never a fake state.
            switch rest {
            case "-": d.refreshSpeechModels()
            case "missing", "vad", "installed":
                let ok = rest != "missing", vad = rest != "vad" && ok
                d.setSpeechModels(["selected": "test-asr", "recommended": "test-asr", "ready": ok && vad,
                                   "selected_installed": ok,
                                   "missing": (vad ? [] : ["silero-vad"]) + (ok ? [] : ["test-asr"]),
                                   "models": [["id": "test-asr", "installed": ok]]])
            case "reload", "state":
                MainActor.assumeIsolated {
                    Task { @MainActor in
                        if rest == "reload" { await DictationModels.shared.load() }
                        let m = DictationModels.shared
                        emit(["event": "dictation_models_state", "ready": m.dictationReady.map { $0 as Any } ?? NSNull(),
                              "selected": m.selectedASR?.id ?? NSNull(), "recommended": m.recommendedASR?.id ?? NSNull(),
                              "owner": Dictation.shared.deferredTo.map { Int($0) } ?? NSNull()])
                    }
                }
            default:
                emit(["event": "dictation_test_error", "command": "models", "arg": rest,
                      "error": "models missing|vad|installed|-|reload|state"])
            }
        case "retry": d.retry(rest, via: "test")    // retry ID: a failed take again (the island's / history's Retry)
        case "failed-line": d.toastFailed(rest.isEmpty ? "test" : rest, .timedOut)   // failed-line ID: the island's "not recognised" line, with Retry
        case "apply":
            d.apply()
            d.refreshPolishModel { emit(["event": "dictation_polish_model", "model": d.polishModel ?? NSNull()]) }
        case "tap":
            // tap ok|failed: what a (simulated) tapCreate answers from now on; `apply` / the poll ask it.
            // tap disable [stuck]: the system turned the tap off (stuck: enabling it again doesn't hold → a new one)
            if rest.hasPrefix("disable") {
                DictationKeys.testTapReenables = !rest.hasSuffix("stuck")
                d.testTapDisabled()
            } else {
                DictationKeys.testTap = rest.isEmpty ? nil : rest
            }
            emit(["event": "dictation_test_tap", "tap": DictationKeys.testTap ?? NSNull()])
        case "filter":
            // filter ok|failed: what an active (Fn filter) tapCreate answers; filter-event CODE below: what it does
            DictationKeys.testFilterTap = rest.isEmpty ? nil : rest
            emit(["event": "dictation_test_filter", "filter": DictationKeys.testFilterTap ?? NSNull()])
        case "filter-event":
            // filter-event CODE: a flagsChanged of key CODE reaching the filter — dropped (kept from macOS) or passed
            let code = Int(rest) ?? 63
            emit(["event": "dictation_filter_event", "key_code": code, "dropped": d.testFilterDecision(code),
                  "filter": d.fnFiltering, "swallowed": d.fnSwallowed])
        case "im", "ax":            // im on|off, ax on|off: Input Monitoring / Accessibility as macOS would report them
            let on: Bool? = rest == "on" ? true : rest == "off" ? false : nil
            if parts[0] == "im" { DictationKeys.testInputMonitoring = on } else { DictationKeys.testAccessibility = on }
            emit(["event": "dictation_test_access", "which": parts[0], "on": on ?? NSNull()])
        case "activate": d.testRefreshListener("activate")       // what NSApplication.didBecomeActive does
        case "heard":
            // heard CODE other|self: a press and release as the listener reports them (the tap's flagsChanged path),
            // with another app in front or Blurt — what "last key heard from another app" is made of
            let a = rest.split(separator: " ").map(String.init)
            d.testHeard(keyCode: Int(a.first ?? "61") ?? 61, otherApp: (a.count > 1 ? a[1] : "other") == "other")
        case "nudge": d.nudge(rest.isEmpty ? "test" : rest)     // the island's reminder, through its once-a-day rule
        case "setup": d.openSetup()                             // what "Turn On Dictation…" does
        case "status":
            emit(["event": "dictation_status", "phase": d.phase.rawValue, "pending": d.queue.ids, "inserting": d.inserting,
                  "speech_model_missing": d.speechModelMissing, "failed": Array(d.failedTakes.keys), "cancelled": Array(d.cancelledTakes.keys), "reformat_for": d.reformatAfterPaste.pending?.id ?? NSNull(), "speech_missing": d.speechModels?.missing ?? [], "tap": d.tapInstalled, "test_mode": DictationInsert.testMode, "polish_model": d.polishModel ?? NSNull(),
                  "needs_setup": d.needsSetup, "key": Dictation.key.rawValue, "asked_version": Config.shared["app.dictation_asked_version"] ?? NSNull(),
                  "nudged_at": Config.shared["app.dictation_nudged_at"] ?? NSNull(), "prompted_flag": Config.shared["app.dictation_prompted"] ?? NSNull(),
                  "input_monitoring": DictationKeys.inputMonitoring, "accessibility": DictationKeys.accessibility,
                  "listener": d.listenerKind.rawValue, "tap_generation": d.tapGeneration, "mode": Dictation.mode.rawValue,
                  "filter": d.fnFiltering, "swallowed": d.fnSwallowed,
                  "last_other_app": d.lastKeyFromOtherApp.map { $0.timeIntervalSince1970 } ?? NSNull(),
                  "history": DictationHistory.shared.load().count, "last": d.lastResult ?? NSNull()])
        case "testpad": DictationTestPad.command(rest)
        case "select-in":           // select-in PID LABEL N WORD: the Nth WORD of another app's text box selected, as a voice edit does (a test's own browser)
            let a = rest.split(separator: " ", maxSplits: 3).map(String.init)
            guard a.count == 4, let pid = pid_t(a[0]), let n = Int(a[2]), let f = DictationField.labelled(a[1], pid: pid), let now = f.read() else {
                return emit(["event": "dictation_test_select", "result": "no_field"])
            }
            let ns = now.text as NSString
            var at = NSRange(location: 0, length: 0), from = 0
            for _ in 0..<n { at = ns.range(of: a[3], options: .literal, range: NSRange(location: from, length: ns.length - from)); from = NSMaxRange(at) }
            let t0 = CACurrentMediaTime()
            f.select(at) { r in
                emit(["event": "dictation_test_select", "result": "\(r)", "location": at.location, "cursor": now.selection.location, "chars": ns.length,
                      "ms": Int((CACurrentMediaTime() - t0) * 1000)])
            }
        case "translate":           // translate toggle [island] | target auto|en|zh | cloud on|off | app BUNDLE | learned BUNDLE | auto | reset | status
            let a = rest.split(separator: " ").map(String.init)
            switch a.first ?? "" {
            case "toggle": d.toggleTranslate(via: a.count > 1 && a[1] == "island" ? "island" : "command")
            case "target" where a.count > 1:
                var c = Dictation.translateConfig; c.target = DictationTranslateTarget(rawValue: a[1]) ?? .auto; Dictation.setTranslateConfig(c)
            case "cloud" where a.count > 1:     // the Translate job (Settings → Models): Auto, or this Mac
                CloudStore.setChoice(a[1] == "on" ? .auto : .local, for: .translate)
            case "app" where a.count > 1:
                var c = Dictation.translateConfig; c.apps.insert(a[1]); Dictation.setTranslateConfig(c)
            case "learned" where a.count > 1: d.announceLearned(bundle: a[1])     // the suggestion accepted: said, with Undo
            case "auto": emit(["event": "dictation_translate_auto", "home": TranslateTargets.pair.home.rawValue,
                               "other": TranslateTargets.pair.other?.rawValue ?? NSNull(), "label": TranslateTargets.autoLabel()])
            case "reset": Dictation.set("translate", nil); Dictation.set("translate_hint_shown", nil); Dictation.set("translate_cloud_hint", nil)
            default: break
            }
            emit(["event": "dictation_translate_status", "on": d.translating.on, "source": d.translating.source,
                  "toggles": d.translating.toggles, "engine": d.translateEngine.rawValue, "config": Dictation.translateConfig.json ?? [:]])
        case "edit":                // edit down|up|phone-down|phone-up|apply|discard|undo|touch: ⌥E and the island's buttons
            switch rest {
            case "down", "up": d.editKey(down: rest == "down", phone: false)
            case "phone-down", "phone-up": d.editKey(down: rest == "phone-down", phone: true)
            case "apply": d.applyEdit(via: "test")
            case "discard": d.discardEdit(via: "test")
            case "undo": d.undoEdit(via: "test")
            case "touch": d.touched()
            case let t where t.hasPrefix("press "): emit(["event": "live_press", "ok": LiveTranscript.shared.press(String(t.dropFirst(6)))])
            case "click": if let t = island.currentToast { island.dismissToast(); t.action?() }     // the line's button, as a click does it
            default: break
            }
        case "style":
            // style status | toggle [island] | reformat | chip | undo | set CATEGORY|BUNDLE STYLE|- | suggest BUNDLE |
            // answer yes|no (the island's open question) | reset — dictation styles (DictationStyles.swift)
            let a = rest.split(separator: " ").map(String.init)
            switch a.first ?? "status" {
            case "toggle": d.toggleStyle(via: a.count > 1 && a[1] == "island" ? .island : .shift)
            case "reformat": d.reformatLast(via: "test")
            case "chip": if let lp = d.lastPaste { d.reformat(lp, to: .structured, action: "reformat", via: "chip") }
            case "undo": if let lp = d.lastPaste { d.reformat(lp, to: lp.original, action: "undo", via: "test") }
            // click: the island's current toast's button, as a click on it (the chip / Undo of the take it was for)
            case "click": if let t = island.currentToast { island.dismissToast(); t.action?() }
            case "set" where a.count > 2:
                var c = Dictation.styleConfig
                let st = DictationStyle(rawValue: a[2])
                if let cat = DictationAppCategory(rawValue: a[1]) { c.categories[cat] = st } else { c.apps[a[1]] = st }
                Dictation.setStyleConfig(c)
            case "reset": Dictation.set("styles", nil); Dictation.set("style_asked", nil); Dictation.set("style_hint_shown", nil)
            case "app": d.testStyleBundle = a.count > 1 && a[1] != "-" ? a[1] : nil
            case "suggest" where a.count > 1: d.checkStyleSuggestion(bundle: a[1])
            case "answer":
                if let t = island.currentToast {
                    island.dismissToast()
                    if a.count > 1 && a[1] == "no" { t.second?() } else { t.action?() }
                }
            default: break
            }
            let lp = d.lastPaste
            emit(["event": "dictation_style_status", "style": d.styleDecision?.style.rawValue ?? NSNull(),
                  "source": d.styleDecision?.source.rawValue ?? NSNull(), "base": d.styleDecision?.base.rawValue ?? NSNull(),
                  "category": d.styleDecision?.category.rawValue ?? NSNull(), "toggles": d.styleToggles,
                  "config": Dictation.styleConfig.json ?? NSNull(), "asked": Dictation.settings["style_asked"] ?? NSNull(),
                  "last": lp.map { ["id": $0.id, "original": $0.original.rawValue, "current": $0.current.rawValue, "typed": $0.typed,
                                    "location": $0.location ?? -1] as [String: Any] } ?? NSNull(),
                  "toast": island.currentToast?.text ?? NSNull()])
        case "lab": MainActor.assumeIsolated { DictationLabModel.testCommand(rest) }    // the Dictation Lab (DictationLab.swift)
        case "vocab":
            // vocab add TERM[|SOUNDS,…] | remove TERM | accept TERM | reject TERM | list — the store Settings edits
            let a = rest.split(separator: " ", maxSplits: 1).map(String.init)
            let arg = a.count > 1 ? a[1] : ""
            let v = DictationVocabulary.shared
            switch a.first ?? "list" {
            case "add":
                let p = arg.split(separator: "|", maxSplits: 1).map(String.init)
                v.add(p.first ?? "", soundsLike: p.count > 1 ? p[1].split(separator: ",").map(String.init) : [])
            case "remove": v.remove(arg)
            case "accept": v.accept(arg)
            case "reject": v.reject(arg)
            case "seed": d.seedVocabulary()
            default: break
            }
            let all = v.load()
            emit(["event": "dictation_vocab_list", "active": all.filter { $0.state == .active }.map { "\($0.term)|\($0.source.rawValue)|\($0.soundsLike.joined(separator: ","))|\($0.hits)" },
                  "suggestions": all.filter { $0.state == .suggested }.map { "\($0.term)|\($0.soundsLike.joined(separator: ","))|\($0.seen)" },
                  "other": all.filter { $0.state == .rejected || $0.state == .removed }.map { "\($0.term)|\($0.state.rawValue)" }])
        case "watch":
            // watch seconds N | key return | status: the after-typing watch (DictationWatch) — its length, Return pressed in the
            // field it watches, and whether it runs
            let a = rest.split(separator: " ").map(String.init)
            if a.first == "seconds", a.count > 1, let n = Double(a[1]) { DictationWatch.seconds = n }
            if a == ["key", "return"] { DictationWatch.shared.keyDown(keyCode: kVK_Return, command: false, shift: false, option: false, control: false) }
            emit(["event": "dictation_watch_status", "watching": DictationWatch.shared.watching, "seconds": DictationWatch.seconds])
        case "context":             // what the start of a dictation would read now (counts only, never the text)
            let c = DictationContext.capture()
            emit(["event": "dictation_context_probe", "found": c != nil, "before": c?.before.count ?? 0, "after": c?.after.count ?? 0,
                  "selection": c?.selection.count ?? 0, "title": c?.title ?? NSNull(), "app": c?.app ?? NSNull()])
        case "settings-scroll": NotificationCenter.default.post(name: DictationPane.scrollRequest, object: rest)
        case "clear":
            // clear ask: Clear History… in the menu over the history | clear key return|esc: a real
            // key event to the question's sheet (which button answers ↩ / Esc) | clear click cancel|clear
            MainActor.assumeIsolated {
                let a = rest.split(separator: " ").map(String.init)
                switch a.first ?? "ask" {
                case "ask":
                    SettingsController.shared.show(pane: "dictation/dictation.history_saved")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        NotificationCenter.default.post(name: DictationPane.scrollRequest, object: "clear")
                    }
                case "key":
                    guard let w = NSApp.windows.first(where: { $0.isSheet && $0.isVisible && $0.sheetParent is MainWindow }) else { return }
                    let esc = a.count > 1 && a[1] == "esc"
                    if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: w.windowNumber, context: nil, characters: esc ? "\u{1b}" : "\r",
                                                charactersIgnoringModifiers: esc ? "\u{1b}" : "\r", isARepeat: false, keyCode: esc ? 53 : 36) {
                        NSApp.postEvent(e, atStart: false)
                    }
                case "click":           // clear click cancel|clear: the question's button, as a click would (its action)
                    NotificationCenter.default.post(name: DictationPane.scrollRequest, object: a.count > 1 && a[1] == "clear" ? "answer:yes" : "answer:no")
                default: break
                }
            }
        case "polish": MainActor.assumeIsolated { DictationModels.shared.testCommand(rest) }    // the model rows' buttons
        case "downloads": MainActor.assumeIsolated { ModelDownloads.shared.testCommand(rest) }  // the one download manager
        case "history":
            let a = rest.split(separator: " ", maxSplits: 1).map(String.init)
            MainActor.assumeIsolated {
                switch a.first ?? "show" {
                // the history is a page of the main window (MainWindow/DictationPage.swift); these drive it
                case "raw": DictationHistoryWindow.shared.toggleRaw(a.count > 1 ? a[1] : nil)
                case "mode": DictationHistoryWindow.shared.setMode(a.count > 1 ? a[1] : "polished")   // polished | raw | compare
                case "item": DictationHistoryWindow.shared.makeItem(a.count > 1 ? a[1] : nil)
                case "query": DictationHistoryWindow.shared.setQuery(a.count > 1 ? a[1] : "")
                case "delete": DictationHistoryWindow.shared.delete(a.count > 1 ? a[1] : nil)
                case "select": DictationHistoryWindow.shared.testSelect((a.count > 1 ? a[1] : "").split(separator: ",").map(String.init))
                case "feedback": DictationHistoryWindow.shared.testFeedback()
                case "player": DictationHistoryWindow.shared.testPlayer(a.count > 1 ? a[1] : "")   // play | seek S | drag S | speed | space
                case "tab": DictationHistoryWindow.shared.testTab(a.count > 1 ? a[1] : "history")    // history | words | options | lab
                case "key": DictationHistoryWindow.shared.testKey(a.count > 1 ? a[1] : "")       // delete | cmd+c | cmd+z | cmd+f | esc | up | down
                // edit [ID] (opens the editor) | correct ID TEXT (saves a correction, as "Save Correction" does)
                case "edit": DictationHistoryWindow.shared.testEdit(a.count > 1 ? a[1] : nil)
                // note add | note undo: the saved correction's note — Add (the words found), then its Undo
                case "note": DictationHistoryWindow.shared.testNote(a.count > 1 ? a[1] : "add")
                case "correct":
                    let b = (a.count > 1 ? a[1] : "").split(separator: " ", maxSplits: 1).map(String.init)
                    DictationHistoryWindow.shared.testCorrect(b.first, text: b.count > 1 ? b[1] : "")
                default: DictationHistoryWindow.shared.show()
                }
            }
        default: break
        }
    }
}

/// Tests only: a plain window of ours with a text view that has the focus — what a dictation pastes into in a test
/// (never another app). `dictation testpad text` reports what it holds ("dictation_testpad" event).
enum DictationTestPad {
    static var window: NSWindow?
    static var textView: NSTextView?
    static var pasteboardBefore = ""

    /// The clipboard's types and a hash of its data — enough to tell it came back unchanged, without its content.
    static func pasteboardSignature() -> String {
        let s = DictationInsert.Saved.take()
        var h = Hasher()
        for item in s.items { for (t, d) in item { h.combine(t.rawValue); h.combine(d) } }
        return "\(s.items.count):\(h.finalize())"
    }

    static func command(_ arg: String) {
        // set TEXT: the pad holds TEXT with the cursor at its end (a document to dictate into: the context);
        // replace FROM => TO: the user's own edit after a dictation (the first FROM after the cursor's line start)
        // (a ▮ in TEXT puts the cursor there instead: dictating into the middle of a sentence)
        if arg.hasPrefix("set "), let tv = textView {
            let s = String(arg.dropFirst(4)).replacingOccurrences(of: "\\n", with: "\n")
            let caret = (s as NSString).range(of: "\u{25AE}")
            tv.string = s.replacingOccurrences(of: "\u{25AE}", with: "")
            tv.setSelectedRange(NSRange(location: caret.location == NSNotFound ? (tv.string as NSString).length : caret.location, length: 0))
            return emit(["event": "dictation_testpad", "set": (tv.string as NSString).length])
        }
        if arg.hasPrefix("replace "), let tv = textView {
            let p = String(arg.dropFirst(8)).components(separatedBy: " => ")
            guard p.count == 2 else { return }
            let r = (tv.string as NSString).range(of: p[0], options: .backwards)
            if r.location != NSNotFound, tv.shouldChangeText(in: r, replacementString: p[1]) {
                tv.replaceCharacters(in: r, with: p[1])
                tv.didChangeText()
            }
            return emit(["event": "dictation_testpad", "replaced": r.location != NSNotFound, "text": tv.string])
        }
        // select TEXT: the last TEXT in the pad is selected
        if arg.hasPrefix("select "), let tv = textView {
            let r = (tv.string as NSString).range(of: String(arg.dropFirst(7)), options: .backwards)
            if r.location != NSNotFound { tv.setSelectedRange(r) }
            return emit(["event": "dictation_testpad", "selected": r.location != NSNotFound])
        }
        // at X,Y: the pad's top-left corner there (global top-left points) — e.g. under the island, where the live
        // transcript has to make way for its caret
        if arg.hasPrefix("at "), let w = window {
            let v = arg.dropFirst(3).split(separator: ",").compactMap { Double($0) }
            guard v.count == 2 else { return }
            w.setFrameTopLeftPoint(NSPoint(x: v[0], y: primaryHeight - v[1]))
            return emit(["event": "dictation_testpad", "frame": [w.frame.minX, primaryHeight - w.frame.maxY, w.frame.width, w.frame.height]])
        }
        switch arg {
        case "close":
            window?.orderOut(nil)
            window = nil
        case "text":
            emit(["event": "dictation_testpad", "text": textView?.string ?? NSNull(), "window": window?.windowNumber ?? -1,
                  "key": window?.isKeyWindow ?? false, "pasteboard_restored": pasteboardSignature() == pasteboardBefore])
        default:
            if window == nil {
                let w = NSWindow(contentRect: NSRect(x: 260, y: 260, width: 560, height: 300),
                                 styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
                w.title = "Dictation test pad"
                w.isReleasedWhenClosed = false
                if let a = ProcessInfo.processInfo.environment["BLURT_APPEARANCE"] { w.appearance = NSAppearance(named: a == "dark" ? .darkAqua : .aqua) }
                let scroll = NSTextView.scrollableTextView()
                scroll.frame = w.contentView!.bounds
                scroll.autoresizingMask = [.width, .height]
                let tv = scroll.documentView as! NSTextView    // swiftlint:disable:this force_cast
                tv.font = .systemFont(ofSize: 15)
                tv.textContainerInset = NSSize(width: 10, height: 10)
                tv.isRichText = false
                w.contentView?.addSubview(scroll)
                window = w
                textView = tv
            }
            window?.orderFrontRegardless()      // shown, not activated: the user's front app keeps the focus
            if let tv = textView { window?.makeFirstResponder(tv) }
            pasteboardBefore = pasteboardSignature()     // the user's clipboard is never shown, only compared
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                emit(["event": "dictation_testpad", "window": window?.windowNumber ?? -1, "key": window?.isKeyWindow ?? false,
                      "front": NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier])
            }
        }
    }
}
