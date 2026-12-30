// The dictation key beyond Fn and ⌥ (BlurtCore/DictationTrigger.swift, Hotkeys.swift, DictationCancelKey.swift): right ⌘,
// right ⌃, a combination or an F-key, the cancel key, what is stored, and who else has the same keys.
import AppKit
import Carbon.HIToolbox
import XCTest
@testable import BlurtCore

final class DictationKeyChoiceTests: XCTestCase {
    private typealias Key = DictationTrigger.Key
    private func combo(_ s: String) -> KeyCombo { KeyCombo.parse(s)! }
    private var ctrlSpace: Key { .combo(combo("ctrl+Space")) }

    private func run(_ script: String, key: Key, mode: DictationTrigger.Mode = .auto,
                     tap: DictationTrigger.ModifierTap = .double) -> [DictationTrigger.Output] {
        var t = DictationTrigger(key: key, mode: mode)
        t.modifierTapShift = tap
        t.modifierTapCommand = tap
        return t.run(script)
    }

    /// Every kind of key, and how a script says its press.
    private var kinds: [(key: Key, name: String)] {
        [(.fn, "fn"), (.rightOption, "ropt"), (.eitherOption, "lopt"), (.rightCommand, "rcmd"), (.rightControl, "rctrl"),
         (ctrlSpace, "hot"), (.combo(combo("F5")), "hot"), (.combo(combo("opt+shift+D")), "hot")]
    }

    // MARK: what is stored

    func testStoredKeys() {
        for k in Key.modifiers { XCTAssertEqual(Key(rawValue: k.rawValue), k) }
        XCTAssertEqual(Key.modifiers.map(\.rawValue), ["fn", "right_option", "either_option", "right_command", "right_control"])
        XCTAssertEqual(Key(rawValue: "ctrl+Space"), ctrlSpace)
        XCTAssertEqual(Key(rawValue: "⌥⇧D")?.rawValue, "opt+shift+D")
        XCTAssertEqual(Key(rawValue: "F5")?.combo?.label, "F5")
        // not a key: the app falls back to Fn
        for bad in ["", "off", "D", "shift+D", "caps_lock", "esc", "ctrl+Esc"] { XCTAssertNil(Key(rawValue: bad), bad) }
    }

    func testStoredCancelKeys() {
        typealias C = DictationCancelKey
        // as 1.3 and before stored them
        XCTAssertEqual(C(rawValue: "esc"), .esc)
        XCTAssertEqual(C(rawValue: "ctrl_esc"), .controlEsc)
        XCTAssertEqual(C(rawValue: "shift_esc"), .shiftEsc)
        XCTAssertEqual(C.presets.map(\.label), ["Esc", "⌃Esc", "⇧Esc"])
        for s in ["esc", "ctrl_esc", "shift_esc", "ctrl+.", "F6", "opt+Esc"] { XCTAssertEqual(C(rawValue: s)?.rawValue, s) }
        // recorded ⌃Esc is the preset, not a second one
        XCTAssertEqual(C(combo: combo("ctrl+Esc")), .controlEsc)
        XCTAssertEqual(C(combo: combo("shift+Esc")).rawValue, "shift_esc")
        XCTAssertNil(C(rawValue: "cmd+C"))
        XCTAssertNil(C(rawValue: "x"))
    }

    func testCancelKeyMatches() {
        let esc = kVK_Escape
        XCTAssertTrue(DictationCancelKey.esc.matches(code: esc, flags: []))
        XCTAssertTrue(DictationCancelKey.esc.matches(code: esc, flags: .control))       // as before
        XCTAssertFalse(DictationCancelKey.controlEsc.matches(code: esc, flags: []))
        XCTAssertTrue(DictationCancelKey.controlEsc.matches(code: esc, flags: .control))
        XCTAssertFalse(DictationCancelKey.shiftEsc.matches(code: esc, flags: .control))
        let dot = DictationCancelKey(rawValue: "ctrl+.")!
        XCTAssertTrue(dot.matches(code: kVK_ANSI_Period, flags: .control))
        XCTAssertFalse(dot.matches(code: kVK_ANSI_Period, flags: []))
        XCTAssertFalse(dot.matches(code: kVK_ANSI_Period, flags: [.control, .shift]))
        XCTAssertFalse(dot.matches(code: esc, flags: []))
        XCTAssertTrue(DictationCancelKey(rawValue: "F6")!.matches(code: kVK_F6, flags: .function))
    }

    // MARK: tap, hold, double tap: the same for every key

    func testEveryKeyTapsHoldsAndSends() {
        for (key, k) in kinds {
            XCTAssertEqual(run("\(k)-down@0 \(k)-up@120 \(k)-down@3000 \(k)-up@3100", key: key), [.arm, .start, .stop], "\(key) tap")
            XCTAssertEqual(run("\(k)-down@0 tick@510 \(k)-up@2000", key: key), [.arm, .start, .stop], "\(key) hold")
            XCTAssertEqual(run("\(k)-down@0 \(k)-up@120 \(k)-down@400 \(k)-up@500", key: key), [.arm, .start, .cancel, .send], "\(key) double")
            XCTAssertEqual(run("\(k)-down@0 \(k)-up@120 \(k)-down@3000 \(k)-up@3100 \(k)-down@3400 \(k)-up@3500", key: key),
                           [.arm, .start, .stop, .send], "\(key) stop, then send")
            XCTAssertEqual(run("\(k)-down@0 \(k)-up@120 esc@900", key: key), [.arm, .start, .cancel], "\(key) cancel")
            XCTAssertEqual(run("\(k)-down@0 tick@260 \(k)-up@900", key: key, mode: .hold), [.arm, .start, .stop], "\(key) hold mode")
            XCTAssertEqual(run("\(k)-down@0 \(k)-up@120 \(k)-down@900 \(k)-up@990", key: key, mode: .tap), [.arm, .start, .stop], "\(key) tap mode")
        }
    }

    func testThePhonesPressIsEveryKeysPress() {
        for (key, _) in kinds {
            var t = DictationTrigger(key: key)
            XCTAssertEqual(t.handle(key.event(down: true, time: 1)), [.arm], "\(key)")
            XCTAssertEqual(t.handle(key.event(down: false, time: 1.1)), [.start], "\(key)")
            XCTAssertEqual(t.handle(key.event(down: true, time: 3)), [], "\(key)")
            XCTAssertEqual(t.handle(key.event(down: false, time: 3.1)), [.stop], "\(key)")
        }
    }

    // MARK: right ⌘ / right ⌃

    func testRightCommandAsAShortcutNeverStarts() {
        XCTAssertEqual(run("rcmd-down@0 key:8@60 rcmd-up@120", key: .rightCommand), [.arm])                       // ⌘C
        XCTAssertEqual(run("rcmd-down@0 shift-down@30 key:6@60 shift-up@80 rcmd-up@100", key: .rightCommand), [.arm]) // ⇧⌘Z
        XCTAssertEqual(run("rcmd-down@0 click@50 rcmd-up@100", key: .rightCommand), [.arm])                        // ⌘-click
        XCTAssertEqual(run("ctrl-down@0 rcmd-down@20 rcmd-up@90 ctrl-up@120", key: .rightCommand), [])
        XCTAssertEqual(run("cmd-down@0 rcmd-down@20 rcmd-up@90 cmd-up@120", key: .rightCommand), [])               // both ⌘
        XCTAssertEqual(run("cmd-down@0 cmd-up@90", key: .rightCommand), [])                                        // the left one
        XCTAssertEqual(run("rctrl-down@0 key:8@60 rctrl-up@120", key: .rightControl), [.arm])                      // ⌃C
        XCTAssertEqual(run("ctrl-down@0 ctrl-up@90", key: .rightControl), [])
    }

    func testRightCommandShortcutNeverLeavesATakeRunning() {
        // ⌘ held long enough to be push-to-talk, then Tab: what it started is cancelled, and its release does nothing
        XCTAssertEqual(run("rcmd-down@0 tick@510 key:48@700 rcmd-up@900", key: .rightCommand), [.arm, .start, .cancel])
        // C comes before the tick was delivered
        XCTAssertEqual(run("rcmd-down@0 key:8@600 rcmd-up@700", key: .rightCommand), [.arm, .start, .cancel])
        // a shortcut while a take listens doesn't stop it, as with Fn
        XCTAssertEqual(run("rcmd-down@0 rcmd-up@100 rcmd-down@2000 key:8@2050 rcmd-up@2100", key: .rightCommand), [.arm, .start])
        XCTAssertEqual(run("fn-down@0 fn-up@100 fn-down@2000 key:123@2050 fn-up@2100", key: .fn), [.arm, .start])
    }

    func testOnlyTheLeftCommandTranslatesWithRightCommandAsTheKey() {
        let start = "rcmd-down@0 rcmd-up@100 "
        XCTAssertEqual(run(start + "cmd-down@2000 cmd-up@2080 cmd-down@2200 cmd-up@2280", key: .rightCommand), [.arm, .start, .translate])
        // the key's own double tap is stop and send
        XCTAssertEqual(run(start + "rcmd-down@2000 rcmd-up@2080 rcmd-down@2200 rcmd-up@2280", key: .rightCommand), [.arm, .start, .stop, .send])
        // single taps too
        XCTAssertEqual(run(start + "rcmd-down@2000 rcmd-up@2080", key: .rightCommand, tap: .single), [.arm, .start, .stop])
        XCTAssertEqual(run(start + "cmd-down@2000 cmd-up@2080", key: .rightCommand, tap: .single), [.arm, .start, .translate])
        // push-to-talk: right ⌘ held down all the while
        XCTAssertEqual(run("rcmd-down@0 tick@510 cmd-down@900 cmd-up@980 cmd-down@1100 cmd-up@1180 rcmd-up@3000", key: .rightCommand),
                       [.arm, .start, .translate, .stop])
        // another key: either ⌘, as before
        XCTAssertEqual(run("fn-down@0 fn-up@100 rcmd-down@2000 rcmd-up@2080 rcmd-down@2200 rcmd-up@2280", key: .fn), [.arm, .start, .translate])
        XCTAssertEqual(run(start + "shift-down@2000 shift-up@2080 shift-down@2200 shift-up@2280", key: .rightCommand), [.arm, .start, .style])
    }

    func testAPostedRightCommandCounts() {
        // a remote-control app's event: the device-independent bit only
        var t = DictationTrigger(key: .rightCommand)
        XCTAssertEqual(t.handle(.flags(keyCode: 54, flags: 0x10_0000, time: 1)), [.arm])
        XCTAssertEqual(t.handle(.flags(keyCode: 54, flags: 0, time: 1.1)), [.start])
    }

    // MARK: combinations

    func testACombinationsModifiersArePartOfThePress() {
        // ⌃ goes down first and comes up last, or first; a double tap with ⌃ let go in between is still one
        XCTAssertEqual(run("ctrl-down@0 hot-down@40 hot-up@120 ctrl-up@160", key: ctrlSpace), [.arm, .start])
        XCTAssertEqual(run("ctrl-down@0 hot-down@40 ctrl-up@90 hot-up@120", key: ctrlSpace), [.arm, .start])
        XCTAssertEqual(run("ctrl-down@0 hot-down@40 hot-up@120 ctrl-up@160 ctrl-down@300 hot-down@340 hot-up@420 ctrl-up@460", key: ctrlSpace),
                       [.arm, .start, .cancel, .send])
        // push-to-talk goes on until the key comes up, whatever happens to ⌃
        XCTAssertEqual(run("ctrl-down@0 hot-down@40 tick@550 ctrl-up@900 ctrl-down@1000 hot-up@2000 ctrl-up@2100", key: ctrlSpace), [.arm, .start, .stop])
        // the key held down repeats (a tap sees the keyDowns): the same press
        XCTAssertEqual(run("hot-down@0 key:49@100 key:49@200 tick@550 key:49@700 hot-up@2000", key: ctrlSpace), [.arm, .start, .stop])
        // Fn held to type F5
        XCTAssertEqual(run("fn-down@0 hot-down@40 hot-up@120 fn-up@160 fn-down@300 hot-down@340 hot-up@420 fn-up@460", key: .combo(combo("F5"))),
                       [.arm, .start, .cancel, .send])
    }

    func testAnotherKeyJoiningACombination() {
        XCTAssertEqual(run("hot-down@0 key:8@60 hot-up@120", key: ctrlSpace), [.arm])
        XCTAssertEqual(run("hot-down@0 tick@510 key:8@700 hot-up@900", key: ctrlSpace), [.arm, .start, .cancel])
        // the first tap, a key, the second tap: not a double tap
        XCTAssertEqual(run("hot-down@0 hot-up@100 key:8@200 hot-down@300 hot-up@400", key: ctrlSpace), [.arm, .start, .stop])
    }

    func testTogglesWithACombinationThatHasTheSameModifier() {
        let key = Key.combo(combo("opt+shift+D"))
        let press = { (t: Int) in "shift-down@\(t) lopt-down@\(t + 10) hot-down@\(t + 40) hot-up@\(t + 120) lopt-up@\(t + 140) shift-up@\(t + 150) " }
        // its own ⇧ never asks for Structured, in either setting
        for tap in DictationTrigger.ModifierTap.allCases {
            XCTAssertEqual(run(press(0) + press(3000), key: key, tap: tap), [.arm, .start, .stop], "\(tap)")
            XCTAssertEqual(run(press(0) + press(250), key: key, tap: tap), [.arm, .start, .cancel, .send], "\(tap)")
        }
        // ⇧ alone, twice, between the presses: Structured as ever; ⌘ too
        XCTAssertEqual(run(press(0) + "shift-down@2000 shift-up@2080 shift-down@2200 shift-up@2280", key: key), [.arm, .start, .style])
        XCTAssertEqual(run(press(0) + "cmd-down@2000 cmd-up@2080 cmd-down@2200 cmd-up@2280", key: key), [.arm, .start, .translate])
        // held for push-to-talk, its ⇧ wobbling is not a double tap
        XCTAssertEqual(run("shift-down@0 lopt-down@10 hot-down@40 tick@550 shift-up@700 shift-down@800 shift-up@900 shift-down@1000 hot-up@2000", key: key),
                       [.arm, .start, .stop])
    }

    func testChangingTheKeyForgetsAPress() {
        var t = DictationTrigger(key: ctrlSpace)
        XCTAssertEqual(t.run("hot-down@0"), [.arm])
        t.key = .rightCommand                           // the hot key is gone: its release never comes
        XCTAssertFalse(t.armedDown)
        XCTAssertEqual(t.run("rcmd-down@1000 rcmd-up@1100"), [.arm, .start])
    }

    // MARK: conflicts

    func testWhoHasTheKeys() {
        let map: [HotkeyCenter.Action: KeyCombo] = [.snap: combo("opt+A"), .voice: combo("opt+V")]
        func owner(_ c: String, _ s: HotkeyCenter.Slot, disabled: Set<HotkeyCenter.Action> = []) -> HotkeyCenter.Slot? {
            HotkeyCenter.owner(of: combo(c), in: map, dictation: combo("ctrl+Space"), cancel: combo("F6"), except: s, disabled: disabled)
        }
        XCTAssertEqual(owner("opt+V", .dictationKey), .action(.voice))
        XCTAssertEqual(owner("opt+V", .cancelKey), .action(.voice))
        XCTAssertNil(owner("opt+V", .dictationKey, disabled: [.voice]))
        XCTAssertEqual(owner("ctrl+Space", .action(.snap)), .dictationKey)
        XCTAssertEqual(owner("ctrl+Space", .cancelKey), .dictationKey)
        XCTAssertEqual(owner("F6", .dictationKey), .cancelKey)
        XCTAssertEqual(owner("F6", .action(.voice)), .cancelKey)
        XCTAssertNil(owner("ctrl+Space", .dictationKey))        // its own
        XCTAssertNil(owner("F6", .cancelKey))
        XCTAssertNil(owner("F7", .dictationKey))
    }

    func testSlotIDs() {
        for s in [HotkeyCenter.Slot.dictationKey, .cancelKey, .action(.voice), .action(.toggleRecord)] { XCTAssertEqual(HotkeyCenter.Slot(id: s.id), s) }
        XCTAssertNil(HotkeyCenter.Slot(id: "nothing"))
    }

    func testReservedAndEscapeCombinations() {
        XCTAssertNotNil(combo("cmd+D").reserved)                // refused by the recorder, never registered
        XCTAssertNil(combo("F5").reserved)
        XCTAssertNil(combo("ctrl+Space").reserved)
        XCTAssertNotNil(combo("opt+cmd+Esc").reserved)          // Force Quit
        XCTAssertNil(combo("opt+Esc").reserved)
        XCTAssertFalse(KeyCombo(mods: 0, code: kVK_Escape)!.isAcceptable)
    }

    func testAnotherBlurtsDictationCombinationIsAKeyItHolds() {
        typealias R = HotkeyCenter.Registration
        XCTAssertEqual(R(json: ["pid": 7, "hotkeys": ["opt+A"], "dictation": "ctrl+Space"])?.keys, [combo("opt+A"), combo("ctrl+Space")])
        XCTAssertEqual(R(json: ["pid": 7, "hotkeys": ["opt+A"], "dictation": "right_command"])?.keys, [combo("opt+A")])
        let other = R(pid: 100, started: 10, dictation: "ctrl+Space"), me = R(pid: 200, started: 50)
        XCTAssertEqual(HotkeyCenter.dictationOwner("ctrl+Space", me: me, others: [other]), 100)
    }

    func testOwnKeyDown() {
        // what a tap sees of the hot key's own press: the key with the combination's modifiers (and Fn with an F-key)
        XCTAssertTrue(combo("ctrl+Space").matches(code: kVK_Space, flags: 0x4_0001))
        XCTAssertFalse(combo("ctrl+Space").matches(code: kVK_Space, flags: 0))
        XCTAssertTrue(combo("F5").matches(code: kVK_F5, flags: 0x80_0000))
        XCTAssertFalse(combo("opt+shift+D").matches(code: kVK_ANSI_D, flags: 0x2_0000))
    }

    /// Carbon's pressed and released events reach the trigger as the key going down and up (the event made here and
    /// handed to this process's own handler: nothing is registered or posted).
    func testTheHotKeysEventsAreThePress() {
        let c = HotkeyCenter.shared, was = c.onDictationKey
        defer { c.onDictationKey = was }
        c.installHandler()
        let key = ctrlSpace
        var t = DictationTrigger(key: key), outs: [DictationTrigger.Output] = []
        c.onDictationKey = { down, time in outs += t.handle(key.event(down: down, time: time)) }
        func send(_ kind: Int, at time: Double) {
            var e: EventRef?
            XCTAssertEqual(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), time, EventAttributes(kEventAttributeNone), &e), noErr)
            var id = EventHotKeyID(signature: OSType(0x626C7274), id: HotkeyCenter.dictationID)
            SetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
            XCTAssertEqual(SendEventToEventTarget(e, GetApplicationEventTarget()), noErr)
            ReleaseEvent(e)
        }
        send(kEventHotKeyPressed, at: 10)
        send(kEventHotKeyReleased, at: 10.1)
        XCTAssertEqual(outs, [.arm, .start])
        send(kEventHotKeyPressed, at: 13)
        send(kEventHotKeyReleased, at: 13.1)
        XCTAssertEqual(outs, [.arm, .start, .stop])
    }
}
