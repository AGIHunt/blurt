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

    func testTheTopFewThenMore() {
        let used = ["a", "b", "c", "d", "e", "f", "g", "h", "i"]
        var c = DictationStyleConfig()
        XCTAssertEqual(DictationStyleApps.rows(used: used, config: c), .init(shown: ["a", "b", "c", "d", "e"], more: ["f", "g", "h", "i"]))
        // an app with its own style always shows: a used one in its place, one never used after them
        c.apps = ["g": .structured, "zed": .verbatim, "alpha": .light]
        XCTAssertEqual(DictationStyleApps.rows(used: used, config: c),
                       .init(shown: ["a", "b", "c", "d", "e", "g", "alpha", "zed"], more: ["f", "h", "i"]))
        // back to the default on this visit, or just added: the row stays
        c.apps = [:]
        XCTAssertEqual(DictationStyleApps.rows(used: used, config: c, kept: ["g", "zed"], added: ["new", "f"]),
                       .init(shown: ["a", "b", "c", "d", "e", "f", "g", "zed", "new"], more: ["h", "i"]))
        // one left over isn't worth a click
        XCTAssertEqual(DictationStyleApps.rows(used: Array(used.prefix(6)), config: c), .init(shown: Array(used.prefix(6)), more: []))
        XCTAssertEqual(DictationStyleApps.rows(used: [], config: c), .init(shown: [], more: []))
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

    func testSettingAnAppsStyle() {
        var c = DictationStyleConfig()
        c.apps = ["notes": .structured, "mail": .auto]
        c.learned = ["notes", "mail"]
        var r = DictationStyleApps.set(.light, for: "notes", in: c, polishOff: false)
        XCTAssertEqual(r.config.apps, ["notes": .light, "mail": .auto])
        XCTAssertEqual(r.config.learned, ["mail"], "the user's own choice now")
        XCTAssertNil(r.polish)
        r = DictationStyleApps.set(nil, for: "mail", in: r.config, polishOff: false)
        XCTAssertEqual(r.config.apps, ["notes": .light])
        XCTAssertNil(r.polish)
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

    /// Styles stored while polish is off do nothing: the list says so, and one app's choice doesn't wake the others.
    func testStylesNotInEffect() {
        var c = DictationStyleConfig()
        c.fallback = .verbatim
        c.apps = ["slack": .structured, "term": .verbatim]
        c.categories[.chat] = .auto
        let e = DictationStyleApps.effective(c, polishOff: true)
        XCTAssertEqual(e.apps, ["term": .verbatim])
        XCTAssertEqual(e.categories, [:])
        XCTAssertEqual(DictationStyleApps.effective(c, polishOff: false), c)
        let r = DictationStyleApps.set(.light, for: "notes", in: c, polishOff: true)
        XCTAssertNil(r.polish)
        XCTAssertEqual(r.config.apps, ["notes": .light, "term": .verbatim])
        // nothing turned on: what is stored stays stored
        let s = DictationStyleApps.set(.verbatim, for: "notes", in: c, polishOff: true)
        XCTAssertEqual(s.polish, "off")
        XCTAssertEqual(s.config.apps["slack"], .structured)
    }
}
