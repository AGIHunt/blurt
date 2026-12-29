// How long the text may keep the user waiting after the stop (docs/design/dictation.md §The slowest takes). Each step
// had a limit of its own (a load 12 s, polish 3 s a window, structuring 10 s) and nothing limited the sum: takes of
// 5–8 s, now and then 20. These are the limits of the whole: what is there by then is typed. Pure: DictationHurryTests.
import Foundation

public struct DictationHurry: Equatable, Sendable {
    /// the words are in, polish isn't: typed with what polish finished (s after the stop)
    public var type = 3.0
    /// words that came late still get this long to be polished
    public var grace = 1.0
    /// the least the words get to be polished (`grace`, or the Polish time limit when that was raised)
    var hold = 1.0
    /// recognition still isn't done: macOS's recogniser starts on what is missing…
    public var standby = 2.0
    /// …and its words are typed if the speech model hasn't answered by then
    public var standbyType = 3.5

    public init() {}

    /// The limits of one take. `limit`: record.dictation.type_by_ms (nil: the default). `listAsked`: the user asked for
    /// Structured by hand — the layout is what they wait for. `cloud`: polish is a request to a service, over the whole
    /// take at once, and grows with it (DeepSeek: ~4 ms a character). `polish`: the Polish time limit set in Settings (nil:
    /// not set) — someone on a slow service who raised it waits that long; this limit never cuts it short (#181).
    /// `extraASR`: extra seconds for local secondary and/or parallel tertiary ASR before polish starts, so polish is never
    /// aborted mid-flight at the default 3 s.
    public init(limit: Double? = nil, listAsked: Bool, cloud: Bool, seconds: Double, polish: Double? = nil, extraASR: Double = 0) {
        if let l = limit { type = l }
        if listAsked { type += 1.5 }
        if extraASR > 0 { type += extraASR }
        // ~4 characters a second of speech
        if cloud {
            type += min(1.5, max(0, seconds - 50) * 4 * 0.004)
            grace = max(grace, 1.5)
        }
        hold = min(grace, type)
        // counted from the words, as the request's own limit is: with a local model beside a slow service, its answer
        // comes at that limit, and this one a moment before it would type the words as heard
        if let p = polish, p > type { type = p; hold = p + 0.5 }
    }

    public enum Step: Equatable, Sendable { case wait, startStandby, typeStandby, type }

    /// What to do now. `wordsIn`: seconds since the last of the words came (nil: not yet); `standby`: macOS's recogniser
    /// on the missing part (nil: it can't be asked, or wasn't yet when `canStandby`).
    public func step(sinceStop t: Double, wordsIn: Double?, canStandby: Bool, standbyAsked: Bool, standbyIn: Bool) -> Step {
        if let w = wordsIn { return t >= type && w >= hold ? .type : .wait }
        if canStandby, !standbyAsked, t >= standby { return .startStandby }
        if standbyIn, t >= standbyType { return .typeStandby }
        return .wait
    }
}

/// The Mac as a take found it: what the timings alone can't explain afterwards (the 20-second takes of 2026-11-23 had
/// warm models and no record of what else ran). Numbers only; kept on the take's history line as `machine`.
public struct DictationMachine: Equatable, Hashable, Sendable {
    /// the share of memory macOS can still hand out (kern.memorystatus_level, 0–100), its pressure level (1 normal, 2
    /// warning, 4 critical), swap in use (MB)
    public var memory: Int?
    public var pressure: Int?
    public var swapMB: Int?
    /// the 1-minute load average over the cores
    public var load: Double?
    /// ProcessInfo.thermalState (0 nominal … 3 critical), Low Power Mode
    public var thermal: Int?
    public var lowPower: Bool?
    /// seconds since the last take, and whether each model server was up at the key-down
    public var idle: Int?
    public var asrWarm: Bool?
    public var polishWarm: Bool?

    public init() {}

    public init?(json o: [String: Any]?) {
        guard let o else { return nil }
        func n(_ k: String) -> Int? { (o[k] as? NSNumber)?.intValue }
        memory = n("memory"); pressure = n("pressure"); swapMB = n("swap_mb"); thermal = n("thermal"); idle = n("idle_s")
        load = (o["load"] as? NSNumber)?.doubleValue
        lowPower = o["low_power"] as? Bool; asrWarm = o["asr_warm"] as? Bool; polishWarm = o["polish_warm"] as? Bool
    }

    public var json: [String: Any] {
        var o: [String: Any] = [:]
        o["memory"] = memory; o["pressure"] = pressure; o["swap_mb"] = swapMB; o["thermal"] = thermal; o["idle_s"] = idle
        o["load"] = load.map { ($0 * 100).rounded() / 100 }
        o["low_power"] = lowPower; o["asr_warm"] = asrWarm; o["polish_warm"] = polishWarm
        return o
    }

    /// Read now (a few system calls, microseconds).
    public static func now() -> DictationMachine {
        var m = DictationMachine()
        func int(_ name: String) -> Int? {
            var v: Int32 = 0, n = MemoryLayout<Int32>.size
            return sysctlbyname(name, &v, &n, nil, 0) == 0 ? Int(v) : nil
        }
        m.memory = int("kern.memorystatus_level")
        m.pressure = int("kern.memorystatus_vm_pressure_level")
        var sw = xsw_usage(), n = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &sw, &n, nil, 0) == 0 { m.swapMB = Int(sw.xsu_used / 1_048_576) }
        var l = [Double](repeating: 0, count: 1)
        let p = ProcessInfo.processInfo
        if getloadavg(&l, 1) == 1 { m.load = l[0] / Double(max(1, p.activeProcessorCount)) }
        m.thermal = p.thermalState.rawValue
        m.lowPower = p.isLowPowerModeEnabled
        return m
    }
}
