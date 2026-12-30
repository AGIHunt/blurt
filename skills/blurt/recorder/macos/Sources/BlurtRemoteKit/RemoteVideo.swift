// The screen, as a stream of small datagrams (docs/design/remote.md §Screen). A frame is cut into pieces that each fit a Wi-Fi
// packet. UDP, not TCP: a late frame is worth nothing, and nothing must wait behind one. A frame missing a piece is dropped;
// the frames after it can't be decoded either, so the phone asks for a keyframe and waits for it.
import Foundation

/// A part of the source, 0…1. The phone decides what's in view; the Mac sends that part, and says with each frame which part it is.
public struct RemoteCrop: Codable, Hashable, Sendable {
    public var x: Float, y: Float, w: Float, h: Float
    public init(x: Float, y: Float, w: Float, h: Float) { self.x = x; self.y = y; self.w = w; self.h = h }
    public static let whole = RemoteCrop(x: 0, y: 0, w: 1, h: 1)

    public static func centered(zoom: Float) -> RemoteCrop {
        let s = 1 / max(1, zoom)
        return RemoteCrop(x: (1 - s) / 2, y: (1 - s) / 2, w: s, h: s)
    }

    /// Inside the source and not absurdly small, whatever arrived.
    public var valid: RemoteCrop {
        guard [x, y, w, h].allSatisfy(\.isFinite) else { return .whole }
        let w = min(1, max(0.1, self.w)), h = min(1, max(0.1, self.h))
        return RemoteCrop(x: min(1 - w, max(0, x)), y: min(1 - h, max(0, y)), w: w, h: h)
    }
}

public struct RemoteScreenRequest: Codable, Hashable, Sendable {
    /// "display": the screen with the pointer. "window": the window titled "Blurt Screen Test".
    public var target: String
    public var crop: RemoteCrop
    public var width: Int
    public var height: Int
    public var bitrate: Int
    public var fps: Int
    /// what the phone can decode, best first: "hevc", "h264". nil = HEVC only (phones before 1.0.15). The host picks the first it can
    /// encode in hardware and says which in ToPhone.screenView. A keyframe's parameter sets are VPS, SPS, PPS for HEVC and SPS, PPS for H.264.
    public var codecs: [String]?
    /// a RemoteDisplay id to show; nil = the display the pointer is on, following it from display to display (the default)
    public var display: String?
    /// what this phone can do to repair the stream (RemoteVideoFeature: "nack", "ltr", "fec"); nil = none (phones before 1.0.15). The host
    /// says which it uses in ToPhone.screenView (docs/design/remote-realtime.md)
    public var features: [String]?
    /// a viewer's window, in pixels: the most the picture needs, whatever `width` and `height` say (docs/design/remote-desktop-viewer.md).
    /// nil from phones
    public var window: RemotePixelSize?
    public init(target: String, crop: RemoteCrop = .whole, width: Int, height: Int, bitrate: Int, fps: Int = 60, codecs: [String]? = RemoteVideoCodec.decodable,
                display: String? = nil, features: [String]? = nil, window: RemotePixelSize? = nil) {
        self.target = target; self.crop = crop; self.width = width; self.height = height; self.bitrate = bitrate; self.fps = fps; self.codecs = codecs
        self.display = display; self.features = features; self.window = window
    }

    /// The box the picture is fitted into: the one asked for, no larger than a viewer's window.
    public var box: (width: Int, height: Int) {
        guard let w = window, w.width > 0, w.height > 0 else { return (width, height) }
        return (min(width, w.width), min(height, w.height))
    }
}

public struct RemotePixelSize: Codable, Hashable, Sendable {
    public var width: Int
    public var height: Int
    public init(width: Int, height: Int) { self.width = width; self.height = height }
}

public enum RemoteVideoCodec {
    public static let hevc = "hevc"
    public static let h264 = "h264"
    /// what an Apple phone asks for: both decode in hardware
    public static let decodable = [hevc, h264]
}

/// What the phone got since its last report.
public struct RemoteScreenReport: Codable, Hashable, Sendable {
    public var frames: Int
    /// frames that never arrived whole
    public var lost: Int
    /// seconds, the last ping's round trip
    public var rtt: Double?
    /// bytes of picture since this stream began
    public var received: Int
    public init(frames: Int, lost: Int, rtt: Double?, received: Int) { self.frames = frames; self.lost = lost; self.rtt = rtt; self.received = received }
}

/// How much to send, from what the network lets through. The phone's request is the ceiling, set by what it's on and what the user chose.
/// Away from home it starts at half and climbs. Down fast when frames pile up on the way or are lost in numbers; then to a little under what's
/// really getting through, and no further while the queue drains. One lost frame on Wi-Fi says nothing: it's counted over a few seconds. Back up
/// slowly, and only while the picture actually uses what it has: a still screen proves nothing about the network. So a rate that fell
/// would stay where it fell for as long as the screen was read, and the next scroll began soft and slow however good the network had
/// become. A still picture's resends (RemoteSharpen) are the one thing sent then, so they find out: while there is room above the rate
/// they go half as fast again (`probe`, the encoder's rate with them), and if all of that arrives with no sign of trouble, the network
/// carries it, and the rate goes to nine tenths of the rate they really went at. If it doesn't, that is the answer too: nothing is cut
/// for a question, and none is asked again for a while.
/// Home Wi-Fi's round trip swings too (AirDrop's radio, a phone saving power), and a screen that is read sends next to nothing: a long
/// round trip then is no queue of the picture's making. What a stall holds back arrives a report later; what a queue holds back doesn't.
/// So it takes two long ones in a row with less arriving than went over three reports, or four in a row with the rate in use (a queue that
/// stands still) (2026-12-28, remote-realtime.md §12). A rate that fell climbs fast up to what arrived in the last minute, and slowly
/// past it.
/// Each frame must be worth sending: with little to spend there are fewer of them, because on a screen text that can be read matters
/// more than motion.
public struct RemoteRate: Equatable, Sendable {
    public let cap: Int
    public let fpsCap: Int
    public private(set) var bitrate: Int
    public private(set) var fps: Int
    private var calm = 0
    private var longRTTs = 0
    private var bestRTT = Double.infinity
    /// reports to let a cut take effect before judging it
    private var wait = 0
    /// where trouble last began, and how long ago: no use climbing straight back into it
    private var troubleAt = Int.max, sinceTrouble = 0
    /// the last few reports: frames, lost
    private var recent: [(Int, Int)] = []
    /// the last three reports: bits a second sent and delivered
    private var ways: [(sent: Int, delivered: Int)] = []
    /// what arrived in each calm report of the last minute, bits a second: the network carried that much
    private var arrived: [Int] = []
    /// reports since resends that went faster than the rate met trouble: none go faster again until `patience`
    private var sinceProbe = RemoteRate.patience + 1

    private static let window = 5
    /// reports before trying past where trouble began
    private static let patience = 30
    /// reports for which what arrived says what the network carries
    private static let memory = 60
    private static let bitsPerFrame = 30_000

    public init(bitrate: Int, fps: Int, away: Bool = false) {
        cap = bitrate; fpsCap = fps
        self.bitrate = away ? bitrate / 2 : bitrate
        self.fps = Self.frames(self.bitrate, cap: fps)
    }

    public static func == (a: RemoteRate, b: RemoteRate) -> Bool { a.cap == b.cap && a.bitrate == b.bitrate && a.fps == b.fps }

    public var floor: Int { min(cap, 200_000) }

    /// as far up as it may go: the phone's ceiling, or a little under where trouble last began
    private var ceiling: Int { min(cap, troubleAt == Int.max ? cap : troubleAt * 9 / 10) }

    /// The rate a still picture's resends go at: the bitrate, or half as much again while there is room above it that nothing has tried.
    public var probe: Int { bitrate < ceiling && sinceProbe > Self.patience ? min(ceiling, bitrate * 3 / 2) : bitrate }

    private static func frames(_ bitrate: Int, cap: Int) -> Int { min(cap, max(10, bitrate / bitsPerFrame)) }

    /// One report's worth. `busy`: frames skipped because the way out was full. `backedUp`: more on its way than should be. `sent`, `delivered`:
    /// bits a second out of here and into the phone. `probed`: since the last report a still picture's resends went faster than the rate,
    /// at this many bits a second while they went (RemoteProbe). True if anything changed.
    public mutating func update(frames: Int, lost: Int, busy: Int, backedUp: Bool = false, rtt: Double?, sent: Int, delivered: Int = 0,
                                probed: Int? = nil) -> Bool {
        let before = (bitrate, fps)
        if let rtt, rtt > 0 { bestRTT = min(bestRTT, rtt) }
        recent.append((frames, lost))
        if recent.count > Self.window { recent.removeFirst() }
        let seen = recent.reduce(0) { $0 + $1.0 }, missing = recent.reduce(0) { $0 + $1.1 }
        // a round trip well over the best counts only once it lasts: a phone's hotspot or a relay swings by a few hundred ms on its
        // own, and taking each swing for a queue brought the picture down to 200 kbps at 10 frames with nothing lost (2026-11-20). With
        // less arriving than went it is a queue at the second (a rate left past what the network carries otherwise stayed there), but over
        // three reports: what a stall held back in one comes in the next. With everything arriving, a queue that stands still takes four, and
        // only with half the rate in use: less than that doesn't fill a network that carried the rate. With an eighth of it or less going
        // there is nothing to judge by, and nothing a cut would relieve: a phone whose radio sleeps between two frames answers late, and
        // Wi-Fi that stands still for a third of a second loses whatever few frames were on their way.
        let longer = rtt.map { $0 > bestRTT * 3 + 0.1 } ?? false
        longRTTs = longer ? longRTTs + 1 : 0
        ways.append((sent, delivered))
        if ways.count > 3 { ways.removeFirst() }
        let went = ways.reduce(0) { $0 + $1.sent }, came = ways.reduce(0) { $0 + $1.delivered }
        let enough = went / ways.count >= max(floor, bitrate / 8)
        let short = delivered * 10 < sent * 9 && came * 10 < went * 9 && enough
        let queued = longRTTs >= 2 && (short || (longRTTs >= 4 && sent >= bitrate / 2))
            // a question nothing is cut for: any doubt is a no
            || probed != nil && longer && (longRTTs >= 2 || delivered * 10 < sent * 9)
        let lossy = missing >= 2 && missing * 20 >= seen + missing
        sinceTrouble += 1
        if sinceTrouble > Self.patience { troubleAt = Int.max }
        if wait > 0 { wait -= 1 }
        if sinceProbe <= Self.patience { sinceProbe += 1 }
        if busy >= 3 || backedUp || lossy || queued {
            calm = 0
            if lossy { recent = [] }        // each loss is answered once
            if probed != nil {
                // more than the rate was sent to see if it would arrive, and this is the answer: the rate stays, and nothing asks again soon
                sinceProbe = 0
            } else if wait == 0, enough || busy >= 3 || backedUp, delivered == 0 || bitrate * 100 > delivered * 85 {
                // (already under what's arriving: what's queued is draining)
                troubleAt = bitrate
                sinceTrouble = 0
                var next = bitrate * 7 / 10
                if delivered > 0 { next = min(next, Swift.max(delivered * 85 / 100, bitrate / 2)) }
                bitrate = Swift.max(floor, next)
                wait = 2
            }
        } else if !longer {     // (a swing, or a queue not yet known for one: no cut, and no climb)
            calm += 1
            arrived.append(min(sent, delivered))
            if arrived.count > Self.memory { arrived.removeFirst() }
            let carried = min(ceiling, arrived.max() ?? 0)
            if let probed, probed * 9 / 10 > bitrate, bitrate < ceiling, delivered * 10 >= sent * 9 {
                // faster than the rate, all of it arrived, nothing queued: the network carries that much
                calm = 0
                bitrate = min(ceiling, probed * 9 / 10)
            } else if bitrate < carried, sent * 10 >= bitrate * 6 {
                // this much got through a moment ago
                calm = 0
                bitrate = min(carried, bitrate * 2)
            } else if calm >= 3, bitrate < ceiling, sent * 10 >= bitrate * 6 {
                calm = 0
                bitrate = min(ceiling, bitrate * 5 / 4)
            }
        }
        fps = Self.frames(bitrate, cap: fpsCap)
        return before != (bitrate, fps)
    }
}

/// How fast a still picture's resends really went while they went faster than the rate (RemoteRate.probe): their bytes over the time
/// each was given to get through. Short of the pace when resends were small or the encoder dropped some, and never more than it, so
/// what it says the network carried, the network carried.
public struct RemoteProbe: Equatable, Sendable {
    private var bytes = 0, time = 0.0
    public init() {}

    /// A resend of this size went, and the next waits this long for it.
    public mutating func sent(bytes b: Int, wait: Double) {
        bytes += b
        time += wait
    }

    /// Bits a second, once there is enough to say (0.3 s of it); nil before. Taking it starts over.
    public mutating func take() -> Int? {
        defer { self = RemoteProbe() }
        return time >= 0.3 ? Int(Double(bytes) * 8 / time) : nil
    }
}

/// A still picture, made sharp. While the screen moves the encoder spends what the rate allows and text comes out soft; when it stops, the
/// same frame goes again with the encoder's quantiser held under a ceiling that comes down step by step to `sharp`, where text reads as it
/// does on the screen itself. Sending it again a fixed number of times (eight, before 1.0.17) left dense text soft on anything under a few
/// Mbps: each resend got one frame's share of the rate, and the count ran out first (docs/design/remote-realtime.md §Sharpening).
/// A step is sized by what the last one cost, so no resend is much more than 0.4 s of the rate, and each waits until the one before has had
/// time to get through: the picture never takes more than the rate, and a key pressed meanwhile isn't far behind it in the relay's stream.
public struct RemoteSharpen: Equatable, Sendable {
    /// the quantiser at which a screen of 13 pt text is the source's equal by eye (HEVC and H.264 count alike)
    public static let sharp = 22
    static let first = 40
    /// tries for one picture, the ones the rate control dropped included (at 700 kbps: 8 that went and 22 dropped, measured)
    static let most = 80

    public private(set) var done = false
    private var cap = first, step = 4, tries = 0, due = 0.0

    public init() {}

    /// The picture changed, or what the phone has of it did (a keyframe, a refresh): from the top.
    public mutating func again() { self = RemoteSharpen() }

    /// A frame of the screen itself went, this large. A real screen is seldom quite still: a caret blinks, a spinner turns, a clock
    /// ticks, and each is a frame of a few hundred bytes that leaves the text around it as it was. Those change nothing here. If
    /// they did (they did, for a day), a blinking caret started the steps over twice a second: never sharp, and tens of KB each
    /// time on a screen that should cost nothing. A frame of half the rate's share or more (3 KB at least) is the picture really
    /// changing, soft again where it changed: from the top. True if it was.
    @discardableResult
    public mutating func moved(bytes: Int, bitrate: Int, fps: Int) -> Bool {
        guard bytes >= max(3_000, bitrate / 8 / max(fps, 1) / 2) else { return false }
        again()
        return true
    }

    /// The quantiser ceiling for a resend now; nil: not yet, or done. `capped` false: this encoder takes no ceiling, so it's eight plain
    /// resends as before (51: no ceiling).
    public mutating func next(now: Double, capped: Bool = true) -> Int? {
        guard !done, now >= due else { return nil }
        tries += 1
        guard tries <= Self.most else { done = true; return nil }
        due = now + 0.2     // until it's back from the encoder; one the rate control dropped goes again then
        guard capped else {
            if tries >= 8 { done = true }
            return 51
        }
        return cap
    }

    /// The resend made under `cap` went, this large. `bitrate`: what a step may cost is measured against it. `pace`: the rate the resends
    /// go at, bits a second: the bitrate, or more while they also find out what the network carries (RemoteRate.probe).
    /// Returns how long the next one waits for this one to get through (0 for a resend that isn't this picture's).
    @discardableResult
    public mutating func sent(cap sentCap: Int, bytes: Int, bitrate: Int, pace: Int? = nil, now: Double) -> Double {
        guard !done, tries > 0, sentCap == cap else { return 0 }
        let wait = max(0.1, Double(bytes) * 8 / Double(max(pace ?? bitrate, 1)))
        if cap <= Self.sharp { done = true; return wait }
        let budget = bitrate / 20       // 0.4 s of the rate, in bytes
        if bytes > budget { step = max(1, step / 2) } else if bytes < budget / 3 { step = min(8, step + 2) }
        cap = max(Self.sharp, cap - step)
        due = now + wait
        return wait
    }
}

public struct RemoteVideoPacket: Equatable, Sendable {
    public static let headerSize = 17
    public static let payloadSize = 1180

    public var frame: UInt32
    /// 0..<count: a piece of the frame. count...: a parity piece (RemoteVideoFEC), only to a phone that asked for "fec"
    public var index: UInt16
    public var count: UInt16
    public var keyframe: Bool
    /// decodable from references the phone has acknowledged, after a loss (bit 1 of the flags byte; only to a phone that asked for "ltr")
    public var refresh = false
    /// the phone acknowledges this frame once it's decoded: the host may refer back to it after a loss (bit 2; "ltr" only)
    public var ackRequested = false
    /// when the Mac composed it, on the Mac's clock
    public var captured: Double
    public var payload: Data

    public init(frame: UInt32, index: UInt16, count: UInt16, keyframe: Bool, refresh: Bool = false, ackRequested: Bool = false, captured: Double, payload: Data) {
        self.frame = frame; self.index = index; self.count = count; self.keyframe = keyframe; self.refresh = refresh; self.ackRequested = ackRequested
        self.captured = captured; self.payload = payload
    }

    public var isParity: Bool { index >= count }

    /// The ninth byte: bit 0 keyframe, bit 1 refresh, bit 2 acknowledge. A phone before 1.0.15 reads keyframe as "== 1" and is never sent the others.
    public var flags: UInt8 { (keyframe ? 1 : 0) | (refresh ? 2 : 0) | (ackRequested ? 4 : 0) }

    public func encoded() -> Data {
        var d = Data(capacity: Self.headerSize + payload.count)
        withUnsafeBytes(of: frame.bigEndian) { d.append(contentsOf: $0) }
        withUnsafeBytes(of: index.bigEndian) { d.append(contentsOf: $0) }
        withUnsafeBytes(of: count.bigEndian) { d.append(contentsOf: $0) }
        d.append(flags)
        withUnsafeBytes(of: captured.bitPattern.bigEndian) { d.append(contentsOf: $0) }
        d.append(payload)
        return d
    }

    public init?(_ d: Data) {
        guard d.count >= Self.headerSize else { return nil }
        let b = [UInt8](d.prefix(Self.headerSize))
        frame = b[0..<4].reduce(0) { $0 << 8 | UInt32($1) }
        index = b[4..<6].reduce(0) { $0 << 8 | UInt16($1) }
        count = b[6..<8].reduce(0) { $0 << 8 | UInt16($1) }
        keyframe = b[8] & 1 != 0
        refresh = b[8] & 2 != 0
        ackRequested = b[8] & 4 != 0
        captured = Double(bitPattern: b[9..<17].reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
        payload = Data(d.dropFirst(Self.headerSize))
        guard count > 0, Int(index) < Int(count) + RemoteVideoFEC.maxParity else { return nil }
    }

    /// One encoded frame, in pieces.
    public static func split(_ data: Data, frame: UInt32, keyframe: Bool, refresh: Bool = false, ackRequested: Bool = false, captured: Double,
                             payload size: Int = payloadSize) -> [RemoteVideoPacket] {
        let count = max(1, (data.count + size - 1) / size)
        return (0..<count).map { i in
            let start = data.startIndex + i * size
            let end = min(start + size, data.endIndex)
            return RemoteVideoPacket(frame: frame, index: UInt16(i), count: UInt16(count), keyframe: keyframe, refresh: refresh, ackRequested: ackRequested,
                                     captured: captured, payload: Data(data[start..<end]))
        }
    }
}

/// Pieces in, whole frames out, in order, and never a frame the decoder couldn't use.
public struct RemoteVideoAssembler {
    public struct Frame: Equatable {
        public let data: Data
        public let keyframe: Bool
        public let captured: Double
        public let id: UInt32
        public var refresh = false
        public var ackRequested = false
        /// when its first and last pieces arrived, on the phone's clock (0 when not measured)
        public var firstAt = 0.0, lastAt = 0.0
        public init(data: Data, keyframe: Bool, captured: Double, id: UInt32, refresh: Bool = false, ackRequested: Bool = false) {
            self.data = data; self.keyframe = keyframe; self.captured = captured; self.id = id; self.refresh = refresh; self.ackRequested = ackRequested
        }
    }

    private var current: UInt32?
    private var pieces: [UInt16: Data] = [:]
    private var total: UInt16 = 0
    private var key = false
    private var captured = 0.0
    private var lastDone: UInt32?
    /// a frame was lost: nothing can be decoded until the next keyframe
    public private(set) var waitingForKey = true
    public private(set) var dropped = 0
    public init() {}

    /// A frame, if this piece finished one.
    public mutating func add(_ p: RemoteVideoPacket) -> Frame? {
        if p.isParity { return nil }                            // only RemoteVideoReceiver uses them
        if let l = lastDone, p.frame <= l { return nil }        // late
        if current != p.frame {
            if let c = current, p.frame < c { return nil }      // late, and a newer one has begun
            if current != nil { dropped += 1; waitingForKey = true; noted = true }   // the frame before never finished
            current = p.frame
            pieces = [:]
            total = p.count
            key = p.keyframe
            captured = p.captured
        }
        pieces[p.index] = p.payload
        guard pieces.count == Int(total) else { return nil }
        var data = Data()
        for i in 0..<total { data.append(pieces[i] ?? Data()) }
        lastDone = p.frame
        current = nil
        pieces = [:]
        if let previous = lastComplete, p.frame != previous &+ 1 {
            waitingForKey = true
            if !noted { dropped += 1 }
        }
        noted = false
        lastComplete = p.frame
        if key { waitingForKey = false }
        return waitingForKey ? nil : Frame(data: data, keyframe: key, captured: captured, id: p.frame)
    }
    private var lastComplete: UInt32?
    /// the gap ahead of this frame has been counted
    private var noted = false
}

/// The part of the source this frame shows, then the keyframe's parameter sets (count, then each with a 2-byte length), then its picture.
public enum RemoteVideoPayload {
    public static func pack(crop: RemoteCrop, parameterSets: [Data], picture: Data) -> Data {
        var d = Data()
        for v in [crop.x, crop.y, crop.w, crop.h] { withUnsafeBytes(of: v.bitPattern.littleEndian) { d.append(contentsOf: $0) } }
        d.append(UInt8(parameterSets.count))
        for p in parameterSets {
            d.append(UInt8(p.count >> 8)); d.append(UInt8(p.count & 255))
            d.append(p)
        }
        d.append(picture)
        return d
    }

    public static func unpack(_ d: Data) -> (crop: RemoteCrop, parameterSets: [Data], picture: Data)? {
        guard d.count >= 17 else { return nil }
        let head = [UInt8](d.prefix(16))
        func f(_ i: Int) -> Float {
            Float(bitPattern: UInt32(head[i]) | UInt32(head[i + 1]) << 8 | UInt32(head[i + 2]) << 16 | UInt32(head[i + 3]) << 24)
        }
        let crop = RemoteCrop(x: f(0), y: f(4), w: f(8), h: f(12)).valid
        let n = d[d.startIndex + 16]
        var at = d.startIndex + 17
        var sets: [Data] = []
        for _ in 0..<n {
            guard at + 2 <= d.endIndex else { return nil }
            let len = Int(d[at]) << 8 | Int(d[at + 1])
            at += 2
            guard at + len <= d.endIndex else { return nil }
            sets.append(Data(d[at..<at + len]))
            at += len
        }
        return (crop, sets, Data(d[at...]))
    }
}
