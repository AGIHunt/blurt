// Voice edit on the phone (docs/design/voice-edit.md §The phone): which take is an edit, what came of it and how long it's said, what goes over the wire, and
// where the key and the card are.
import BlurtRemoteKit
import XCTest
@testable import BlurtRemote

final class EditTakeTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    /// A tap, and the computer listens.
    private func listening() -> EditTake {
        var e = EditTake()
        e.pressed(true, at: t0)
        e.pressed(false, at: at(0.1))
        e.phase(.listening, at: at(0.3))
        return e
    }

    func testATapStartsAndTheAnswerEndsIt() {
        var e = listening()
        XCTAssertEqual(e.step, .listening)
        XCTAssertTrue(e.canPress(.listening), "the same key finishes it")
        e.pressed(true, at: at(2)); e.pressed(false, at: at(2.1))
        e.phase(.transcribing, at: at(2.2))
        XCTAssertEqual(e.step, .working)
        XCTAssertFalse(e.canPress(.transcribing))
        e.phase(.polishing, at: at(2.5))
        XCTAssertEqual(e.step, .working)
        e.phase(.idle, at: at(3))
        XCTAssertEqual(e.step, .idle)
        e.edited(.applied, changes: 3, text: nil, at: t0)
        XCTAssertEqual(e.said, .applied(3))
        XCTAssertTrue(e.canPress(.idle))
        // one change can say what it was, on one line
        e.edited(.applied, changes: 1, text: "at three\n → at four ", at: at(4))
        XCTAssertEqual(e.said, .applied(1, change: "at three  → at four"))
        XCTAssertEqual(e.said?.seconds, 8)
        e.edited(.applied, changes: 2, text: "", at: at(5))
        XCTAssertEqual(e.said, .applied(2))
        // the answer first, the phase after, comes to the same
        var b = listening()
        b.phase(.polishing, at: at(1))
        b.edited(.applied, changes: 3, text: nil, at: t0)
        b.phase(.idle, at: at(1.1))
        XCTAssertEqual(b.step, .idle)
        XCTAssertEqual(b.said, .applied(3))
    }

    func testOnlyATakeThisKeyAskedForIsAnEdit() {
        var e = EditTake()
        e.phase(.listening, at: t0)
        XCTAssertEqual(e.step, .idle, "a dictation, from the talk key or the computer")
        XCTAssertFalse(e.canPress(.listening))
        e.phase(.idle, at: t0)
        // asked, never answered, and later somebody dictates at the computer
        e.pressed(true, at: t0); e.pressed(false, at: at(0.1))
        e.phase(.listening, at: at(6))
        XCTAssertEqual(e.step, .idle)
        // held down all that time it's still this one
        var h = EditTake()
        h.pressed(true, at: t0)
        h.phase(.listening, at: at(9))
        XCTAssertEqual(h.step, .listening)
        // the talk key pressed after it: the take is its
        var k = EditTake()
        k.pressed(true, at: t0); k.pressed(false, at: at(0.1)); k.talkPressed()
        k.phase(.listening, at: at(0.5))
        XCTAssertEqual(k.step, .idle)
    }

    func testADictationWhileAnEditIsMadeLeavesItBeingMade() {
        var e = listening()
        e.phase(.polishing, at: at(1))
        e.phase(.listening, at: at(2))
        XCTAssertEqual(e.step, .working)
        e.edited(.applied, changes: 1, text: nil, at: t0)
        XCTAssertEqual(e.step, .idle)
    }

    func testThePreviewWaitsForAnAnswerOrAnotherTake() {
        var e = listening()
        e.phase(.polishing, at: at(1)); e.phase(.idle, at: at(2))
        e.edited(.preview, changes: 1, text: "Shorter.", at: t0)
        XCTAssertEqual(e.said, .preview("Shorter."))
        XCTAssertNil(e.said?.seconds, "it doesn't go by itself")
        e.typed("late words", at: at(30))
        e.phase(.idle, at: at(60))
        XCTAssertEqual(e.said, .preview("Shorter."))
        var d = e
        d.phase(.listening, at: at(70))
        XCTAssertNil(d.said, "any take that starts")
        var a = e
        a.sent(.editApply)
        XCTAssertNil(a.said)
        a.phase(.polishing, at: at(71))
        XCTAssertEqual(a.step, .working, "it's being written")
        a.phase(.idle, at: at(72)); a.edited(.applied, changes: 1, text: nil, at: t0)
        XCTAssertEqual(a.said, .applied(1))
        e.lost()
        XCTAssertNil(e.said, "within the session")
    }

    func testNothingIsNewsOnlyWhenItWasntAskedFor() {
        var e = listening()
        e.phase(.polishing, at: at(1)); e.phase(.idle, at: at(2)); e.edited(.nothing, changes: 0, text: nil, at: t0)
        XCTAssertEqual(e.said, .nothing)
        var c = listening()
        c.sent(.dictationCancel); c.phase(.idle, at: at(1)); c.edited(.nothing, changes: 0, text: nil, at: t0)
        XCTAssertNil(c.said, "Cancel here")
        var d = listening()
        d.phase(.idle, at: at(1)); d.edited(.preview, changes: 1, text: "x", at: t0)
        var there = d
        d.sent(.editDiscard); d.edited(.nothing, changes: 0, text: nil, at: t0)
        XCTAssertNil(d.said, "Discard here")
        there.edited(.nothing, changes: 0, text: nil, at: t0)
        XCTAssertNil(there.said, "and at the computer")
    }

    func testAFailureIsExplainedOnce() {
        var e = listening()
        e.phase(.idle, at: at(1))
        XCTAssertTrue(e.notice("Couldn’t find the text to change.", at: at(1)), "a line, not an alert to dismiss")
        e.edited(.failed, changes: 0, text: nil, at: t0)
        XCTAssertEqual(e.said, .failed("Couldn’t find the text to change."))
        XCTAssertFalse(e.notice("Something else", at: at(1.5)), "the edit is over: that's shown as ever")
        e.pressed(true, at: at(2)); e.pressed(false, at: at(2.1)); e.edited(.failed, changes: 0, text: nil, at: t0)
        XCTAssertEqual(e.said, .failed(nil), "with no notice the phone says it")
        XCTAssertFalse(e.waiting)
        // refused before it listened, and an undo that can't be
        e.pressed(true, at: at(3)); e.pressed(false, at: at(3.1))
        XCTAssertTrue(e.notice("Needs a cloud service", at: at(3.2))); e.edited(.failed, changes: 0, text: nil, at: t0)
        XCTAssertEqual(e.said, .failed("Needs a cloud service"))
        e.edited(.applied, changes: 1, text: nil, at: t0); e.sent(.editUndo)
        XCTAssertTrue(e.notice("The text has changed", at: at(9))); e.edited(.failed, changes: 0, text: nil, at: t0)
        XCTAssertEqual(e.said, .failed("The text has changed"))
        // nothing to do with an edit
        var d = EditTake()
        d.phase(.listening, at: at(20)); d.phase(.idle, at: at(21))
        XCTAssertFalse(d.notice("The microphone went", at: at(21)))
    }

    /// Undo, then straight on to the next edit: the answer to the first doesn't end the second.
    func testAnUndosAnswerLeavesTheNextTakeAlone() {
        var e = EditTake()
        e.edited(.applied, changes: 2, text: nil, at: t0)
        e.sent(.editUndo)
        e.pressed(true, at: t0); e.pressed(false, at: at(0.1))
        e.edited(.undone, changes: 0, text: nil, at: t0)
        XCTAssertTrue(e.waiting)
        XCTAssertNil(e.said)
        e.phase(.listening, at: at(0.4))
        XCTAssertEqual(e.step, .listening)
        // an undo that failed: its reason isn't the next take's, whose own failure is still said
        var f = EditTake()
        f.edited(.applied, changes: 2, text: nil, at: t0); f.sent(.editUndo)
        f.pressed(true, at: t0); f.pressed(false, at: at(0.1))
        XCTAssertTrue(f.notice("The text has changed", at: at(0.2))); f.edited(.failed, changes: 0, text: nil, at: t0)
        XCTAssertTrue(f.waiting)
        f.phase(.listening, at: at(0.4))
        XCTAssertNil(f.said)
        f.phase(.polishing, at: at(1)); f.phase(.idle, at: at(2)); f.edited(.failed, changes: 0, text: nil, at: t0)
        XCTAssertEqual(f.said, .failed(nil))
        var u = EditTake()
        u.edited(.applied, changes: 2, text: nil, at: t0); u.sent(.editUndo); u.edited(.undone, changes: 0, text: nil, at: t0)
        XCTAssertEqual(u.said, .undone)
    }

    func testADropAndComingBack() {
        var e = listening()
        e.lost()
        XCTAssertEqual(e.step, .idle)
        e.phase(.listening, at: at(30))
        XCTAssertEqual(e.step, .listening, "the computer still listens to it")
        var gone = listening()
        gone.lost()
        gone.phase(.idle, at: at(30)); gone.phase(.listening, at: at(40))
        XCTAssertEqual(gone.step, .idle, "that one ended meanwhile")
    }

    /// The words go, the button doesn't: not while one gets to the place to change, only when there's nothing there to change any more.
    func testTheButtonOutlivesTheWords() {
        var e = EditTake()
        XCTAssertFalse(e.alone)
        e.front("chat"); e.typed("Hello", at: t0)
        XCTAssertFalse(e.alone, "beside its words first")
        e.over()
        XCTAssertTrue(e.alone)
        e.front("chat")
        XCTAssertTrue(e.alone, "the same app again")
        e.goes(at: at(29)); XCTAssertTrue(e.alone)
        var late = e
        late.goes(at: at(30)); XCTAssertFalse(late.alone)
        var sent = e
        sent.left(); XCTAssertFalse(sent.alone, "↩")
        var away = e
        away.front("mail"); XCTAssertFalse(away.alone)
        var another = e
        another.phase(.listening, at: at(20)); another.phase(.idle, at: at(21)); XCTAssertFalse(another.alone, "a dictation started")
        var gone = e
        gone.lost(); XCTAssertFalse(gone.alone)
        gone.front("mail"); gone.typed("Hi", at: t0); gone.over(); XCTAssertTrue(gone.alone, "the first app a session tells of is no change")
        // the words still there go with it
        var said = EditTake()
        said.typed("Hello", at: t0); said.left()
        XCTAssertNil(said.said)
    }

    /// Three fixes in a row: after each the button is there again, with half a minute of its own.
    func testTheButtonComesBackAfterEveryEdit() {
        for o in [RemoteEditOutcome.applied, .undone, .copied, .nothing, .failed] {
            var e = listening()
            XCTAssertFalse(e.alone, "it says Done")
            e.phase(.polishing, at: at(1)); XCTAssertFalse(e.alone)
            e.phase(.idle, at: at(2)); e.edited(o, changes: 1, text: nil, at: at(100))
            XCTAssertNotNil(e.said); XCTAssertFalse(e.alone)
            e.over(); e.goes(at: at(129))
            XCTAssertTrue(e.alone, "\(o), also when it began with the deck's key")
        }
        var c = listening()
        c.sent(.dictationCancel); c.phase(.idle, at: at(1)); c.edited(.nothing, changes: 0, text: nil, at: at(1))
        XCTAssertTrue(c.alone, "Cancel: straight back to it")
        var p = listening()
        p.phase(.idle, at: at(1)); p.edited(.preview, changes: 1, text: "x", at: at(1))
        p.left(); p.front("mail"); p.front("chat")
        XCTAssertEqual(p.said, .preview("x"), "the computer ends that one")
        p.sent(.editDiscard); p.edited(.nothing, changes: 0, text: nil, at: at(5))
        XCTAssertTrue(p.alone)
    }

    func testReturnSendsAndANewLineDoesnt() {
        func key(_ m: RemoteModifiers, down: Bool? = nil) -> ToMac { .key(RemoteChord(m, "Return"), down: down) }
        XCTAssertTrue(EditTake.sends(key([]), held: []))
        XCTAssertTrue(EditTake.sends(key(.command), held: []))
        XCTAssertTrue(EditTake.sends(key([], down: true), held: .control))
        XCTAssertFalse(EditTake.sends(key([], down: false), held: []), "told of going down already")
        XCTAssertFalse(EditTake.sends(key(.shift), held: []))
        XCTAssertFalse(EditTake.sends(key([]), held: .shift))
        XCTAssertFalse(EditTake.sends(key([]), held: .option))
        XCTAssertFalse(EditTake.sends(.key(RemoteChord([], "Left"), down: nil), held: []), "getting to the place to change")
        XCTAssertTrue(EditTake.sends(.run([.text("go"), .key(RemoteChord([], "Return"))]), held: []))
    }

    func testTheResultsStayLongEnoughToTap() {
        XCTAssertEqual(EditTake.Said.typed("a").seconds, 8)
        XCTAssertEqual(EditTake.Said.applied(1).seconds, 8)
        for s in [EditTake.Said.undone, .nothing] { XCTAssertEqual(s.seconds, 4) }
        for s in [EditTake.Said.copied, .failed(nil)] { XCTAssertEqual(s.seconds, 6, "a sentence to read") }
    }

    /// Over the picture Undo is offered for half as long, and a finger on the picture ends it; what needs an answer, or the Edit button, stays.
    func testThePictureIsSoonClearAgain() {
        XCTAssertEqual(EditTake.seconds(.applied(1), picture: true), 4)
        XCTAssertEqual(EditTake.seconds(.applied(1), picture: false), 8)
        XCTAssertEqual(EditTake.seconds(.failed(nil), picture: true), 6)
        XCTAssertNil(EditTake.seconds(.preview("new"), picture: true))
        let t0 = Date(timeIntervalSince1970: 1000)
        var e = EditTake()
        e.edited(.applied, changes: 1, text: nil, at: t0)
        e.glanced()
        XCTAssertNil(e.said)
        XCTAssertTrue(e.alone)
        e.edited(.preview, changes: 1, text: "new", at: t0)
        e.glanced()
        XCTAssertEqual(e.said, .preview("new"))
    }

    // MARK: the wire

    private func with(_ f: (Link, () -> [String]) -> Void) {
        let l = Link.shared
        var sent: [String] = []
        l.pretend(features: [RemoteFeature.edit])
        l.pretend(.dictation(.idle))
        l.onSend = { sent.append("\($0)") }
        defer { l.onSend = nil; l.pretend(.dictation(.idle)); l.pretend(features: nil) }
        f(l, { defer { sent = [] }; return sent })
    }

    func testTheSessionsFeaturesDecide() {
        with { l, _ in
            XCTAssertTrue(l.canPress(.edit))
            l.pretend(.typed("Hello"))
            XCTAssertEqual(l.edit.said, .typed("Hello"))
            l.pretend(features: [RemoteFeature.files])
            XCTAssertTrue(l.lacksEdit)
            XCTAssertFalse(l.canPress(.edit))
            l.pretend(.typed("Hello"))
            XCTAssertNil(l.edit.said, "no button that does nothing")
            l.pretend(features: nil)
            XCTAssertFalse(l.lacksEdit, "not said yet")
        }
    }

    /// Every way there is to press ↩ goes through the same door; a ⇧ held on its own there makes it a new line.
    func testReturnTakesTheButtonAway() {
        with { l, _ in
            func lands() { l.pretend(.typed("Hello")); l.pretendOver(); XCTAssertTrue(l.edit.alone) }
            lands(); l.send(.key(RemoteChord([], "Return"), down: nil)); XCTAssertFalse(l.edit.alone)
            lands(); l.send(.key(RemoteChord([], "Left"), down: nil)); XCTAssertTrue(l.edit.alone)
            l.send(.mods(.shift)); l.send(.key(RemoteChord([], "Return"), down: nil)); XCTAssertTrue(l.edit.alone); l.send(.mods([]))
            l.send(.key(RemoteChord(.option, ""), down: true)); l.send(.key(RemoteChord([], "Return"), down: nil)); XCTAssertTrue(l.edit.alone)
            l.send(.key(RemoteChord(.option, ""), down: false)); l.send(.key(RemoteChord([], "Return"), down: nil)); XCTAssertFalse(l.edit.alone)
            l.pretend(.front(RemoteFront(bundle: "chat", name: "Chat"))); lands()
            l.pretend(.front(RemoteFront(bundle: "mail", name: "Mail"))); XCTAssertFalse(l.edit.alone)
        }
    }

    /// On Main every key is where it was; Edit is for those who pick it.
    func testEditIsOnlyInThePicker() throws {
        for h in RemoteHost.allCases {
            let d = Deck.standard(for: h)
            XCTAssertFalse((d.dock + d.sections.flatMap(\.slots)).contains { $0.action == .edit }, "\(h)")
            XCTAssertEqual(Deck.catalogue(for: h).flatMap(\.slots).filter { $0.action == .edit }.count, 1, "\(h)")
        }
        // as stored: the Android app reads the same JSON shape
        let j = String(decoding: try JSONEncoder().encode(KeyAction.edit), as: UTF8.self)
        XCTAssertEqual(j, #"{"edit":{}}"#)
        XCTAssertEqual(try JSONDecoder().decode(KeyAction.self, from: Data(j.utf8)), .edit)
    }

    func testOneKeyListensAtATime() {
        with { l, _ in
            l.press(.talk, down: true)
            XCTAssertFalse(l.canPress(.edit), "under another finger")
            l.press(.talk, down: false)
            l.pretend(.dictation(.listening))
            XCTAssertEqual(l.edit.step, .idle)
            XCTAssertFalse(l.canPress(.edit), "a dictation listens")
            XCTAssertTrue(l.canPress(.talk))
            l.pretend(.dictation(.idle))
            l.press(.edit, down: true); l.press(.edit, down: false)
            l.pretend(.dictation(.listening))
            XCTAssertEqual(l.edit.step, .listening)
            XCTAssertFalse(l.canPress(.talk), "an edit listens")
            XCTAssertTrue(l.canPress(.edit))
        }
    }

    func testTheAnswersGoOut() {
        with { l, sent in
            l.pretend(.edited(outcome: .preview, changes: 1, text: "Shorter."))
            l.answer(.editApply)
            XCTAssertEqual(sent(), ["\(ToMac.blurt(.editApply))"])
            XCTAssertNil(l.edit.said)
            XCTAssertEqual("\(VoiceKey.edit.message(down: true))", "\(ToMac.editKey(down: true))")
            XCTAssertEqual("\(VoiceKey.talk.message(down: false))", "\(ToMac.dictationKey(down: false))")
        }
    }

    private final class Touch: UITouch {
        var at = CGPoint(x: 20, y: 20)
        override func location(in view: UIView?) -> CGPoint { at }
    }

    /// The key under a finger: down and up both go out, whatever the finger does in between, unless it slid off at once.
    @MainActor
    func testTheKeyTellsOfGoingDownAndUp() {
        let mic = Prefs.shared.micOnPhone, was = Link.shared.state
        Prefs.shared.micOnPhone = false     // the computer's microphone: nothing here to open
        Link.shared.pretend(state: .connected)
        defer { Prefs.shared.micOnPhone = mic; Link.shared.pretend(state: was) }
        let down = "\(ToMac.editKey(down: true))", up = "\(ToMac.editKey(down: false))"
        func key() -> KeyCell {
            let c = KeyCell(frame: CGRect(x: 0, y: 0, width: 60, height: 56))
            c.inList = true
            c.slot = Deck.editKey
            return c
        }
        func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        with { l, sent in
            // a tap: both, at the lift
            var c = key(), t = Touch()
            c.touchesBegan([t], with: nil); c.touchesEnded([t], with: nil)
            XCTAssertEqual(sent().filter { $0 == down || $0 == up }, [down, up])
            l.pretend(features: [RemoteFeature.edit])
            // held, drifting off: still talking until it lets go
            c = key(); t = Touch()
            c.touchesBegan([t], with: nil); wait(0.25)
            XCTAssertEqual(sent().filter { $0 == down || $0 == up }, [down])
            t.at = CGPoint(x: -80, y: -60); c.touchesMoved([t], with: nil)
            XCTAssertEqual(sent().filter { $0 == down || $0 == up }, [])
            c.touchesEnded([t], with: nil)
            XCTAssertEqual(sent().filter { $0 == down || $0 == up }, [up])
            l.pretend(features: [RemoteFeature.edit])
            // the system took the touch: not left down
            c = key(); t = Touch()
            c.touchesBegan([t], with: nil); wait(0.25); c.touchesCancelled([t], with: nil)
            XCTAssertEqual(sent().filter { $0 == down || $0 == up }, [down, up])
            l.pretend(features: [RemoteFeature.edit])
            // a dictation listens: nothing
            l.pretend(.dictation(.listening))
            c = key(); t = Touch()
            c.touchesBegan([t], with: nil); wait(0.25); c.touchesEnded([t], with: nil)
            XCTAssertEqual(sent().filter { $0 == down || $0 == up }, [])
        }
    }

    // MARK: where it is

    /// The card fits every phone's stage, and the button is in one place through everything it goes through, for either hand.
    @MainActor
    func testTheCardFitsAndItsButtonStaysPut() {
        let long = String(repeating: "The review has moved to Thursday at three, in the same room. ", count: 30)
        for lefty in [false, true] {
            for w: CGFloat in [320, 375, 402, 440, 700] {
                let c = EditCard(), room = min(w - 16, EditCard.maxWidth), corner = CGPoint(x: lefty ? 8 : w - 8, y: 600)
                c.lefty = lefty
                func place(_ s: EditCard.Shows, most: CGFloat = 400, gap: CGFloat = 400) -> CGRect {
                    c.show(s)
                    let z = c.size(width: w - 16, most: most, gap: gap)
                    XCTAssertEqual(z.width, room, "\(w) \(s)")
                    XCTAssertLessThanOrEqual(z.height, most, "\(w)")
                    c.place(z, corner: corner)
                    c.layoutIfNeeded()
                    let shown = c.subviews.filter { !$0.isHidden && $0 is UIControl }.map(\.frame)
                    for (i, a) in shown.enumerated() {
                        XCTAssertTrue(c.bounds.insetBy(dx: -0.5, dy: -0.5).contains(a), "\(w) \(s)")
                        XCTAssertGreaterThanOrEqual(a.height, 44)
                        for b in shown[(i + 1)...] { XCTAssertGreaterThanOrEqual(max(a.minX, b.minX) - min(a.maxX, b.maxX), 7.5, "\(w) \(s)") }
                    }
                    let e = c.edit.frame
                    return CGRect(x: c.frame.minX + e.minX, y: c.frame.minY + e.minY, width: e.width, height: e.height)
                }
                let first = place(.typed(long))
                XCTAssertEqual(lefty ? first.minX : w - first.maxX, 16, accuracy: 0.5, "by the thumb")
                for s in [EditCard.Shows.alone, .typed("Hi"), .listening(final: "", pending: ""), .listening(final: long, pending: "and"), .working(""), .working("shorter"), .working(long),
                          .applied(1), .applied(12), .applied(1, change: "三点 → 四点"), .applied(1, change: long), .line("Undone"), .line(long.prefix(90) + "")] {
                    for gap: CGFloat in [0, 58, 400] { XCTAssertEqual(place(s, gap: gap), first, "\(w) \(s)") }
                }
                _ = place(.preview(long), most: 300)
                XCTAssertTrue(c.edit.isHidden)
                XCTAssertEqual(c.moreBelow, 1, "\(w): it says there's more")
                _ = place(.preview("Short."))
                XCTAssertEqual(c.moreBelow, 0, "\(w)")
            }
        }
    }

    /// With the computer's picture under it the card says nothing the picture shows: Undo and Edit, no wider than they are, the button where it always is.
    @MainActor
    func testOverThePictureAResultIsOnlyItsButtons() {
        for lefty in [false, true] {
            for w: CGFloat in [320, 375, 440, 700] {
                let c = EditCard(), corner = CGPoint(x: lefty ? 8 : w - 8, y: 600), full = min(w - 16, EditCard.maxWidth)
                c.lefty = lefty
                func place(_ s: EditCard.Shows) -> CGRect {
                    c.show(s, picture: true)
                    c.place(c.size(width: w - 16, most: 400, gap: 0), corner: corner)
                    c.layoutIfNeeded()
                    return c.edit.frame.offsetBy(dx: c.frame.minX, dy: c.frame.minY)
                }
                let alone = place(.alone)
                for s in [EditCard.Shows.applied(3), .applied(1, change: "先处理 1 和 2，3 先不动。 → 先处理 1、2 和 3，先不动。"), .line("Nothing changed"), .listening(final: "", pending: "")] {
                    XCTAssertEqual(place(s), alone, "\(w) \(s)")
                    let shown = c.subviews.filter { !$0.isHidden && !($0 is UITextView) }
                    for v in shown { XCTAssertTrue(c.bounds.insetBy(dx: -0.5, dy: -0.5).contains(v.frame), "\(w) \(s) \(v)") }
                    if case .applied = s {
                        XCTAssertLessThan(c.frame.width, 220)
                        XCTAssertLessThanOrEqual(c.frame.height, 60)
                        XCTAssertFalse(shown.contains { $0 is UILabel }, "the picture has the words")
                        XCTAssertEqual(shown.count, 3, "the check, Undo, Edit")
                    }
                    if case .line = s { XCTAssertLessThan(c.frame.width, full) }
                }
                // the picture goes off: the words are back
                c.show(.applied(1, change: "a → b"), picture: false)
                XCTAssertEqual(c.size(width: w - 16, most: 400).width, full)
            }
        }
    }

    /// Edit is never bigger than the talk key, on any phone or iPad, whichever way up, with the pages or the computer keyboard, and neither
    /// of its words is cut.
    @MainActor
    func testTheEditButtonIsNoBiggerThanTheTalkKey() {
        var rooms = Rooms.all
        for w in stride(from: CGFloat(320), through: 440, by: 1) {
            rooms.append(.init(name: "\(w)", size: CGSize(width: w, height: w < 375 ? 568 : 874), safe: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)))
        }
        for s in [CGSize(width: 667, height: 375), CGSize(width: 844, height: 390), CGSize(width: 874, height: 402), CGSize(width: 956, height: 440)] {
            rooms.append(.init(name: "\(s)", size: s, safe: s.width > 700 ? UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62) : .zero))
        }
        for w in stride(from: CGFloat(600), through: 1376, by: 8) {
            for h: CGFloat in [1180, 820, 600] { rooms.append(.init(name: "\(w)×\(h)", size: CGSize(width: w, height: h), safe: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0))) }
        }
        for r in rooms {
            for (lefty, board) in [(false, false), (true, false), (false, true), (true, true)] {
                let l = PadLayout(size: r.size, safe: r.safe, lefty: lefty, islandLeft: r.islandLeft, drawerOpen: true, surround: r.surround, board: board), e = EditButton()
                let name = "\(r.name) \(lefty ? "lefty" : "righty") \(board ? "board" : "pages")"
                XCTAssertFalse(l.talk.isEmpty, name)
                e.talk = l.talk.size
                XCTAssertLessThanOrEqual(e.width, min(72, l.talk.width), name)
                XCTAssertLessThanOrEqual(e.height, min(44, l.talk.height), name)
                XCTAssertGreaterThanOrEqual(e.width, e.word + 5, "\(name): the word whole")
                XCTAssertGreaterThanOrEqual(e.shown.pointSize, board ? 11 : 15, name)
            }
        }
        // large text: only what the word needs, and that only where the talk key is narrower
        let e = EditButton()
        e.font = .systemFont(ofSize: 20, weight: .semibold)
        e.talk = CGSize(width: 72, height: 57); XCTAssertEqual(e.width, 72)
        e.talk = CGSize(width: 52, height: 48)
        XCTAssertEqual(e.width, max(52, e.word + 12))
        // and a thumb has its 44 pt where it's drawn smaller
        e.frame = CGRect(x: 0, y: 0, width: 38, height: 36)
        XCTAssertTrue(e.point(inside: CGPoint(x: -2, y: -3), with: nil))
    }

    /// On its side with the picture on, the buttons take Find Pointer's and Settings' places, and the card has only what the picture doesn't show.
    @MainActor
    func testInTheRailTheButtonsAreOffThePicture() {
        for size in [CGSize(width: 667, height: 375), CGSize(width: 844, height: 390), CGSize(width: 874, height: 402), CGSize(width: 956, height: 440)] {
            for left in [false, true] {
                let l = PadLayout(size: size, safe: size.width > 700 ? UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62) : .zero, lefty: false, islandLeft: left, drawerOpen: true,
                                  surround: PadSurround(), board: false)
                XCTAssertTrue(l.landscape)
                let r = EditRail(), find = UIView(frame: l.findButton), settings = UIView(frame: l.settingsButton), c = EditCard(), name = "\(size) \(left)"
                func show(_ s: EditCard.Shows, rail: Bool = true) -> [Bool] {
                    c.show(s, picture: true, rail: rail)
                    let t = r.show(s, rail: rail, find: find, settings: settings)
                    XCTAssertEqual([t.find, t.settings], [!r.edit.isHidden, !r.other.isHidden], "one or the other, never both or neither")
                    r.edit.layoutIfNeeded()
                    XCTAssertEqual(r.edit.frame, l.findButton)
                    XCTAssertEqual(r.other.frame, l.settingsButton)
                    XCTAssertFalse(r.edit.frame.intersects(l.pad), name)
                    XCTAssertGreaterThanOrEqual(r.edit.frame.width, r.edit.word + 5, "\(name): the word whole")
                    if rail, !c.isHidden, s != .preview("new") { XCTAssertTrue(c.subviews.allSatisfy { $0.isHidden || !($0 is UIControl) }, "\(name) \(s): its buttons are in the rail") }
                    return [t.find, t.settings, !c.isHidden]
                }
                XCTAssertEqual(show(.none), [false, false, false])
                XCTAssertEqual(show(.alone), [true, false, false])
                XCTAssertFalse(r.edit.isUserInteractionEnabled, "a touch meant for Find Pointer")
                XCTAssertEqual(show(.listening(final: "change it", pending: "")), [true, true, true])
                XCTAssertEqual(r.offers, .dictationCancel)
                XCTAssertEqual(show(.working("change it")), [true, true, true])
                XCTAssertFalse(r.other.isEnabled)
                XCTAssertEqual(show(.applied(2)), [true, true, false])
                XCTAssertEqual(r.offers, .editUndo)
                XCTAssertTrue(r.other.isEnabled)
                XCTAssertFalse(r.other.isUserInteractionEnabled, "a touch meant for Cancel")
                var sent: [RemoteBlurtCommand] = []
                r.onAnswer = { sent.append($0) }
                r.other.sendActions(for: .touchUpInside)
                XCTAssertEqual(sent, [.editUndo])
                XCTAssertEqual(show(.line("Nothing changed")), [true, false, true])
                XCTAssertLessThan(c.size(width: 440, most: 400, gap: 0).width, 200, "no wider than it is")
                XCTAssertEqual(show(.preview("new")), [false, false, true])
                XCTAssertEqual(show(.alone, rail: false), [false, false, true])
            }
        }
        let r = EditRail(), v = UIView()
        _ = r.show(.applied(1), rail: true, find: v, settings: v)
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        for b in [r.edit, r.other, v] as [UIView] { XCTAssertTrue(b.isUserInteractionEnabled) }
    }

    /// Undo and Edit are 16 pt apart, for either hand, beside the words or under them, and Undo stays in the card.
    @MainActor
    func testUndoIsClearOfEdit() {
        for (lefty, width) in [(false, 386), (true, 386), (false, 304), (true, 304)] as [(Bool, CGFloat)] {
            for s in [EditCard.Shows.applied(3), .applied(1, change: "三点 → 四点"), .applied(1, change: String(repeating: "三点 → 四点", count: 9))] {
                let c = EditCard(); c.lefty = lefty
                c.show(s)
                c.frame = CGRect(origin: .zero, size: c.size(width: width, most: 400)); c.layoutIfNeeded()
                let undo = c.subviews.filter { $0 is UIButton && !$0.isHidden }
                XCTAssertEqual(undo.count, 1)
                guard let u = undo.first?.frame else { return }
                XCTAssertEqual(lefty ? u.minX - c.edit.frame.maxX : c.edit.frame.minX - u.maxX, 16, accuracy: 0.5)
                XCTAssertTrue(c.bounds.contains(u))
            }
        }
    }

    /// Over the picture only as far as it must: fewer lines where there's little room under it, and no higher than the button needs.
    @MainActor
    func testTheCardKeepsToTheRoomUnderThePicture() {
        let long = String(repeating: "初稿我今晚发出来，大家明天上午看一下。", count: 10)
        let c = EditCard()
        func height(_ s: EditCard.Shows, gap: CGFloat) -> CGFloat { c.show(s); return c.size(width: 359, most: 400, gap: gap).height }
        XCTAssertLessThanOrEqual(height(.typed(long), gap: 0), 60)
        XCTAssertGreaterThan(height(.typed(long), gap: 200), 65, "three lines where there's room")
        XCTAssertLessThan(height(.listening(final: long, pending: ""), gap: 0), height(.listening(final: long, pending: ""), gap: 200))
        XCTAssertLessThanOrEqual(height(.listening(final: long, pending: ""), gap: 120), 120)
        // the change beside its buttons, or on a row of its own, never more than one line
        XCTAssertEqual(height(.applied(1, change: "三点 → 四点"), gap: 200), height(.applied(3), gap: 200))
        XCTAssertEqual(height(.applied(1, change: long), gap: 200), height(.listening(final: "", pending: ""), gap: 200), accuracy: 1)
    }

    /// A result is read to its end: with the largest text on the narrowest phone too, over the button where beside it there isn't the room.
    @MainActor
    func testAResultIsNeverCut() {
        for t in ["Can’t edit here. The edited text was copied on your computer.", "无法在此处修改。修改后的文字已拷贝到电脑。",
                  "Couldn’t edit the text. Try again.", "无法修改，请重试。", "Couldn’t find the text to change.", "未找到要修改的内容。"] {
            for size in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                for w: CGFloat in [320, 375, 402] {
                    for lefty in [false, true] {
                        let c = EditCard(), name = "\(w) \(size.rawValue) \(t)"
                        c.lefty = lefty
                        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: w, height: 568))
                        window.traitOverrides.preferredContentSizeCategory = size
                        window.addSubview(c)
                        c.show(.line(t))
                        c.place(c.size(width: w - 16, most: 400, gap: 0), corner: CGPoint(x: lefty ? 8 : w - 8, y: 500))
                        c.layoutIfNeeded()
                        let label = c.subviews.compactMap { $0 as? UILabel }.first { $0.attributedText?.string == t }!
                        XCTAssertEqual(label.font.pointSize, size == .large ? 15 : 22, accuracy: 0.5, "\(name): the text's size is the one asked for")
                        let all = UILabel()
                        all.numberOfLines = 0; all.font = label.font; all.text = t
                        XCTAssertLessThanOrEqual(all.sizeThatFits(CGSize(width: label.frame.width, height: 1000)).height, label.font.lineHeight * CGFloat(label.numberOfLines) + 1, name)
                        XCTAssertGreaterThanOrEqual(label.frame.height + 1, all.sizeThatFits(CGSize(width: label.frame.width, height: 1000)).height, name)
                        XCTAssertFalse(label.frame.intersects(c.edit.frame), name)
                    }
                }
            }
        }
    }

    func testTheNewestWordsAreKept() {
        let words = (1...200).map { "word\($0)" }.joined(separator: " ")
        let t = EditCard.newest(words, " now", width: 240).string
        XCTAssertTrue(t.hasPrefix("…") && t.hasSuffix("word200 now"))
        for w: CGFloat in stride(from: 200, to: 260, by: 4) {
            let first = EditCard.newest(words, " now", width: w).string.dropFirst().split(separator: " ").first ?? ""
            XCTAssertTrue(first.hasPrefix("word"), "a whole word first: \(first)")
        }
        XCTAssertTrue(EditCard.newest(String(repeating: "改到周四下午三点", count: 30), width: 240).string.hasSuffix("三点"))
        XCTAssertEqual(EditCard.newest("short", "er", width: 240).string, "shorter")
        // whatever the text's size and the room, the last word is there: the label has nothing left to cut
        let label = UILabel()
        for said in [words, String(repeating: "改到周四下午三点，", count: 30), "初稿我今晚发出来，大家明天上午看一下，有问题直接在文档里评论。"] {
            for size: CGFloat in [15, 18, 22] {
                for lines in 1...3 {
                    for w: CGFloat in [130, 190, 240, 330, 412] {
                        label.font = .systemFont(ofSize: size)
                        label.numberOfLines = 0
                        label.attributedText = EditCard.newest(said, width: w, size: size, lines: lines)
                        XCTAssertTrue(label.text!.hasSuffix(String(said.suffix(3))))
                        XCTAssertLessThanOrEqual(label.sizeThatFits(CGSize(width: w, height: 1000)).height, ceil(label.font.lineHeight * CGFloat(lines)) + 1, "\(size) \(lines) \(w)")
                    }
                }
            }
        }
    }

    /// Every string of voice edit has its Chinese, in the Mac's words. Not where the copied text is: the phone has to say it's on the computer.
    func testTheWordsAreTheMacs() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let mac = root.appendingPathComponent("../../skills/blurt/recorder/macos/Sources/BlurtApp/Resources").standardized
        func strings(_ l: String) -> [String: String]? { NSDictionary(contentsOf: mac.appendingPathComponent("\(l).lproj/Dictation.strings")) as? [String: String] }
        guard let data = try? Data(contentsOf: root.appendingPathComponent("BlurtRemote/Resources/Localizable.xcstrings")), let en = strings("en"), let zh = strings("zh-Hans") else { throw XCTSkip("no sources beside the tests") }
        let all = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["strings"] as? [String: Any] ?? [:]
        for (mac, key) in ["say": nil, "working": nil, "preview": nil, "apply": nil, "discard": "edit.discard", "undone": nil, "no_change": nil, "failed": nil] as [String: String?] {
            let e = try XCTUnwrap(en["dictation.edit.\(mac)"])
            let here = ((all[key ?? e] as? [String: Any])?["localizations"] as? [String: Any])?["zh-Hans"] as? [String: Any]
            XCTAssertEqual((here?["stringUnit"] as? [String: Any])?["value"] as? String, zh["dictation.edit.\(mac)"], mac)
        }
    }
}
