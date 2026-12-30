// Each app's style: which apps Settings lists, in what order, and what changing one stores
// (BlurtCore/DictationStyleApps.swift).
import XCTest
@testable import BlurtCore

final class DictationStyleAppsTests: XCTestCase {
    func entry(_ bundle: String?, _ app: String? = nil, text: String = "hi") -> DictationEntry {
        DictationEntry(id: UUID().uuidString, time: Date(), app: app, bundle: bundle, duration: 1, raw: text, polished: nil,
                       text: text, model: nil, fellBack: false, reason: nil, insert: "pasted")
    }

    func testMostUsedFirst() {
        let es = [entry("mail", "Mail"), entry("notes"), entry("slack", "Slack"), entry("notes", "Notes"), entry("slack", "Slack (old)"),
                  entry("notes", "Notes"), entry(nil, "Someone"), entry("", "Nobody"), entry("term", "Terminal", text: "")]
        let r = DictationStyleApps.ranked(es)
        XCTAssertEqual(r.map(\.bundle), ["notes", "slack", "mail"])
        XCTAssertEqual(r.map(\.takes), [3, 2, 1])
        XCTAssertEqual(r.map(\.name), ["Notes", "Slack", "Mail"], "the newest name there is")
        XCTAssertEqual(DictationStyleApps.ranked(es) { $0 != "notes" }.map(\.bundle), ["slack", "mail"])
        // as often: the one used last first
        XCTAssertEqual(DictationStyleApps.ranked([entry("b"), entry("a"), entry("c")]).map(\.bundle), ["b", "a", "c"])
        XCTAssertEqual(DictationStyleApps.ranked([]), [])
    }

    /// tests/fixtures/dictation_style_apps.json: the desktop app's too
    func testTheSharedCases() throws {
        func config(_ o: Any?) -> DictationStyleConfig { DictationStyleConfig(json: o as? [String: Any]) }
        for c in try SharedCases.rows("dictation_style_apps", "rows") {
            let r = DictationStyleApps.rows(used: c["used"] as! [String], config: config(c["styles"]), kept: Set(c["kept"] as? [String] ?? []),
                                            added: c["added"] as? [String] ?? [])
            XCTAssertEqual(r, .init(shown: c["shown"] as! [String], more: c["more"] as! [String]), c["case"] as! String)
        }
        for c in try SharedCases.rows("dictation_style_apps", "effective") {
            XCTAssertEqual(DictationStyleApps.effective(config(c["styles"]), polishOff: c["polish"] as? String == "off"), config(c["want"]), c["case"] as! String)
        }
        for c in try SharedCases.rows("dictation_style_apps", "set") {
            let r = DictationStyleApps.set((c["style"] as? String).flatMap(DictationStyle.init), for: c["app"] as! String, in: config(c["styles"]),
                                           polishOff: c["polish"] as? String == "off")
            XCTAssertEqual(r.config, config(c["want"]), c["case"] as! String)
            XCTAssertEqual(r.polish, c["want_polish"] as? String, c["case"] as! String)
        }
        for c in try SharedCases.rows("dictation_style_apps", "choose") {
            let r = DictationStyleChoice.apply(DictationStyle(rawValue: c["style"] as! String)!, to: config(c["styles"]))
            XCTAssertEqual(r.config, config(c["want"]), c["case"] as! String)
            XCTAssertEqual(r.polish, c["want_polish"] as? String, c["case"] as! String)
        }
    }

    func testWhatAnAppFollows() {
        var c = DictationStyleConfig()
        XCTAssertEqual(DictationStyleApps.inherited("com.apple.Notes", c), DictationStyleConfig.smartDefault)
        c.fallback = .structured
        XCTAssertEqual(DictationStyleApps.inherited("com.apple.Notes", c), .structured)
        c.categories[.notes] = .auto
        c.apps["com.apple.Notes"] = .verbatim
        XCTAssertEqual(DictationStyleApps.inherited("com.apple.Notes", c), .auto, "its category's, not its own")
    }

    /// Verbatim turns polish off altogether; an app with a style that polishes has it on for itself.
    func testAnAppThatPolishesUnderVerbatim() {
        let v = DictationStyleChoice.apply(.verbatim, to: DictationStyleConfig())
        XCTAssertEqual(v.polish, "off")
        var r = DictationStyleApps.set(.structured, for: "com.apple.Notes", in: v.config, polishOff: true)
        XCTAssertNil(r.polish)
        XCTAssertEqual(DictationStyleRouter.decide(config: r.config, bundle: "com.apple.Notes").style, .structured)
        XCTAssertEqual(DictationStyleRouter.decide(config: r.config, bundle: "com.apple.mail").style, .verbatim)
        XCTAssertEqual(DictationStyleChoice.current(polishOff: false, config: r.config), .verbatim, "the default is still Verbatim")
        // the last one back to the default: polish off again
        r = DictationStyleApps.set(nil, for: "com.apple.Notes", in: r.config, polishOff: false)
        XCTAssertEqual(r.polish, "off")
        // Verbatim as the default leaves an app its own style
        var c = DictationStyleConfig()
        c.apps["com.apple.Notes"] = .structured
        let w = DictationStyleChoice.apply(.verbatim, to: c)
        XCTAssertNil(w.polish)
        XCTAssertEqual(DictationStyleRouter.decide(config: w.config, bundle: "com.apple.Notes").style, .structured)
    }
}
