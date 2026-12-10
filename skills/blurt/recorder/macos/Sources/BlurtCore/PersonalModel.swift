// The personal model (专属模型; docs/design/personal-model.md): what scripts/personal_model.py answers, read once here, and
// every decision the page makes from it — no view, no process. Unit-tested (Tests/BlurtCoreTests/PersonalModelTests.swift):
//
//   • Status / Job / Model / Service    the JSON of `status` (and of `refresh`, the same), read defensively
//   • screen(…)      which one state the page shows
//   • Tally          the minutes: chosen dictations + cards + what earlier trainings left, against the service's least
//   • Wait           what may be said about the queue: real numbers, or nothing
//   • options(…) / change(…)    the words that differ between sentences, for the check and for before / after
//   • news(…)        what happened between two statuses (said once, outside the page)
//   • PersonalModelText         one sentence per error code
import Foundation

public enum PersonalModel {
    /// Settings → Dictation → Advanced: the page's tab, and everything that runs for it.
    public static let onKey = "record.dictation.personal_model_on"
    /// the apps whose dictations were all chosen last time: offered again by a button, never chosen by themselves
    public static let appsKey = "record.dictation.personal_model_apps"
    /// personal_model.py: less new speech than this is refused (`start`), whatever the earlier trainings hold
    public static let leastNewMinutes = 1.0
    /// the start sheet's DeepSeek switch as it opens
    public static let deepSeekAtFirst = true

    // MARK: what the script says

    public struct Base: Equatable {
        public var id = "", name = "", installed = false, sizeMB = 0.0
    }

    public enum Unavailable: Equatable { case chip, disk(needMB: Double) }

    /// The training service. `minutes`: until a training started now is finished; nil when it gives none.
    public struct Service: Equatable {
        public var reachable = false, open = false, workerOnline = false, email = false
        public var ahead: Int?, minutes: Int?
        /// trainings left this month, and a month's; nil: not said
        public var left: Int?, perMonth: Int?
    }

    public struct Library: Equatable {
        public var dictationMinutes = 0.0, dictations = 0, cardMinutes = 0.0, cards = 0, setMinutes = 0.0
        /// the Words that go along with a training
        public var words: [String] = []
        public init(dictationMinutes: Double = 0, dictations: Int = 0, cardMinutes: Double = 0, cards: Int = 0, setMinutes: Double = 0) {
            self.dictationMinutes = dictationMinutes; self.dictations = dictations; self.cardMinutes = cardMinutes; self.cards = cards
            self.setMinutes = setMinutes
        }
    }

    public struct Job: Equatable {
        public var id = ""
        public var state = ""
        public var created = Date(timeIntervalSince1970: 0)
        /// 0…1
        public var progress: Double?
        public var sent = 0.0, total = 0.0
        public var ahead: Int?, minutes: Int?, workerOnline = true
        public var review = 0
        public var reviewUntil: Date?
        public var error: String?
        public var speechMinutes = 0.0

        public var sending: Bool { state == "sealed" || state == "uploading" }
        public var failed: Bool { state == "failed" }

        public var step: Step {
            switch state {
            case "sealed", "uploading": return .upload
            case "review": return .check
            case "queued", "training": return .train
            default: return .prepare
            }
        }
    }

    public enum Step: Int, CaseIterable { case upload, prepare, check, train }

    public struct Model: Equatable, Identifiable {
        public var id = ""
        public var created = Date(timeIntervalSince1970: 0)
        public var base = ""
        public var minutes = 0.0
        /// better than the stock model on recordings it hadn't seen
        public var ready = false
        public var tested = 0, fixed = 0, broke = 0
        public var active = false
    }

    public struct Status: Equatable {
        public var unavailable: Unavailable?
        public var base = Base()
        /// nil: not asked (`status --offline`)
        public var service: Service?
        public var least = 6.0
        public var library = Library()
        public var job: Job?
        /// newest first
        public var models: [Model] = []
        public var active: Model? { models.first(where: \.active) }

        public init() {}

        public init?(_ o: [String: Any]) {
            guard o["ok"] as? Bool == true, let lib = o["library"] as? [String: Any] else { return nil }
            if let e = o["eligible"] as? [String: Any], e["ok"] as? Bool == false {
                unavailable = e["reason"] as? String == "disk" ? .disk(needMB: num(e["need_mb"]) ?? 0) : .chip
            }
            if let b = o["base"] as? [String: Any] {
                base = Base(id: b["id"] as? String ?? "", name: b["name"] as? String ?? "", installed: b["installed"] as? Bool ?? false,
                            sizeMB: num(b["size_mb"]) ?? 0)
            }
            if let s = o["service"] as? [String: Any] {
                let ok = s["ok"] as? Bool ?? false
                service = Service(reachable: ok, open: ok && s["open"] as? Bool ?? false, workerOnline: s["worker_online"] as? Bool ?? false,
                                  email: s["email"] as? Bool ?? false, ahead: num(s["ahead"]).map { Int($0) }, minutes: whole(s["minutes"]),
                                  left: num(s["left"]).map { max(0, Int($0)) }, perMonth: num(s["per_month"]).map { Int($0) })
            }
            least = num(o["min_minutes"]) ?? 6
            library = Library(dictationMinutes: num(lib["dictation_minutes"]) ?? 0, dictations: Int(num(lib["dictations"]) ?? 0),
                              cardMinutes: num(lib["card_minutes"]) ?? 0, cards: Int(num(lib["cards"]) ?? 0), setMinutes: num(lib["set_minutes"]) ?? 0)
            library.words = lib["words"] as? [String] ?? []
            job = (o["job"] as? [String: Any]).flatMap(Job.init)
            models = (o["models"] as? [[String: Any]] ?? []).compactMap(Model.init).sorted { $0.created > $1.created }
        }
    }

    /// A number however JSON had it; nil for null and for a missing one (never 0: nothing is made up).
    static func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
    static func whole(_ v: Any?) -> Int? { num(v).map { Int($0.rounded(.up)) } }

    // MARK: the page's state

    public enum Screen: Equatable {
        case loading
        /// the script couldn't be read at all
        case unreadable
        case unavailable(Unavailable)
        case start
        case running(Step)
        case finished(model: String)
        case failed(code: String)
    }

    /// The one state the page shows. `packing`: Start was pressed and the recordings are being packed (no job yet);
    /// `again`: Train Again was pressed on a finished training; `trouble`: why the last step didn't go through.
    public static func screen(_ s: Status?, packing: Bool = false, again: Bool = false, trouble: String? = nil, unreadable: Bool = false) -> Screen {
        if packing { return .running(.upload) }
        guard let s else { return unreadable ? .unreadable : .loading }
        if let j = s.job {
            if j.failed { return .failed(code: j.error ?? "internal") }
            if j.sending, let t = trouble, refused.contains(t) { return .failed(code: t) }
            return .running(j.step)
        }
        if !again, let m = s.models.first { return .finished(model: m.id) }
        if let u = s.unavailable { return .unavailable(u) }
        return .start
    }

    /// The service's answers to a training it won't take as it is: trying again every minute changes nothing.
    public static let refused: Set<String> = ["monthly_limit", "too_large", "too_little", "bad_email", "one_at_a_time"]

    // MARK: minutes

    /// Minutes of speech there are for a training. Earlier trainings' sentences count towards the least the service
    /// takes, but at least a minute has to be new.
    public struct Tally: Equatable {
        public var chosen, cards, set, least: Double
        public init(chosen: Double, cards: Double, set: Double, least: Double) {
            self.chosen = chosen; self.cards = cards; self.set = set; self.least = least
        }
        public var fresh: Double { chosen + cards }
        public var total: Double { fresh + set }
        public var enough: Bool { total >= least && fresh >= PersonalModel.leastNewMinutes }
        /// the earlier trainings alone would do, only the new minute is missing
        public var needsNew: Bool { total >= least && !enough }
        /// minutes still to record or choose; 0: enough
        public var missing: Double { enough ? 0 : max(least - total, PersonalModel.leastNewMinutes - fresh) }
        public var fraction: Double { least <= 0 ? 1 : min(1, total / least) }
        /// more new speech than one training takes (`most`: sources' most_minutes)
        public func over(_ most: Double) -> Bool { most > 0 && fresh > most }
    }

    /// "0.4", "6", "6.4", "12": one decimal under ten minutes, where a card's fifteen seconds still show; never rounded
    /// up, so a number on the page is never more than there is.
    public static func minutes(_ m: Double) -> String {
        let tenths = Int((max(0, m) * 10 + 1e-6).rounded(.down))
        if tenths >= 100 || tenths % 10 == 0 { return "\(tenths / 10)" }
        return "\(tenths / 10).\(tenths % 10)"
    }

    /// What is missing, rounded up, so that much more is always enough ("5.4" and "4.6" of ten).
    public static func minutesUp(_ m: Double) -> String {
        let tenths = Int((max(0, m) * 10 - 1e-6).rounded(.up))
        return tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
    }

    // MARK: the queue

    /// What may be said about the wait: only what the service said. With the training server offline there is no estimate.
    public enum Wait: Equatable {
        case offline, unknown
        case minutes(Int)
        case ahead(Int, minutes: Int?)

        public init(ahead: Int?, minutes: Int?, workerOnline: Bool) {
            if !workerOnline { self = .offline }
            else if let a = ahead, a > 0 { self = .ahead(a, minutes: minutes.flatMap { $0 > 0 ? $0 : nil }) }
            else if let m = minutes, m > 0 { self = .minutes(m) }
            else { self = .unknown }
        }
    }

    // MARK: words that differ

    /// A stretch of a sentence, and whether it is one of the words that differ.
    public struct Run: Equatable {
        public var text: String
        public var changed: Bool
        public init(_ text: String, _ changed: Bool) { self.text = text; self.changed = changed }
    }

    /// Each sentence with the words not all of them have marked. Punctuation is marked only when it is all that differs.
    public static func options(_ texts: [String]) -> [[Run]] {
        let toks = texts.map(LabMetrics.tokens)
        let r = marked(toks, punctuation: false)
        return r.contains { $0.contains(where: \.changed) } ? r : marked(toks, punctuation: true)
    }

    /// What was heard before and what is heard now, each with the words that changed marked.
    public static func change(_ before: String, _ after: String) -> (before: [Run], after: [Run]) {
        let r = options([before, after])
        return (r[0], r[1])
    }

    private static func marked(_ all: [[LabMetrics.Token]], punctuation: Bool) -> [[Run]] {
        // the words as written: “github” and “GitHub” are different answers here
        let keys = all.map { $0.map { $0.kind == .punct ? $0.key : $0.text } }
        return all.indices.map { i in
            var shared = Array(repeating: true, count: all[i].count)
            for j in all.indices where j != i {
                var same = Set<Int>()
                for op in LabMetrics.align(keys[i], keys[j]) { if case let .equal(a, _) = op { same.insert(a) } }
                for k in shared.indices where !same.contains(k) { shared[k] = false }
            }
            var runs: [Run] = []
            for (k, t) in all[i].enumerated() {
                let changed = !shared[k] && (punctuation || t.kind != .punct)
                if let l = runs.last, l.changed == changed {
                    runs[runs.count - 1].text += (t.space ? " " : "") + t.text
                } else {
                    // the space between a marked word and the one before it isn't marked
                    if t.space, !runs.isEmpty {
                        if changed { runs[runs.count - 1].text += " "; runs.append(Run(t.text, true)) } else { runs.append(Run(" " + t.text, false)) }
                    } else { runs.append(Run(t.text, changed)) }
                }
            }
            return runs
        }
    }

    // MARK: keys

    /// Whether a key of the cards' or the check's own acts. `repeating`: the key is held down — only moving on does that,
    /// an answer or a recording never. `onControl`: a button or the tabs have the keyboard (Full Keyboard Access): Space,
    /// ↩, Tab and the arrows are theirs then.
    public enum KeyUse: Equatable { case act, swallow, pass }
    public static func keyUse(movesOn: Bool, control: Bool, repeating: Bool, onControl: Bool) -> KeyUse {
        if onControl, control { return .pass }
        if repeating, !movesOn { return .swallow }
        return .act
    }

    // MARK: what happened

    public enum News: Equatable { case review(Int), ready(String), noGain(String), failed(String) }

    /// What to tell the user who isn't looking, between two statuses: one thing, and only once (the next status is
    /// compared with this one).
    public static func news(from old: Status?, to new: Status) -> News? {
        guard let old, let was = old.job else { return nil }
        if let j = new.job {
            if j.failed { return was.failed ? nil : .failed(j.error ?? "internal") }
            if j.state == "review", was.state != "review" { return .review(j.review) }
            return nil
        }
        // the model this training made (a cancelled one leaves none). Not "one the last status didn't have": while the
        // model is put together it is listed already, with the training still under way
        guard let m = new.models.first, m.created > was.created else { return nil }
        return m.ready ? .ready(m.id) : .noGain(m.id)
    }
}

extension PersonalModel.Job {
    init?(_ o: [String: Any]) {
        typealias P = PersonalModel
        guard let st = o["state"] as? String else { return nil }
        id = o["id"] as? String ?? ""
        state = st
        created = Date(timeIntervalSince1970: P.num(o["created"]) ?? 0)
        // a fraction; a service that counts in percent reads the same
        progress = P.num(o["progress"]).map { min(1, max(0, $0 > 1 ? $0 / 100 : $0)) }
        sent = P.num(o["sent"]) ?? 0
        total = P.num(o["total"]) ?? 0
        if let q = o["queue"] as? [String: Any] {
            ahead = P.num(q["ahead"]).map { Int($0) }
            minutes = P.whole(q["minutes"])
            workerOnline = q["worker_online"] as? Bool ?? true
        }
        review = Int(P.num(o["review"]) ?? 0)
        reviewUntil = P.num(o["review_until"]).map { Date(timeIntervalSince1970: $0) }
        error = o["error"] as? String
        speechMinutes = P.num(o["minutes"]) ?? 0
    }
}

extension PersonalModel.Model {
    init?(_ o: [String: Any]) {
        typealias P = PersonalModel
        guard let i = o["id"] as? String else { return nil }
        id = i
        created = Date(timeIntervalSince1970: P.num(o["created"]) ?? 0)
        base = o["base"] as? String ?? ""
        minutes = P.num(o["minutes"]) ?? 0
        ready = o["state"] as? String == "ready"
        active = o["active"] as? Bool ?? false
        let r = o["result"] as? [String: Any] ?? [:]
        tested = Int(P.num(r["tested"]) ?? 0)
        fixed = Int(P.num(r["fixed"]) ?? 0)
        broke = Int(P.num(r["broke"]) ?? 0)
    }
}

// MARK: - the dictations to choose from, the sentences to check, the cases

extension PersonalModel {
    /// `sources`: one app's dictations.
    public struct SourceApp: Equatable, Identifiable {
        public struct Take: Equatable, Identifiable {
            public var id: String, time: Date, text: String, seconds: Double
        }
        /// the bundle id, else the app's name: what personal_model_apps remembers
        public var id: String
        public var bundle: String?
        public var name: String
        /// newest first
        public var takes: [Take]
        public var seconds: Double { takes.reduce(0) { $0 + $1.seconds } }

        init?(_ o: [String: Any]) {
            bundle = o["bundle"] as? String
            name = o["app"] as? String ?? ""
            id = bundle.flatMap { $0.isEmpty ? nil : $0 } ?? name
            takes = (o["takes"] as? [[String: Any]] ?? []).compactMap { t in
                guard let i = t["id"] as? String else { return nil }
                return Take(id: i, time: (t["t"] as? String).flatMap { DictationEntry.iso.date(from: $0) } ?? Date(timeIntervalSince1970: 0),
                            text: t["text"] as? String ?? "", seconds: num(t["seconds"]) ?? 0)
            }.sorted { $0.time > $1.time }
            if takes.isEmpty { return nil }
        }
    }

    public static func sources(_ o: [String: Any]) -> [SourceApp] {
        (o["apps"] as? [[String: Any]] ?? []).compactMap { SourceApp($0) }
    }

    /// What “Choose Last Time's Apps” checks: all of each remembered app's dictations. Only when asked: new ones may hold
    /// what the user wouldn't send.
    public static func chosen(_ apps: [SourceApp], remembered: [String]) -> Set<String> {
        Set(apps.filter { remembered.contains($0.id) }.flatMap { $0.takes.map(\.id) })
    }

    /// The apps to remember: those with every dictation chosen. One the user left something out of isn't: next time it
    /// would bring back, unasked, the very dictation they kept out.
    public static func remember(_ apps: [SourceApp], chosen: Set<String>, before: [String]) -> [String] {
        let here = Set(apps.map(\.id))
        return before.filter { !here.contains($0) } + apps.filter { a in a.takes.allSatisfy { chosen.contains($0.id) } }.map(\.id)
    }

    public static func minutes(_ apps: [SourceApp], chosen: Set<String>) -> Double {
        apps.reduce(0) { $0 + $1.takes.reduce(0) { $0 + (chosen.contains($1.id) ? $1.seconds : 0) } } / 60
    }

    /// `cards`: one speaking card.
    public struct Card: Equatable, Identifiable {
        public var id: String, topic: String, say: String
        /// the sentence to read aloud (nil: a situation to talk about)
        public var read: String?
        /// recorded, this long
        public var seconds: Double?
        /// the recording, when the script names it
        public var audio: String?

        public init?(_ o: [String: Any]) {
            guard let i = o["id"] as? String, let s = o["say"] as? String else { return nil }
            id = i; say = s
            topic = o["topic"] as? String ?? ""
            read = (o["read"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            // used in an earlier training already: a fresh recording counts again
            seconds = o["used"] as? Bool == true ? nil : num(o["seconds"])
            audio = o["audio"] as? String
        }
    }

    /// Cards come in groups: a place to stop every couple of minutes.
    public static let cardGroup = 5

    /// The card after `i` is recorded: the next one that isn't yet (wrapping to ones skipped earlier); nil: all are.
    public static func nextCard(after i: Int, in cards: [Card]) -> Int? {
        let open = { (n: Int) in cards[n].seconds == nil }
        return ((i + 1)..<max(i + 1, cards.count)).first(where: open) ?? (0..<min(i, cards.count)).first(where: open)
    }

    /// `review`: one sentence to check.
    public struct ReviewItem: Equatable, Identifiable {
        public var id: String, audio: String, start: Double, end: Double
        public var options: [String]
        public init?(_ o: [String: Any]) {
            guard let a = o["audio"] as? String, let opts = o["options"] as? [String], !opts.isEmpty,
                  let i = (o["id"] as? String) ?? (o["id"] as? NSNumber)?.stringValue else { return nil }
            id = i; audio = a; options = opts
            start = num(o["start"]) ?? 0
            end = num(o["end"]) ?? 0
        }
    }

    /// Where an answer leads: the next sentence without one, after this one first; nil: every one has an answer.
    public static func nextItem(after i: Int, in items: [ReviewItem], answered: (String) -> Bool) -> Int? {
        let order = Array((i + 1)..<max(i + 1, items.count)) + Array(0..<min(i, items.count))
        return order.first { !answered(items[$0].id) }
    }

    public enum Answer: Equatable { case said(String), drop }

    /// `answer`'s body: only the sentences the user decided on. One never reached is left out, never guessed.
    public static func answers(_ items: [ReviewItem], _ a: [String: Answer]) -> [[String: Any]] {
        items.compactMap { i in
            switch a[i.id] {
            case .said(let s)?: return ["id": i.id, "said": s]
            case .drop?: return ["id": i.id, "drop": true]
            case nil: return nil
            }
        }
    }

    /// `cases`: a sentence it hears right now.
    public struct Case: Equatable {
        public var before: String, after: String, audio: String?
        public var start: Double, end: Double?
        public init?(_ o: [String: Any]) {
            guard let b = o["before"] as? String, let a = o["after"] as? String else { return nil }
            before = b; after = a
            audio = o["audio"] as? String
            start = num(o["start"]) ?? 0
            end = num(o["end"])
        }
    }
}

// MARK: - words

public enum PersonalModelText {
    private static func t(_ key: String, _ args: CVarArg...) -> String { Loc.format(Loc.string(key, table: "Dictation"), args) }

    /// "25 min", "2 hr", "2 hr 10 min"
    public static func duration(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return t("dictation.personal.duration.min", m) }
        return m == 0 ? t("dictation.personal.duration.hr", h) : t("dictation.personal.duration.hr_min", h, m)
    }

    /// Why a training didn't finish, or wasn't taken: one sentence per code.
    public static func failure(_ code: String) -> String {
        switch code {
        case "worker_lost": return t("dictation.personal.error.worker_lost")
        case "worker_offline": return t("dictation.personal.error.worker_offline")
        case "upload_incomplete": return t("dictation.personal.error.upload_incomplete")
        case "expired": return t("dictation.personal.error.expired")
        case "no_speech": return t("dictation.personal.error.no_speech")
        case "too_little": return t("dictation.personal.error.too_little")
        case "labeling_failed": return t("dictation.personal.error.labeling_failed")
        case "bad_bundle": return t("dictation.personal.error.bad_bundle")
        case "monthly_limit": return t("dictation.personal.error.monthly_limit")
        case "too_large": return t("dictation.personal.error.too_large")
        case "bad_email": return t("dictation.personal.error.bad_email")
        case "one_at_a_time": return t("dictation.personal.error.one_at_a_time")
        default: return t("dictation.personal.error.internal")
        }
    }

    /// What stands in the way of the next step for now; it is tried again by itself. nil: nothing worth saying.
    public static func trouble(_ code: String) -> String? {
        switch code {
        case "busy": return nil
        case "network": return t("dictation.personal.trouble.network")
        case "full": return t("dictation.personal.trouble.full")
        case "disk": return t("dictation.personal.trouble.disk")
        case "no_base": return t("dictation.personal.trouble.no_base")
        default: return t("dictation.personal.trouble.server")
        }
    }

    /// Something the user just asked for (use, delete, a card saved…) that didn't work.
    public static func action(_ code: String) -> String {
        switch code {
        case "network": return t("dictation.personal.action.network")
        case "disk": return t("dictation.personal.trouble.disk")
        case "no_base": return t("dictation.personal.trouble.no_base")
        case "too_little": return t("dictation.personal.error.too_little")
        default: return t("dictation.personal.action.failed")
        }
    }
}
