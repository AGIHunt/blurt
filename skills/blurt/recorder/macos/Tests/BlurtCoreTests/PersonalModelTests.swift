// The personal model's decisions (BlurtCore/PersonalModel.swift; docs/design/personal-model.md): what `status` says, which
// state the page shows, the minutes, the wait, the words that differ, what is news, and one sentence per error.
import XCTest
@testable import BlurtCore

final class PersonalModelTests: XCTestCase {
    typealias P = PersonalModel

    func status(_ change: (inout [String: Any]) -> Void = { _ in }) -> P.Status {
        var o: [String: Any] = [
            "ok": true, "eligible": ["ok": true],
            "base": ["id": "qwen3-asr-1.7b-mlx", "name": "Qwen3-ASR 1.7B", "installed": true, "size_mb": 1740],
            "service": ["ok": true, "open": true, "ahead": 0, "minutes": 25, "worker_online": true, "email": false, "min_minutes": 10],
            "min_minutes": 10,
            "library": ["dictation_minutes": 34.2, "dictations": 120, "card_minutes": 2.5, "cards": 6, "set_minutes": 0, "set_mb": 0],
            "job": NSNull(), "models": [], "active": NSNull(),
        ]
        change(&o)
        return P.Status(o)!
    }

    func job(_ state: String, _ more: [String: Any] = [:]) -> [String: Any] {
        ["id": "abcdefgh1234", "state": state, "created": 1000.0, "minutes": 14.0, "takes": 40, "base": "qwen3-asr-1.7b-mlx"]
            .merging(more) { $1 }
    }

    func model(_ id: String, _ created: Double, state: String = "ready", active: Bool = false) -> [String: Any] {
        ["id": id, "created": created, "base": "qwen3-asr-1.7b-mlx", "minutes": 14.0, "state": state, "active": active,
         "result": ["tested": 40, "fixed": 11, "broke": 2]]
    }

    // MARK: reading

    func testReadsStatus() {
        let s = status { $0["models"] = [self.model("old", 10), self.model("new", 20, active: true)] }
        XCTAssertNil(s.unavailable)
        XCTAssertEqual(s.service?.minutes, 25)
        XCTAssertEqual(s.library.cardMinutes, 2.5)
        XCTAssertNil(s.job)
        XCTAssertEqual(s.models.map(\.id), ["new", "old"])
        XCTAssertEqual(s.active?.id, "new")
        XCTAssertEqual(s.models[0].fixed, 11)
    }

    func testAnAnswerThatIsNoStatusIsNone() {
        XCTAssertNil(P.Status(["ok": false, "code": "network"]))
        XCTAssertNil(P.Status(["ok": true]))
    }

    func testAnUnreachableServiceIsNeitherOpenNorGivesAWait() {
        let s = status { $0["service"] = ["ok": false, "code": "network"] }
        XCTAssertEqual(s.service?.reachable, false)
        XCTAssertEqual(s.service?.open, false)
        XCTAssertNil(s.service?.minutes)
        XCTAssertNil(status { $0["service"] = NSNull() }.service)
    }

    func testTrainingsLeftAreSaidOnlyWhenTheServiceSaysThem() {
        XCTAssertNil(status().service?.left)
        XCTAssertNil(status().service?.perMonth)
        let s = status { $0["service"] = ["ok": true, "open": true, "left": 0, "per_month": 4] }
        XCTAssertEqual(s.service?.left, 0)
        XCTAssertEqual(s.service?.perMonth, 4)
    }

    func testTheWordsAndTheLeastMinutes() {
        XCTAssertEqual(status().library.words, [])
        XCTAssertEqual(status { $0["library"] = ["words": ["Vercel", "林怡博"]] }.library.words, ["Vercel", "林怡博"])
        XCTAssertEqual(status { $0["min_minutes"] = nil }.least, 6)
        XCTAssertEqual(P.Status().least, 6)
    }

    func testProgressIsAFractionHoweverItComes() {
        XCTAssertEqual(status { $0["job"] = self.job("training", ["progress": 0.45]) }.job?.progress, 0.45)
        XCTAssertEqual(status { $0["job"] = self.job("training", ["progress": 45]) }.job?.progress, 0.45)
        XCTAssertNil(status { $0["job"] = self.job("training", ["progress": NSNull()]) }.job?.progress)
    }

    // MARK: the state

    func testScreens() {
        XCTAssertEqual(P.screen(nil), .loading)
        XCTAssertEqual(P.screen(nil, unreadable: true), .unreadable)
        XCTAssertEqual(P.screen(status()), .start)
        XCTAssertEqual(P.screen(status(), packing: true), .running(.upload))
        XCTAssertEqual(P.screen(status { $0["eligible"] = ["ok": false, "reason": "chip"] }), .unavailable(.chip))
        XCTAssertEqual(P.screen(status { $0["eligible"] = ["ok": false, "reason": "disk", "need_mb": 4200] }), .unavailable(.disk(needMB: 4200)))
    }

    func testAJobsStateIsItsStep() {
        let steps: [(String, P.Step)] = [("sealed", .upload), ("uploading", .upload), ("waiting", .prepare), ("preparing", .prepare),
                                         ("review", .check), ("queued", .train), ("training", .train)]
        for (st, step) in steps { XCTAssertEqual(P.screen(status { $0["job"] = self.job(st) }), .running(step), st) }
        XCTAssertEqual(P.screen(status { $0["job"] = self.job("failed", ["error": "no_speech"]) }), .failed(code: "no_speech"))
        XCTAssertEqual(P.screen(status { $0["job"] = self.job("failed") }), .failed(code: "internal"))
    }

    func testATrainingUnderWayComesBeforeEverything() {
        // a full disk, an earlier model: the training on its way is still what the page is about
        let s = status {
            $0["job"] = self.job("training")
            $0["eligible"] = ["ok": false, "reason": "disk", "need_mb": 4200]
            $0["models"] = [self.model("a", 10)]
        }
        XCTAssertEqual(P.screen(s), .running(.train))
        XCTAssertEqual(P.screen(s, again: true), .running(.train))
    }

    func testAFinishedModelUntilTrainAgain() {
        let s = status { $0["models"] = [self.model("a", 10), self.model("b", 20, state: "no_gain")] }
        XCTAssertEqual(P.screen(s), .finished(model: "b"))
        XCTAssertEqual(P.screen(s, again: true), .start)
    }

    func testWhatTheServiceRefusesIsAFailureAndWhatPassesIsNot() {
        let s = status { $0["job"] = self.job("sealed") }
        XCTAssertEqual(P.screen(s, trouble: "monthly_limit"), .failed(code: "monthly_limit"))
        XCTAssertEqual(P.screen(s, trouble: "bad_email"), .failed(code: "bad_email"))
        for passing in ["network", "full", "rate_limited", "server"] { XCTAssertEqual(P.screen(s, trouble: passing), .running(.upload), passing) }
        // once it was taken, such a code is about something else
        XCTAssertEqual(P.screen(status { $0["job"] = self.job("training") }, trouble: "monthly_limit"), .running(.train))
    }

    // MARK: minutes

    func testTally() {
        XCTAssertFalse(P.Tally(chosen: 4, cards: 2, set: 0, least: 10).enough)
        XCTAssertEqual(P.Tally(chosen: 4, cards: 2, set: 0, least: 10).fraction, 0.6, accuracy: 0.001)
        XCTAssertTrue(P.Tally(chosen: 8, cards: 2, set: 0, least: 10).enough)
        // earlier trainings count, but a minute has to be new (personal_model.py start: too_little)
        XCTAssertTrue(P.Tally(chosen: 1, cards: 0, set: 14, least: 10).enough)
        let old = P.Tally(chosen: 0.5, cards: 0, set: 14, least: 10)
        XCTAssertFalse(old.enough)
        XCTAssertTrue(old.needsNew)
        XCTAssertFalse(P.Tally(chosen: 4, cards: 2, set: 0, least: 10).needsNew)
        XCTAssertTrue(P.Tally(chosen: 119, cards: 2, set: 0, least: 10).over(120))
        XCTAssertFalse(P.Tally(chosen: 119, cards: 2, set: 0, least: 10).over(0))
    }

    func testMinutesAreNeverMoreThanThereAre() {
        XCTAssertEqual(P.minutes(0), "0")
        XCTAssertEqual(P.minutes(0.49), "0.4")
        XCTAssertEqual(P.minutes(6), "6")
        XCTAssertEqual(P.minutes(6.4), "6.4")
        XCTAssertEqual(P.minutes(9.99), "9.9")
        XCTAssertEqual(P.minutes(12.96), "12")
    }

    func testWhatIsMissingIsEnough() {
        XCTAssertEqual(P.Tally(chosen: 3.35, cards: 2.1, set: 0, least: 10).missing, 4.55, accuracy: 0.001)
        XCTAssertEqual(P.minutesUp(4.55), "4.6")
        XCTAssertEqual(P.minutesUp(4.6), "4.6")
        XCTAssertEqual(P.minutesUp(10), "10")
        XCTAssertEqual(P.minutesUp(0.01), "0.1")
        // earlier trainings make up the least: what is missing is new speech
        XCTAssertEqual(P.Tally(chosen: 0.4, cards: 0, set: 14, least: 10).missing, 0.6, accuracy: 0.001)
        // both short: the larger of the two
        XCTAssertEqual(P.Tally(chosen: 0, cards: 0, set: 9.5, least: 10).missing, 1, accuracy: 0.001)
        XCTAssertEqual(P.Tally(chosen: 8, cards: 2, set: 0, least: 10).missing, 0)
    }

    // MARK: the wait

    func testWait() {
        XCTAssertEqual(P.Wait(ahead: 2, minutes: 50, workerOnline: true), .ahead(2, minutes: 50))
        XCTAssertEqual(P.Wait(ahead: 2, minutes: nil, workerOnline: true), .ahead(2, minutes: nil))
        XCTAssertEqual(P.Wait(ahead: 0, minutes: 25, workerOnline: true), .minutes(25))
        XCTAssertEqual(P.Wait(ahead: nil, minutes: nil, workerOnline: true), .unknown)
        XCTAssertEqual(P.Wait(ahead: 2, minutes: 50, workerOnline: false), .offline)       // no estimate then
    }

    // MARK: words

    func marked(_ r: [P.Run]) -> String { r.map { $0.changed ? "[\($0.text)]" : $0.text }.joined() }

    func testOnlyTheWordsThatDifferAreMarked() {
        XCTAssertEqual(P.options(["打开克劳德的设置", "打开 Claude 的设置"]).map(marked), ["打开[克劳德]的设置", "打开 [Claude] 的设置"])
        XCTAssertEqual(P.options(["push it to git hub now", "push it to GitHub now", "push it to get hub now"]).map(marked),
                       ["push it to [git hub] now", "push it to [GitHub] now", "push it to [get hub] now"])
        // how a name is written is an answer too
        XCTAssertEqual(P.options(["用 github 提交", "用 GitHub 提交"]).map(marked), ["用 [github] 提交", "用 [GitHub] 提交"])
    }

    func testPunctuationIsMarkedOnlyWhenNothingElseDiffers() {
        XCTAssertEqual(P.options(["好的，明天见。", "好的明天见。"]).map(marked), ["好的[，]明天见。", "好的明天见。"])
        XCTAssertEqual(P.options(["好的，明天见。", "好的后天见。"]).map(marked), ["好的，[明]天见。", "好的[后]天见。"])
    }

    func testAWordOneAnswerHasAndTheOtherNot() {
        let c = P.change("我们明天开会", "我们明天下午开会")
        XCTAssertEqual(marked(c.before), "我们明天开会")
        XCTAssertEqual(marked(c.after), "我们明天[下午]开会")
    }

    func testTheTextIsKept() {
        for t in ["Let’s ship v1.2.3, then rest.", "明天 10 点，深圳湾公园见。"] {
            XCTAssertEqual(P.options([t, t])[0].map(\.text).joined(), t)
        }
    }

    // MARK: news

    func testNewsIsSaidOnce() {
        let training = status { $0["job"] = self.job("training") }, waiting = status { $0["job"] = self.job("preparing") }
        let review = status { $0["job"] = self.job("review", ["review": 18]) }
        XCTAssertNil(P.news(from: nil, to: review))                 // what was already so at launch
        XCTAssertEqual(P.news(from: waiting, to: review), .review(18))
        XCTAssertNil(P.news(from: review, to: review))
        let done = status { $0["models"] = [self.model("new", 2000)] }
        XCTAssertEqual(P.news(from: training, to: done), .ready("new"))
        XCTAssertNil(P.news(from: done, to: done))
        XCTAssertEqual(P.news(from: training, to: status { $0["models"] = [self.model("new", 2000, state: "no_gain")] }), .noGain("new"))
        let failed = status { $0["job"] = self.job("failed", ["error": "no_speech"]) }
        XCTAssertEqual(P.news(from: training, to: failed), .failed("no_speech"))
        XCTAssertNil(P.news(from: failed, to: failed))
    }

    func testAModelListedWhileItIsPutTogetherIsNewsWhenItIsDone() {
        let folding = status { $0["job"] = self.job("training"); $0["models"] = [self.model("new", 2000)] }
        XCTAssertEqual(P.news(from: folding, to: status { $0["models"] = [self.model("new", 2000)] }), .ready("new"))
    }

    func testACancelledTrainingIsNoNews() {
        let was = status { $0["job"] = self.job("training"); $0["models"] = [self.model("old", 10)] }
        XCTAssertNil(P.news(from: was, to: status { $0["models"] = [self.model("old", 10)] }))
    }

    // MARK: choosing dictations

    func apps() -> [P.SourceApp] {
        P.sources(["ok": true, "apps": [
            ["bundle": "com.slack", "app": "Slack", "minutes": 2, "takes": [["id": "a", "t": "2026-12-01T10:00:00+08:00", "text": "one", "seconds": 60.0],
                                                                         ["id": "b", "t": "2026-12-02T10:00:00+08:00", "text": "two", "seconds": 60.0]]],
            ["bundle": NSNull(), "app": "Notes", "minutes": 0.5, "takes": [["id": "c", "t": "2026-12-01T11:00:00+08:00", "text": "three", "seconds": 30.0]]],
            ["app": "Empty", "takes": [[String: Any]]()],
        ]])
    }

    func testLastTimesAppsAreChosenWhole() {
        XCTAssertEqual(P.chosen(apps(), remembered: []), [])
        XCTAssertEqual(P.chosen(apps(), remembered: ["com.slack"]), ["a", "b"])
        XCTAssertEqual(apps().map(\.id), ["com.slack", "Notes"])
        XCTAssertEqual(apps()[0].takes.map(\.id), ["b", "a"])
        XCTAssertEqual(P.minutes(apps(), chosen: ["a", "c"]), 1.5)
    }

    func testAnAppWithSomethingLeftOutIsNotRemembered() {
        XCTAssertEqual(P.remember(apps(), chosen: ["a", "c"], before: []), ["Notes"])
        XCTAssertEqual(P.remember(apps(), chosen: ["a"], before: ["com.slack", "gone"]), ["gone"])     // one with nothing now stays
    }

    // MARK: cards, answers

    func testCards() {
        let read: [String: Any] = ["id": "read1", "topic": "t", "say": "s", "read": "r", "seconds": NSNull()]
        XCTAssertEqual(P.Card(read)?.read, "r")
        XCTAssertNil(P.Card(read)?.seconds)
        XCTAssertNil(P.Card(["id": "x", "topic": "t", "say": "s", "seconds": 12.0, "used": true])?.seconds)
        func card(_ done: Bool) -> P.Card { P.Card(["id": UUID().uuidString, "topic": "", "say": "s", "seconds": done ? 10.0 : NSNull()])! }
        XCTAssertEqual(P.nextCard(after: 0, in: [card(true), card(true), card(false)]), 2)
        XCTAssertEqual(P.nextCard(after: 2, in: [card(false), card(true), card(true)]), 0)      // one skipped earlier
        XCTAssertNil(P.nextCard(after: 1, in: [card(true), card(true)]))
        XCTAssertNil(P.nextCard(after: 0, in: []))
    }

    func testEveryCardShippedReads() throws {
        var u = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { u.deleteLastPathComponent() }      // Tests/BlurtCoreTests/x.swift → macos → recorder → blurt
        let d = try Data(contentsOf: u.appendingPathComponent("scripts/personal_cards.json"))
        let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: d) as? [String: Any])
        for lang in ["zh", "en"] {
            let cards = try XCTUnwrap(o[lang] as? [[String: Any]])
            XCTAssertFalse(cards.isEmpty)
            XCTAssertEqual(cards.compactMap(P.Card.init).count, cards.count, lang)
        }
    }

    func testAnswersLeaveOutWhatWasNotReached() {
        let items = ["1", "2", "3"].compactMap { P.ReviewItem(["id": $0, "audio": "/x.flac", "start": 1.0, "end": 2.0, "options": ["a", "b"]]) }
        XCTAssertEqual(items.count, 3)
        let a = P.answers(items, ["1": .said("a"), "2": .drop])
        XCTAssertEqual(a.count, 2)
        XCTAssertEqual(a[0]["said"] as? String, "a")
        XCTAssertEqual(a[1]["drop"] as? Bool, true)
        XCTAssertNil(P.ReviewItem(["id": "1", "audio": "/x.flac", "options": [String]()]))
    }

    func testAnAnswerLeadsToTheNextOneWithout() {
        let items = ["1", "2", "3"].compactMap { P.ReviewItem(["id": $0, "audio": "/x.flac", "options": ["a", "b"]]) }
        func next(_ i: Int, _ done: Set<String>) -> Int? { P.nextItem(after: i, in: items) { done.contains($0) } }
        XCTAssertEqual(next(0, ["1"]), 1)
        XCTAssertEqual(next(0, ["1", "2"]), 2)
        XCTAssertEqual(next(2, ["2", "3"]), 0)          // one left out earlier
        XCTAssertNil(next(2, ["1", "2", "3"]))          // the last one: the page that says how many, then Submit
        XCTAssertNil(P.nextItem(after: 0, in: []) { _ in false })
    }

    // MARK: keys

    func testAHeldKeyNeverAnswersOrRecords() {
        XCTAssertEqual(P.keyUse(movesOn: false, control: true, repeating: false, onControl: false), .act)
        XCTAssertEqual(P.keyUse(movesOn: false, control: true, repeating: true, onControl: false), .swallow)     // ↩, Space held
        XCTAssertEqual(P.keyUse(movesOn: false, control: false, repeating: true, onControl: false), .swallow)    // 1 held
        XCTAssertEqual(P.keyUse(movesOn: true, control: true, repeating: true, onControl: false), .act)          // ↑↓ held
    }

    func testAControlWithTheKeyboardKeepsItsKeys() {
        XCTAssertEqual(P.keyUse(movesOn: false, control: true, repeating: false, onControl: true), .pass)        // Space on a button
        XCTAssertEqual(P.keyUse(movesOn: true, control: true, repeating: true, onControl: true), .pass)          // ← → on the tabs
        XCTAssertEqual(P.keyUse(movesOn: false, control: false, repeating: false, onControl: true), .act)        // R, 1, Esc
    }

    // MARK: sentences

    func testEveryErrorHasItsOwnSentence() {
        let was = Loc.setting
        defer { Loc.setting = was }
        for lang in ["en", "zh-Hans"] {
            Loc.setting = lang
            let codes = ["internal", "worker_lost", "worker_offline", "upload_incomplete", "expired", "no_speech", "too_little",
                         "labeling_failed", "bad_bundle", "monthly_limit", "too_large", "bad_email", "one_at_a_time"]
            let said = codes.map(PersonalModelText.failure)
            XCTAssertEqual(Set(said).count, codes.count)
            for s in said + ["network", "full", "disk", "no_base", "server"].compactMap(PersonalModelText.trouble) {
                XCTAssertFalse(s.hasPrefix("dictation."), s)
            }
            XCTAssertEqual(PersonalModelText.failure("something new"), PersonalModelText.failure("internal"))
        }
        XCTAssertNil(PersonalModelText.trouble("busy"))
    }

    func testDuration() {
        let was = Loc.setting
        defer { Loc.setting = was }
        Loc.setting = "en"
        XCTAssertEqual(PersonalModelText.duration(25), "25 min")
        XCTAssertEqual(PersonalModelText.duration(120), "2 hr")
        XCTAssertEqual(PersonalModelText.duration(130), "2 hr 10 min")
    }
}
