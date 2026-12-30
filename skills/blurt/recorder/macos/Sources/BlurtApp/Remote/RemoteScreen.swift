// The Mac's screen, to the phone (docs/design/remote.md §Screen). ScreenCaptureKit → VideoToolbox HEVC, low latency, no frame
// reordering → datagrams. Off unless the phone asks, and nothing is captured while off. Nothing here is written to disk.
//
//  • the pointer isn't in the video. Its position goes separately, 60 times a second, and the phone draws it, so it's never a frame
//    late; its shape goes when it changes.
//  • it spends only what the network carries (RemoteRate), and when the picture stops moving it sends the same frame again with the
//    encoder held to a finer and finer quantiser, down to one where text is as sharp as the screen's (RemoteSharpen), each resend waiting
//    for the last to get through. So text is crisp while it's read, at a rate a phone's data plan can stand, and a still screen then
//    costs nothing at all.
//  • the phone owns the view. It moves the picture it already has at once, and asks for that part of the screen when it can; the output
//    stays the same size, so the closer the view, the sharper. Each frame says which part it shows, so the phone can place it exactly
//    and the picture never jumps. Nothing on the Mac changes.
//  • one display at a time (docs/design/remote.md §Several displays): the one the pointer is on, following it across once it has
//    really crossed (RemoteDisplayFollow), or the one the phone pinned. A switch changes the running stream's filter rather than
//    starting another, with an encoder of the new display's shape and a keyframe.
import AppKit
import BlurtCore
import BlurtRemoteKit
import CoreMedia
import CryptoKit
import ScreenCaptureKit
import VideoToolbox

final class RemoteScreen: NSObject, SCStreamOutput, SCStreamDelegate {
    private let q = DispatchQueue(label: "blurt.remote.screen", qos: .userInteractive)
    /// ScreenCaptureKit hands frames over here, not on `q`. Its receiving source drains every frame waiting before it returns, so on `q`
    /// a still screen arriving at full rate, each frame compared with the last, kept `q` busy for minutes: no frame encoded, and `stop()`
    /// waiting on it held the server's queue too, so no phone could get in (docs/design/remote-realtime.md §A picture that stopped).
    /// Only the newest frame waits for `q`, one hand-over at a time.
    private let frames = DispatchQueue(label: "blurt.remote.screen.frames", qos: .userInteractive)
    /// guards what both queues and `stop()` touch: the frame waiting for `q`, and the stream to stop without waiting for `q`
    private let gate = NSLock()
    private var waiting: CMSampleBuffer?
    private var handOverQueued = false
    private var gateStopped = false
    private var liveStream: SCStream?
    /// frames with nothing new, and frames a newer one replaced before `q` took it: counted as skipped
    private var gateSkips = 0
    private let channel: RemoteChannel
    private var stream: SCStream?
    private var session: VTCompressionSession?
    /// across restarts of the stream, so a late piece of the last one can't pass for a frame of this one
    private static var frameID: UInt32 = 0
    private var wantKey = true
    private var parameterSets: [Data] = []
    private var running = false

    // measurements
    private var encoded = 0, bytes = 0, encodeMs = 0.0, statsSince = CACurrentMediaTime(), keyframes = 0, skipped = 0

    init(channel: RemoteChannel) { self.channel = channel }

    private var source = CGRect.zero {      // on the desktop, in points
        didSet { let s = source; gate.withLock { gateSource = s } }
    }
    /// `source`, for `pointerTo` on the phone's queue: placing the pointer mustn't wait for `q`
    private var gateSource = CGRect.zero
    private var crop = RemoteCrop.whole
    /// what frames show. ScreenCaptureKit doesn't say which frame a change landed on: while one is under way frames can't be labelled, so
    /// they wait, and the latest goes when it's done, with the new label. On a still screen that's the only frame there is.
    private var frameCrop = RemoteCrop.whole
    private var cropsUnderWay = 0
    private var heldImage: (image: CVImageBuffer, pts: CMTime)?
    private var config: SCStreamConfiguration?
    private var ticker: DispatchSourceTimer?
    private var lastCursor = CGPoint(x: -1, y: -1)
    private var lastCursorSeq: UInt32?
    private var lastShape: Int?
    private var tick = 0
    private var relayed = false
    private var stopped = false
    private var requestedCrop: RemoteCrop?
    private var lastImage: CVImageBuffer?
    private var lastImageCrop = RemoteCrop.whole
    private var lastPTS = CMTime.zero
    private var lastFrameAt = 0.0
    /// when the picture last really changed (RemoteSharpen.moved): sharpening waits for it to have settled, not for a screen with
    /// nothing at all moving on it, which a real one seldom is
    private var lastBusyAt = 0.0
    private var lastEncodedAt = 0.0
    private var rate = RemoteRate(bitrate: 12_000_000, fps: 60)
    /// frames skipped because the socket was full, and bytes sent, since the phone's last report
    private var busySkips = 0, reportBytes = 0, reportSince = CACurrentMediaTime()
    /// a still picture's resends that went faster than the rate since the phone's last report, to find out what the network carries
    private var probe = RemoteProbe()
    /// the rate the encoder is set to: the bitrate, or the faster pace of those resends while they go
    private var encoderRate = 0
    /// bytes of picture sent, and the phone's last word on what it has. In a TCP stream the gap is what's queued somewhere on the way
    private var sentTotal = 0, receivedTotal = 0, lastReportAt = 0.0
    /// the still frame sent again, step by step, until it's sharp
    private var sharpen = RemoteSharpen()
    /// the encoder's quantiser ceiling as last set (51: none), and whether this encoder takes one
    private var encoderCap = 51, capWorks = true
    private var idlePace = false
    private var lastKeyAt = 0.0, lastKeyAnswered = 0.0
    /// `sentTotal` at the end of the last keyframe: until the phone has that much it's still arriving
    private var keyThrough = 0
    /// the last frame went in the relay's stream
    private var wasWhole = false
    /// holding frames back since then; no progress for a while means what's missing isn't coming
    private var heldSince = 0.0
    /// the direct path's pieces are still going out
    private var pacedUntil = 0.0
    /// datagrams waiting for their turn (RemotePacer), and whether a timer is set to send them
    private var pacer = RemotePacer(), pacing = false
    /// the last datagram of the last frame, until it has gone a second time (`sendTail`)
    private var lastPiece: (at: Double, data: Data)?
    /// NACK, LTR refresh, parity (RemoteScreenRepair.swift, docs/design/remote-realtime.md)
    private let repair = ScreenRepair()
    private var timing = ScreenTiming()
    var onInfo: ((ToPhone) -> Void)?
    /// capture ended by itself
    var onStopped: (() -> Void)?

    // several displays
    /// what the phone asked for, within reason: a switch makes the new display's stream from it
    private var asked: RemoteScreenRequest?
    /// the display being shown (0: a window, in the measured run)
    private var shownDisplay: CGDirectDisplayID = 0
    /// the phone chose this one; nil follows the pointer
    private var pinned: CGDirectDisplayID?
    private var follow = RemoteDisplayFollow()
    private var displays = RemoteDisplayList.all()
    private var scDisplays: [SCDisplay] = []
    /// a switch under way, and one asked for meanwhile
    private var switching = false
    private var nextSwitch: CGDirectDisplayID?
    /// when the last switch began, until its first frame has gone: what it took is measured
    private var switchBegan = 0.0
    private var switchWhy = ""
    private var encoderSize = (w: 0, h: 0)
    /// Zoomed in, the display comes at its own pixels and each frame is cropped here on the GPU (RemoteScreenCrop.swift); the whole view
    /// comes at the output size, scaled by ScreenCaptureKit. Frames say which by their size, so a change needs no waiting.
    private var nativeSize = (w: 0, h: 0)
    private var native = false
    private let cropper = ScreenCropper()
    /// the last frame as captured, to crop again when only the view moves; and the crop it was last sent with
    private var lastRaw: CVImageBuffer?
    private var lastRawCrop = RemoteCrop.whole

    /// Where the pointer is on the desktop. Tests that post nothing move a pretend one (RemoteInput.pretendPointer), so following it
    /// from display to display is tried without touching the real one.
    private static func pointerNow() -> CGPoint { RemoteInput.shared.pretendPointer ?? CGEvent(source: nil)?.location ?? .zero }

    /// The stream for a display: its shape, as large as the phone asked for and no larger than the display has pixels.
    private static func configure(_ src: CGRect, scale: CGFloat, _ r: RemoteScreenRequest) -> SCStreamConfiguration {
        let c = SCStreamConfiguration()
        // a viewer's window is a ceiling too: a picture larger than the window it's shown in is sent for nothing
        let box = r.box
        let k = min(CGFloat(box.width) / src.width, CGFloat(box.height) / src.height, scale)
        c.width = Int(src.width * k) / 2 * 2
        c.height = Int(src.height * k) / 2 * 2
        c.scalesToFit = true
        // at 60 frames a second or more, capture at 120 whatever the phone's panel: a change is picked up within 8 ms of the Mac drawing it
        // instead of 17. What's sent stays at the phone's rate (frameGap; a frame captured early waits for its turn)
        c.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(r.fps >= 60 ? 120 : max(1, r.fps)))
        c.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        c.queueDepth = 5    // one is kept as the last image
        c.showsCursor = false
        c.capturesAudio = false
        return c
    }

    func start(_ asked: RemoteScreenRequest, failed: @escaping (String) -> Void) {
        // what the phone asks for, within reason: a number out of range mustn't trap
        var r = asked
        r.fps = min(max(r.fps, 1), 120)
        r.width = min(max(r.width, 64), 8192)
        r.height = min(max(r.height, 64), 8192)
        if let w = r.window { r.window = RemotePixelSize(width: min(max(w.width, 64), 8192), height: min(max(w.height, 64), 8192)) }
        r.bitrate = min(max(r.bitrate, 100_000), 50_000_000)
        q.sync {
            self.asked = r
            self.repair.negotiate(r.features)
            self.pinned = RemoteDisplayList.id(r.display)
            self.failedHandler = failed
        }
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                let filter: SCContentFilter, src: CGRect, scale: CGFloat
                var shown: CGDirectDisplayID = 0
                if r.target == "window" {
                    guard let w = content.windows.first(where: { $0.title == "Blurt Screen Test" }) else { return failed("no_test_window") }
                    filter = SCContentFilter(desktopIndependentWindow: w)
                    src = w.frame
                    scale = 2
                } else {
                    // the one the phone chose, or the one the pointer is on
                    let want = q.sync { self.pinned } ?? RemoteDisplayList.at(Self.pointerNow())
                    guard let d = content.displays.first(where: { $0.displayID == want }) ?? content.displays.first else {
                        if RemoteServer.screenLocked { return q.async { self.wakeAndRestart() } }
                        return failed("no_display")
                    }
                    filter = SCContentFilter(display: d, excludingWindows: Self.excluded(content))
                    src = CGDisplayBounds(d.displayID)
                    scale = RemoteDisplayList.scale(d.displayID)
                    shown = d.displayID
                }
                let c = Self.configure(src, scale: scale, r)
                let w = c.width, h = c.height
                let nativeSize = (w: Int(src.width * scale) / 2 * 2, h: Int(src.height * scale) / 2 * 2)
                relayed = channel.isRelay
                if q.sync(execute: { stopped }) { return }      // turned off while this was starting
                q.sync {
                    self.source = src
                    self.shownDisplay = shown
                    self.scDisplays = content.displays
                    self.displays = RemoteDisplayList.all()
                    self.crop = (self.requestedCrop ?? r.crop).valid
                    self.frameCrop = .whole
                    self.config = c
                    // always the whole of it: a part is cropped here (setCrop)
                    c.sourceRect = CGRect(origin: .zero, size: src.size)
                    self.nativeSize = nativeSize
                    self.native = false
                    if self.crop != .whole, (nativeSize.w, nativeSize.h) != (w, h) {
                        self.native = true
                        c.width = nativeSize.w
                        c.height = nativeSize.h
                    }
                }
                let s = SCStream(filter: filter, configuration: c, delegate: self)
                try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: frames)
                let go = q.sync {
                    // stopped meanwhile: no encoder made that nothing would end
                    guard !self.stopped else { return false }
                    self.rate = RemoteRate(bitrate: r.bitrate, fps: r.fps, away: self.relayed)
                    self.makeEncoder(w, h, self.rate.bitrate, fps: self.rate.fps)
                    self.stream = s
                    self.running = true
                    self.statsSince = CACurrentMediaTime()
                    self.gate.withLock { if !self.gateStopped { self.liveStream = s } }
                    return true
                }
                guard go else { return }
                try await s.startCapture()
                if q.sync(execute: { stopped }) {
                    try? await s.stopCapture()
                    return
                }
                q.async {
                    self.tellView()
                    self.startTicker(fps: self.channel.isRelay ? 15 : 60)
                    // started (again) while locked: a resize or a quality change restarts the stream, and the lock screen still needs its own
                    if RemoteServer.screenLocked, self.lockStream == nil { self.startLockStream() }
                    // chosen while this was starting
                    if shown != 0, let p = self.pinned, p != self.shownDisplay { self.retarget(p, why: "pinned") }
                }
                emit(["event": "remote_screen", "state": "on", "target": r.target, "crop": Double(r.crop.w), "width": w, "height": h, "bitrate": r.bitrate])
            } catch {
                emit(["event": "remote_screen", "state": "failed", "why": "\(error)"])
                // asked for, or started again, while the lock screen's display is dark: woken first (wakeAndRestart)
                if (error as NSError).code == Self.noCaptureSource, RemoteServer.screenLocked {
                    q.async { self.wakeAndRestart() }
                    return
                }
                // the one the user can do something about
                failed((error as NSError).code == -3801 ? "permission" : "\(error)")
            }
        }
    }

    /// Relative to the display shown: outside it, the phone knows the pointer is elsewhere. With the newest of the phone's own pointer
    /// instructions this place includes, once it numbers them.
    private func pointer() -> (CGPoint, UInt32?) {
        let (p, seq) = RemoteInput.shared.forPhone()
        return (CGPoint(x: p.x - source.minX, y: p.y - source.minY), seq)
    }

    // MARK: several displays

    /// The phone chose a display (nil: follow the pointer again).
    func show(_ id: CGDirectDisplayID?) {
        q.async {
            self.pinned = id
            self.follow.reset()
            guard self.running, self.shownDisplay != 0 else { return }
            if let id { return self.retarget(id, why: "pinned") }
            if let d = RemoteDisplayList.at(Self.pointerNow()), d != self.shownDisplay { self.retarget(d, why: "follow") }
        }
    }

    /// The arrangement changed: plugged in, unplugged, moved, another resolution.
    func displaysChanged() {
        q.async {
            self.displays = RemoteDisplayList.all()
            guard self.running, self.shownDisplay != 0 else { return }
            let ids = RemoteDisplayList.ids()
            if let p = self.pinned, !ids.contains(p) { self.pinned = nil }
            if !ids.contains(self.shownDisplay) {
                // the one in view went: back to following
                if let d = RemoteDisplayList.at(Self.pointerNow()) { self.retarget(d, why: "gone", force: true) }
            } else if CGDisplayBounds(self.shownDisplay) != self.source {
                self.retarget(self.shownDisplay, why: "changed", force: true)
            }
        }
    }

    // MARK: the privacy screen

    /// Blurt's privacy covers (RemotePrivacy) are never in the picture: the person controlling sees the real desktop.
    static func excluded(_ content: SCShareableContent) -> [SCWindow] {
        let ids = RemotePrivacy.ids
        return ids.isEmpty ? [] : content.windows.filter { ids.contains($0.windowID) }
    }

    static func excludedNow() async -> [SCWindow] {
        guard !RemotePrivacy.ids.isEmpty, let c = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) else { return [] }
        return excluded(c)
    }

    /// The covers came or went: the running stream's filter follows.
    func privacyChanged() {
        q.async {
            guard self.running, let s = self.stream, self.shownDisplay != 0 else { return }
            let id = self.shownDisplay
            Task {
                guard let c = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
                      let d = c.displays.first(where: { $0.displayID == id }) else { return }
                try? await s.updateContentFilter(SCContentFilter(display: d, excludingWindows: Self.excluded(c)))
            }
        }
    }

    /// Each tick while following: the pointer has really crossed onto another display.
    private func followPointer() {
        guard pinned == nil, !switching, shownDisplay != 0 else { return }
        if let id = follow.update(shown: String(shownDisplay), pointer: Self.pointerNow(), displays: displays, now: CACurrentMediaTime()),
           let d = UInt32(id) { retarget(d, why: "follow") }
    }

    /// On `q`. The same stream, another display: its filter and configuration change while it runs, which costs much less than a new
    /// stream; frames wait meanwhile, as they do for a crop. An encoder of the new shape, the phone told before the first frame, a keyframe.
    private func retarget(_ id: CGDirectDisplayID, why: String, force: Bool = false) {
        guard running, let s = stream, let r = asked, force || id != shownDisplay else { return }
        guard !switching else { nextSwitch = id; return }
        switching = true
        cropsUnderWay += 1
        let began = CACurrentMediaTime()
        let known = scDisplays
        Task {
            var list = known
            if !list.contains(where: { $0.displayID == id }) {
                list = (try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false))?.displays ?? []
            }
            guard let d = list.first(where: { $0.displayID == id }) else {
                return self.q.async { self.switchDone(nil, began: began, why: why, restart: nil) }
            }
            let src = CGDisplayBounds(id)
            let c = Self.configure(src, scale: RemoteDisplayList.scale(id), r)
            c.sourceRect = CGRect(origin: .zero, size: src.size)
            var ok = true
            if #available(macOS 14.0, *) {
                do {
                    try await s.updateContentFilter(SCContentFilter(display: d, excludingWindows: await Self.excludedNow()))
                    try await s.updateConfiguration(c)
                } catch {
                    ok = false
                    emit(["event": "remote_display_switch", "state": "failed", "why": "\(error)"])
                }
            } else {
                ok = false
            }
            let filterMs = (CACurrentMediaTime() - began) * 1000
            self.q.async {
                self.scDisplays = list
                self.switchDone(ok ? (id, src, c) : nil, began: began, why: why, filterMs: filterMs, restart: ok ? nil : id)
            }
        }
    }

    private func switchDone(_ to: (id: CGDirectDisplayID, src: CGRect, config: SCStreamConfiguration)?, began: Double, why: String, filterMs: Double = 0,
                            restart: CGDirectDisplayID? = nil) {
        cropsUnderWay -= 1
        switching = false
        guard running else { return }
        guard let to else {
            // macOS 13 can't change a running stream's display, or this one wouldn't: a new stream, on that display
            if let restart { return self.restart(on: restart) }
            flushHeld()
            if let n = nextSwitch { nextSwitch = nil; retarget(n, why: why) }
            return
        }
        let old = encoderSize
        config = to.config
        let k = RemoteDisplayList.scale(to.id)
        nativeSize = (Int(to.src.width * k) / 2 * 2, Int(to.src.height * k) / 2 * 2)
        native = false
        lastRaw = nil
        source = to.src
        shownDisplay = to.id
        crop = .whole
        frameCrop = .whole
        requestedCrop = nil
        lastImage = nil
        sharpen.again()
        follow.reset()
        makeEncoder(to.config.width, to.config.height, rate.bitrate, fps: rate.fps)
        // a frame held while the change was under way may still be the old display's; when both are the same shape, nothing tells them apart
        if let held = heldImage, CVPixelBufferGetWidth(held.image) != to.config.width || CVPixelBufferGetHeight(held.image) != to.config.height
            || (old.w == to.config.width && old.h == to.config.height) { heldImage = nil }
        switchBegan = began
        switchWhy = why
        tellView()
        lastCursor = CGPoint(x: -1, y: -1)     // where the pointer is on this one, at once
        emit(["event": "remote_display_switch", "state": "switched", "why": why, "display": Int(to.id), "filter_ms": (filterMs * 10).rounded() / 10,
              "width": to.config.width, "height": to.config.height])
        flushHeld()
        if let n = nextSwitch {
            nextSwitch = nil
            if n != to.id { retarget(n, why: why) }
        }
    }

    private var failedHandler: ((String) -> Void)?

    /// On `q`: the stream stopped and started again on another display, keeping who chose it.
    private func restart(on id: CGDirectDisplayID) {
        guard var r = asked, let f = failedHandler else { return }
        let keep = pinned, s = stream
        stream = nil
        gate.withLock { liveStream = nil }
        running = false
        ticker?.cancel()
        ticker = nil
        if let e = session { VTCompressionSessionInvalidate(e) }
        session = nil
        heldImage = nil
        lastImage = nil
        r.display = String(id)
        switchBegan = CACurrentMediaTime()
        switchWhy = "restart"
        Task {
            try? await s?.stopCapture()
            self.start(r, failed: f)
            self.q.async { self.pinned = keep }
        }
    }

    private func rect(_ c: RemoteCrop) -> CGRect {
        CGRect(x: CGFloat(c.x) * source.width, y: CGFloat(c.y) * source.height, width: CGFloat(c.w) * source.width, height: CGFloat(c.h) * source.height)
    }

    /// The part of the screen the phone looks at. Applied here to the next frame, and at once to the last one: nothing waits. Only between
    /// the whole view and a zoomed one does the stream change size, and frames say which they are by that size.
    func setCrop(_ c: RemoteCrop) {
        q.async {
            let c = c.valid
            guard self.running, let config = self.config, let s = self.stream else { self.requestedCrop = c; return }
            // a crop of the display being left: the phone starts the next one whole
            guard !self.switching, c != self.crop else { return }
            self.crop = c
            let zoomed = c != .whole
            if zoomed != self.native, (self.nativeSize.w, self.nativeSize.h) != (self.encoderSize.w, self.encoderSize.h) {
                self.native = zoomed
                config.width = zoomed ? self.nativeSize.w : self.encoderSize.w
                config.height = zoomed ? self.nativeSize.h : self.encoderSize.h
                config.sourceRect = CGRect(origin: .zero, size: self.source.size)
                let asked = CACurrentMediaTime()
                s.updateConfiguration(config) { [weak self] error in
                    self?.q.async {
                        self?.timing.held((CACurrentMediaTime() - asked) * 1000)
                        if let error { emit(["event": "remote_screen", "state": "resize_failed", "why": "\(error)"]) }
                    }
                }
            }
            self.cropAgain()
        }
    }

    /// The view moved: the last frame, cropped anew, now. On a still screen nothing else would show the new part.
    private func cropAgain() {
        let now = CACurrentMediaTime()
        guard let raw = lastRaw, CVPixelBufferGetWidth(raw) == nativeSize.w, CVPixelBufferGetHeight(raw) == nativeSize.h, crop != lastRawCrop,
              let out = cropped(raw, crop) else { return }
        lastRawCrop = crop
        take(out, pts: nextPTS(), captured: now, crop: crop, cut: false)
    }

    /// One frame of the display at its own pixels, cropped and scaled to the output on the GPU.
    private func cropped(_ raw: CVImageBuffer, _ c: RemoteCrop) -> CVImageBuffer? {
        let t0 = CACurrentMediaTime()
        let out = cropper.crop(raw, c, width: encoderSize.w, height: encoderSize.h)
        timing.cropped((CACurrentMediaTime() - t0) * 1000)
        return out
    }

    private func cropDone(_ c: RemoteCrop, failed: Bool) {
        cropsUnderWay -= 1
        if !failed { frameCrop = c }
        flushHeld()
    }

    private func flushHeld() {
        guard cropsUnderWay == 0, let h = heldImage else { return }
        let wait = pacedUntil - CACurrentMediaTime()
        guard wait <= 0 else {      // a frame's pieces can't mix with another's
            q.asyncAfter(deadline: .now() + wait) { [weak self] in self?.flushHeld() }
            return
        }
        heldImage = nil
        lastImageCrop = frameCrop
        encode(h.image, pts: h.pts, captured: CMTimeGetSeconds(h.pts), crop: lastImageCrop)
    }

    /// The pointer, on the part of the screen the phone is looking at.
    func pointerTo(x: Float, y: Float) -> CGPoint? {
        let source = gate.withLock { gateSource }
        guard source.width > 0, x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: source.minX + CGFloat(min(1, max(0, x))) * source.width, y: source.minY + CGFloat(min(1, max(0, y))) * source.height)
    }

    private func tellView() {
        onInfo?(.screenView(width: source.width, height: source.height, codec: RemoteVideoCodec.hevc, display: shownDisplay == 0 ? nil : String(shownDisplay),
                            features: repair.features.isEmpty ? nil : repair.features.sorted()))
    }

    private func startTicker(fps: Int) {
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now(), repeating: 1.0 / Double(fps))
        t.setEventHandler { [weak self] in self?.tickNow(fps) }
        t.resume()
        ticker = t
    }

    private func tickNow(_ fps: Int) {
        guard running, source.width > 0 else { return }
        let (p, seq) = pointer()
        tick += 1
        // and now and then regardless: these can be lost, and the phone draws the pointer from them
        // in the relay's stream nothing is lost, so now and then is rarely. A move that didn't move it (against the edge) is still said
        // to be made: the phone is waiting for its number
        if p != lastCursor || seq != lastCursorSeq || tick % max(1, inOneStream ? fps * 5 : fps / 2) == 0 {
            lastCursor = p
            lastCursorSeq = seq
            channel.sendDatagram(.cursor, RemoteCursor(x: Float(p.x / source.width), y: Float(p.y / source.height), seq: seq).encoded())
        }
        if tick % max(1, fps / 4) == 0 { checkShape() }
        followPointer()
        sendTail()
        refine()
    }

    /// The picture has stopped: the same frame again, a step sharper each time (RemoteSharpen). Also what gets the last frame out if
    /// pacing skipped it.
    private func refine() {
        guard !sharpen.done, cropsUnderWay == 0, !channel.streamBusy, !holdingBack(), let i = lastImage else { return }
        let now = CACurrentMediaTime()
        guard now - lastBusyAt > 0.2, now >= pacedUntil, let cap = sharpen.next(now: now, capped: capWorks) else { return }
        encode(i, pts: nextPTS(), captured: now, crop: lastImageCrop, cap: cap, sharpening: true)
    }

    /// The encoder's rate control goes by these: real time, or a resend looks like part of the burst before it.
    private func nextPTS() -> CMTime {
        lastPTS = CMTimeMaximum(CMClockGetTime(CMClockGetHostTimeClock()), CMTimeAdd(lastPTS, CMTime(value: 1, timescale: 600)))
        return lastPTS
    }

    /// What arrived at the phone: the rate follows it.
    func report(_ asked: RemoteScreenReport) {
        // from the phone: no number may trap the arithmetic below
        var r = asked
        r.frames = min(max(r.frames, 0), 10_000)
        r.lost = min(max(r.lost, 0), r.frames)
        r.received = min(max(r.received, 0), 1 << 50)
        r.rtt = r.rtt.map { min(max($0.isFinite ? $0 : 0, 0), 60) }
        q.async {
            let now = CACurrentMediaTime()
            let seconds = max(now - self.reportSince, 0.1)
            let sent = Int(Double(self.reportBytes) * 8 / seconds)
            let delivered = Int(Double(max(0, r.received - self.receivedTotal)) * 8 / seconds)
            if r.received > self.receivedTotal { self.heldSince = 0 }
            self.receivedTotal = r.received
            self.lastReportAt = now
            // a keyframe is a lump, not a queue
            let backedUp = self.inOneStream && now - self.lastKeyAt > 2 && self.sentTotal - r.received > max(64_000, self.rate.bitrate / 8 * 3 / 4)
            let changed = self.rate.update(frames: r.frames, lost: r.lost, busy: self.busySkips, backedUp: backedUp, rtt: r.rtt, sent: sent, delivered: delivered,
                                           probed: self.probe.take())
            self.busySkips = 0
            self.reportBytes = 0
            self.reportSince = now
            self.repair.adapt(rtt: r.rtt)
            guard changed else { return }
            if let s = self.session { Self.setRate(s, self.rate.bitrate, fps: self.rate.fps); self.encoderRate = self.rate.bitrate }
            emit(["event": "remote_screen_rate", "bitrate": self.rate.bitrate, "fps": self.rate.fps, "lost": r.lost, "sent": sent, "delivered": delivered, "rtt": ((r.rtt ?? -1) * 1000).rounded() / 1000])
        }
    }

    /// Over the relay's stream: keys and everything else go the same way as the picture, and must not wait behind seconds of it.
    private var inOneStream: Bool { relayed && !channel.hasDatagrams }

    /// Ahead of the phone by more than a moment's worth: nothing more goes until it catches up. If its reports stop, so does this. If it's
    /// getting nothing at all, the gap isn't a queue: those bytes went down a path that died, and the picture starts over from a keyframe.
    private func holdingBack() -> Bool {
        let now = CACurrentMediaTime()
        guard inOneStream, sentTotal - receivedTotal > max(48_000, rate.bitrate / 8 * 3 / 2) else {
            heldSince = 0
            return false
        }
        if heldSince == 0 { heldSince = now }
        // a keyframe counts as received only when all of it is in
        if now - heldSince > 6 {
            heldSince = 0
            sentTotal = receivedTotal
            wantKey = true
            return false
        }
        return now - lastReportAt < 3
    }

    /// Nobody's touching the phone: a long job scrolling by doesn't need every frame.
    func pace(idle: Bool) { q.async { self.idlePace = idle } }

    private var frameGap: Double { 1 / Double(idlePace ? min(5, rate.fps) : rate.fps) }

    private static func setRate(_ s: VTCompressionSession, _ bitrate: Int, fps: Int) {
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
        // no second may go far over: on a thin link a burst is what queues up and makes everything late
        let limit = [bitrate / 8 * 2, 1] as CFArray
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_DataRateLimits, value: limit)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: fps as CFNumber)
    }

    /// The pointer's shape, when it changes: an arrow, an I-beam over text.
    private func checkShape() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let c = NSCursor.currentSystem, let tiff = c.image.tiffRepresentation else { return }
            let id = SHA256.hash(data: tiff).hashValue
            guard id != self.lastShape else { return }
            self.lastShape = id
            guard let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { return }
            self.onInfo?(.cursorShape(png: png, hotX: c.hotSpot.x, hotY: c.hotSpot.y, width: c.image.size.width, height: c.image.size.height))
        }
    }

    private func makeEncoder(_ w: Int, _ h: Int, _ bitrate: Int, fps: Int) {
        if let old = session { VTCompressionSessionInvalidate(old) }
        session = nil
        encoderSize = (w, h)
        var s: VTCompressionSession?
        let spec = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary
        var st = VTCompressionSessionCreate(allocator: nil, width: Int32(w), height: Int32(h), codecType: kCMVideoCodecType_HEVC, encoderSpecification: spec,
                                            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &s)
        var lowLatency = true
        if st != noErr || s == nil {
            lowLatency = false
            st = VTCompressionSessionCreate(allocator: nil, width: Int32(w), height: Int32(h), codecType: kCMVideoCodecType_HEVC, encoderSpecification: nil,
                                            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &s)
        }
        guard st == noErr, let s else { return emit(["event": "remote_screen", "state": "no_encoder", "status": Int(st)]) }
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_HEVC_Main_AutoLevel)
        Self.setRate(s, bitrate, fps: fps)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: 600 as CFNumber)
        repair.configure(s)
        VTCompressionSessionPrepareToEncodeFrames(s)
        session = s
        wantKey = true
        encoderCap = 51
        encoderRate = bitrate
        capWorks = true
        sharpen.again()
        emit(["event": "remote_screen", "state": "encoder", "low_latency": lowLatency])
    }

    /// On `frames`. Kept short: a frame with nothing new is dropped here, and the newest of the others waits for `q`, replacing one that
    /// hasn't been taken yet. Whatever `q` is doing, ScreenCaptureKit's frames can't pile up in front of it.
    func stream(_ stream: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, b.isValid else { return }
        // a frame with nothing new: skipped by SCK, which is why a still screen costs nothing
        if let a = CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let raw = a.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw), status != .complete {
            gate.withLock { gateSkips += 1 }
            return
        }
        let handOver: Bool = gate.withLock {
            guard !gateStopped else { return false }
            if waiting != nil { gateSkips += 1 }
            waiting = b
            guard !handOverQueued else { return false }
            handOverQueued = true
            return true
        }
        if handOver { q.async { self.takeWaiting() } }
    }

    /// On `q`: the newest frame handed over.
    private func takeWaiting() {
        let (b, n): (CMSampleBuffer?, Int) = gate.withLock {
            defer { waiting = nil; handOverQueued = false; gateSkips = 0 }
            return (waiting, gateSkips)
        }
        skipped += n
        if let b { frame(b) }
    }

    /// On `q`: a frame with something new on it.
    private func frame(_ b: CMSampleBuffer) {
        guard running, session != nil, let image = CMSampleBufferGetImageBuffer(b) else { return }
        let size = (w: CVPixelBufferGetWidth(image), h: CVPixelBufferGetHeight(image))
        let whole = size == encoderSize, full = size == nativeSize
        // the display before a switch, at its own size: nothing the encoder can take
        guard cropsUnderWay > 0 || whole || full else { skipped += 1; return }
        let pts = CMSampleBufferGetPresentationTimeStamp(b)
        // ScreenCaptureKit doesn't always say so: a window that isn't changing still comes as complete frames, at full rate
        if let l = lastRaw, Self.same(l, image), lastRawCrop == (full ? crop : .whole) { skipped += 1; return }
        lastRaw = image
        lastPTS = pts
        if cropsUnderWay > 0 {
            lastImage = image
            lastFrameAt = CACurrentMediaTime()
            heldImage = (image, pts)
            return
        }
        // at the output size it is the whole view (ScreenCaptureKit scaled it); at the display's own size, the part in view is cut out here.
        // Both the same size: the display has no more pixels than the phone asked for, and is cropped here whenever the view isn't whole
        let label: RemoteCrop = full && (crop != .whole || !whole) ? crop : .whole
        lastRawCrop = label
        take(image, pts: pts, captured: CMTimeGetSeconds(pts), crop: label, cut: !(label == .whole && whole))
    }

    /// A picture for the encoder, and which part of the screen it shows: sent now, held for its turn, or skipped. `cut`: still the
    /// display's own pixels, cropped on the GPU only when it's really sent (captured at 120 for a 60 Hz phone, half never are).
    private func take(_ image: CVImageBuffer, pts: CMTime, captured: Double, crop label: RemoteCrop, cut: Bool) {
        let now = CACurrentMediaTime()
        lastFrameAt = now
        // before the frame gets a number: a gap in the numbers costs a keyframe
        if channel.streamBusy || holdingBack() {
            busySkips += 1
            skipped += 1
            // not sent, so how much it changed isn't known: the phone's picture is behind, and a resend brings it this one
            sharpen.again()
            lastBusyAt = now
            // what a resend later sharpens is this one
            if let out = cut ? cropped(image, label) : image { lastImage = out; lastImageCrop = label }
            return
        }
        if !turn(now) || now < pacedUntil {
            // too soon: it waits for its turn rather than being dropped, unless a newer one comes first
            skipped += 1
            early = (image, pts, captured, label, cut)
            let due = max(now + (Self.early - turns) * frameGap, pacedUntil) - now
            if !earlyQueued {
                earlyQueued = true
                q.asyncAfter(deadline: .now() + max(0.001, due)) { [weak self] in self?.sendEarly() }
            }
            return
        }
        early = nil
        sendFrame(image, cut: cut, pts: pts, captured: captured, crop: label)
    }

    private func sendFrame(_ image: CVImageBuffer, cut: Bool, pts: CMTime, captured: Double, crop label: RemoteCrop) {
        guard let out = cut ? cropped(image, label) : image else { return }
        lastImage = out
        lastImageCrop = label
        encode(out, pts: pts, captured: captured, crop: label)
    }

    private var early: (image: CVImageBuffer, pts: CMTime, captured: Double, crop: RemoteCrop, cut: Bool)?
    private var earlyQueued = false
    /// Frames may go at the phone's rate on average, not at fixed intervals: captured at 120, a 60 Hz scroll's frames come 8 and 25 ms
    /// apart, and a fixed gap dropped one in seven or made them wait. One frame's credit a frame time, at most 1.5 saved; a frame may go
    /// up to half a frame early, which the next one pays for.
    private var turns = 1.0, turnsAt = 0.0
    private static let early = 0.45

    private func turn(_ now: Double) -> Bool {
        turns = min(1.5, turns + (now - turnsAt) / frameGap)
        turnsAt = now
        return turns >= Self.early
    }

    private func sendEarly() {
        earlyQueued = false
        guard running, let e = early, cropsUnderWay == 0, !channel.streamBusy else { return }
        let now = CACurrentMediaTime()
        guard turn(now), now >= pacedUntil else {
            earlyQueued = true
            q.asyncAfter(deadline: .now() + 0.002) { [weak self] in self?.sendEarly() }
            return
        }
        early = nil
        sendFrame(e.image, cut: e.cut, pts: e.pts, captured: e.captured, crop: e.crop)
    }

    /// Every byte the same. Stops at the first difference, and a screen's worth takes well under a millisecond when there is none.
    private static func same(_ a: CVImageBuffer, _ b: CVImageBuffer) -> Bool {
        guard a !== b, CVPixelBufferGetPlaneCount(a) == CVPixelBufferGetPlaneCount(b), CVPixelBufferGetWidth(a) == CVPixelBufferGetWidth(b),
              CVPixelBufferGetHeight(a) == CVPixelBufferGetHeight(b) else { return false }
        CVPixelBufferLockBaseAddress(a, .readOnly)
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(a, .readOnly)
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
        }
        for i in 0..<CVPixelBufferGetPlaneCount(a) {
            let row = CVPixelBufferGetBytesPerRowOfPlane(a, i), rows = CVPixelBufferGetHeightOfPlane(a, i)
            guard row == CVPixelBufferGetBytesPerRowOfPlane(b, i), let x = CVPixelBufferGetBaseAddressOfPlane(a, i), let y = CVPixelBufferGetBaseAddressOfPlane(b, i),
                  memcmp(x, y, row * rows) == 0 else { return false }
        }
        return true
    }

    /// `cap`: the coarsest quantiser this frame may use, for a resend that sharpens; every other frame is the rate control's own (51).
    private func encode(_ image: CVImageBuffer, pts: CMTime, captured: Double, crop: RemoteCrop, cap: Int = 51, sharpening: Bool = false) {
        guard let session else { return }
        let t0 = CACurrentMediaTime()
        lastEncodedAt = t0
        _ = turn(t0)
        turns = max(-1, turns - 1)
        // a resend that also asks what the network carries goes at that pace, and the encoder's rate control would hold it to the
        // bitrate otherwise (measured: 1.0–1.1 times it, whatever the pacing); any other frame is at the bitrate again
        let want = sharpening ? rate.probe : rate.bitrate
        if want != encoderRate {
            Self.setRate(session, want, fps: rate.fps)
            encoderRate = want
        }
        if cap != encoderCap, capWorks {
            // only when it changes: twice per still picture and once per step, never per moving frame
            if VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxAllowedFrameQP, value: cap as CFNumber) == noErr {
                encoderCap = cap
            } else {
                capWorks = false
                emit(["event": "remote_screen", "state": "no_qp_cap"])
            }
        }
        let (props, refresh) = repair.options(key: wantKey)
        wantKey = false
        VTCompressionSessionEncodeFrame(session, imageBuffer: image, presentationTimeStamp: pts, duration: .invalid, frameProperties: props,
                                        infoFlagsOut: nil) { [weak self] st, _, sample in
            guard st == noErr, let sample, let self else { return }     // no sample: the rate control dropped it, and a resend goes again
            let done = CACurrentMediaTime()
            self.q.async {
                let bytes = self.send(sample, captured: captured, crop: crop, encodeStart: t0, encoded: done, refresh: refresh)
                if !sharpening {
                    // the screen's own frame: a small one (a caret, a spinner) leaves the steps where they are
                    if self.sharpen.moved(bytes: bytes, bitrate: self.rate.bitrate, fps: self.rate.fps) { self.lastBusyAt = CACurrentMediaTime() }
                    return
                }
                guard bytes > 0 else { return }
                let pace = self.rate.probe
                let wait = self.sharpen.sent(cap: cap, bytes: bytes, bitrate: self.rate.bitrate, pace: pace, now: CACurrentMediaTime())
                if pace > self.rate.bitrate, wait > 0 { self.probe.sent(bytes: bytes, wait: wait) }
            }
        }
    }

    /// What the phone said about the picture: pieces sent again at once, or a refresh made now (on a still screen nothing else would make one).
    func feedback(_ d: Data) {
        q.async {
            guard self.running else { return }
            switch self.repair.feedback(d, rate: self.rate.bitrate, now: CACurrentMediaTime()) {
            case let .resend(pieces)?:
                guard !self.relayed || self.channel.hasDatagrams else { return }     // the stream loses nothing: asked for before the path changed
                self.pacer.pushAgain(pieces)
                self.sendDue()
            case .refresh?:
                self.sharpen.again()
                if self.cropsUnderWay == 0, let i = self.lastImage, CACurrentMediaTime() - self.lastFrameAt > 0.05 {
                    self.encode(i, pts: self.nextPTS(), captured: CACurrentMediaTime(), crop: self.lastImageCrop)
                }
            case .keyframe?:
                self.keyframe()
            case nil: break
            }
        }
    }

    /// The bytes of picture that went.
    @discardableResult
    private func send(_ b: CMSampleBuffer, captured: Double, crop: RemoteCrop, encodeStart: Double, encoded doneAt: Double = 0, refresh: Bool = false) -> Int {
        guard running, let block = CMSampleBufferGetDataBuffer(b) else { return 0 }
        var key = true
        if let a = CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[CFString: Any]], a.first?[kCMSampleAttachmentKey_NotSync] as? Bool == true { key = false }
        if key, let f = CMSampleBufferGetFormatDescription(b) { parameterSets = Self.sets(f) }
        var len = 0
        var ptr: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == noErr, let ptr else { return 0 }
        let picture = Data(bytes: ptr, count: len)
        Self.frameID &+= 1
        let body = RemoteVideoPayload.pack(crop: crop, parameterSets: key ? parameterSets : [], picture: picture)
        // in the relay's stream a frame goes whole: each message counts against the free plan
        let whole = relayed && !channel.hasDatagrams
        if whole != wasWhole {      // a change of path: what went the other way says nothing about this one
            wasWhole = whole
            pacer.clear()
            sentTotal = receivedTotal
        }
        let token = ScreenRepair.token(b)
        var pieces = RemoteVideoPacket.split(body, frame: Self.frameID, keyframe: key, refresh: refresh && !key, ackRequested: token != nil && repair.ltr,
                                             captured: captured, payload: whole ? max(body.count, 1) : RemoteVideoPacket.payloadSize)
        let encodedPieces = pieces.map { $0.encoded() }
        pieces += repair.sent(Self.frameID, token: token, pieces: pieces, encoded: encodedPieces, datagrams: !whole, now: CACurrentMediaTime())
        let all = encodedPieces + pieces.dropFirst(encodedPieces.count).map { $0.encoded() }
        if whole {
            all.forEach { channel.sendDatagram(.video, $0) }
            lastPiece = nil
        } else {
            pacer.push(all)
            sendDue()
            // (a phone that can't ask for the rest gains nothing from it)
            lastPiece = repair.nack ? encodedPieces.last.map { (CACurrentMediaTime(), $0) } : nil
        }
        timing.add(captured: captured, encodeStart: encodeStart, encoded: doneAt > 0 ? doneAt : CACurrentMediaTime(), sent: CACurrentMediaTime())
        if switchBegan > 0 {
            emit(["event": "remote_display_switch", "state": "first_frame", "why": switchWhy, "ms": ((CACurrentMediaTime() - switchBegan) * 10000).rounded() / 10,
                  "keyframe": key, "bytes": body.count])
            switchBegan = 0
        }
        encoded += 1
        bytes += body.count
        reportBytes += body.count
        if whole { sentTotal += body.count }
        if key {
            lastKeyAt = CACurrentMediaTime()
            keyThrough = sentTotal
        }
        encodeMs += (CACurrentMediaTime() - encodeStart) * 1000
        if key { keyframes += 1 }
        let now = CACurrentMediaTime()
        if now - statsSince >= 2 {
            let s = now - statsSince
            var line: [String: Any] = ["event": "remote_screen_mac", "fps": Int(Double(encoded) / s), "kbps": Int(Double(bytes) * 8 / s / 1000),
                                       "encode_ms": encoded > 0 ? (encodeMs / Double(encoded) * 10).rounded() / 10 : 0, "keyframes": keyframes, "idle_frames": skipped]
            line.merge(timing.take()) { a, _ in a }
            line.merge(repair.take()) { a, _ in a }
            emit(line)
            encoded = 0; bytes = 0; encodeMs = 0; keyframes = 0; skipped = 0; statsSince = now
        }
        return body.count
    }

    /// What may go now goes, and the rest in its turn.
    private func sendDue() {
        let now = CACurrentMediaTime()
        for p in pacer.take(now: now, rate: rate.bitrate) { channel.sendDatagram(.video, p) }
        pacedUntil = now + pacer.left(rate: rate.bitrate)
        guard !pacing, let wait = pacer.wait(rate: rate.bitrate) else { return }
        pacing = true
        q.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            self.pacing = false
            guard self.running else { return self.pacer.clear() }
            self.sendDue()
        }
    }

    /// A frame's last piece goes once more when nothing has followed it for this long. On a still screen nothing follows: lost on the way,
    /// the phone can't know there was a frame, so it can't ask for it, and shows the picture before it until something moves.
    private static let tail = 0.12

    private func sendTail() {
        guard let l = lastPiece, CACurrentMediaTime() - max(l.at, pacedUntil) > Self.tail else { return }
        lastPiece = nil
        if !relayed || channel.hasDatagrams { channel.sendDatagram(.video, l.data) }
    }

    private static func sets(_ f: CMFormatDescription) -> [Data] {
        var count = 0
        CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(f, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                                                           parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
        return (0..<count).compactMap { i in
            var p: UnsafePointer<UInt8>?
            var n = 0
            guard CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(f, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &n,
                                                                     parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let p else { return nil }
            return Data(bytes: p, count: n)
        }
    }

    /// On a still screen no new frame is coming: the last one is encoded again, so a lost keyframe doesn't leave the phone black.
    func keyframe() {
        q.async {
            // the phone asks four times a second until one lands: a keyframe that's on its way needs a moment to arrive, or they'd pile up
            let now = CACurrentMediaTime()
            // the one asked for is still arriving, and on a thin link another would only bury it; nor can pieces of two frames mix
            if self.inOneStream, self.receivedTotal < self.keyThrough, now - self.lastKeyAt < 6 { return }
            guard now >= self.pacedUntil, now - self.lastKeyAnswered > 0.7 else { return }
            self.lastKeyAnswered = now
            self.wantKey = true
            self.sharpen.again()
            guard self.running, self.cropsUnderWay == 0, let i = self.lastImage, now - self.lastFrameAt > 0.1 else { return }
            self.encode(i, pts: self.nextPTS(), captured: now, crop: self.lastImageCrop)
        }
    }

    /// Returns at once. Called on the server's queue, which takes the phones' connections: it never waits for `q`, and capture stops
    /// even if `q` is held up somewhere, so a picture in trouble can't keep a phone out.
    func stop() {
        let live: SCStream? = gate.withLock {
            gateStopped = true
            waiting = nil
            defer { liveStream = nil }
            return liveStream
        }
        if let live { Self.stopCapture(live) }
        q.async {
            self.running = false
            self.stopped = true
            self.lastImage = nil
            self.heldImage = nil
            self.pacer.clear()
            self.lastPiece = nil
            self.lastRaw = nil
            self.early = nil
            self.cropper.reset()
            self.ticker?.cancel()
            self.ticker = nil
            if let s = self.session { VTCompressionSessionInvalidate(s) }
            self.session = nil
            self.stopLockStream()
            // a stream not yet handed to the gate when stop() came (start() between the two)
            if let s = self.stream, s !== live { Self.stopCapture(s) }
            self.stream = nil
        }
        emit(["event": "remote_screen", "state": "off"])
    }

    // MARK: the lock screen (docs/design/remote-1.1.md §1)

    /// While the session is locked ScreenCaptureKit sends nothing more (macOS 15.7, measured 2026-11-20); UU Remote's capture library
    /// carries the older display stream next to it. That one is tried meanwhile, at the size the encoder takes, its frames sent the same
    /// way. Only when it brings nothing either is the viewer told the picture stopped (`noFrames`).
    private var lockStream: CGDisplayStream?
    private var lockFrames = 0

    func locked(_ on: Bool, noFrames: @escaping () -> Void) {
        q.async {
            guard self.running || self.lockStream != nil else { return }
            if on {
                self.startLockStream()
                self.q.asyncAfter(deadline: .now() + 1.5) {
                    guard self.running, self.lockFrames == 0 else { return }
                    emit(["event": "remote_screen", "state": "locked_no_frames", "stream": self.lockStream != nil])
                    noFrames()
                }
            } else {
                let had = self.lockFrames
                self.stopLockStream()
                // ScreenCaptureKit's stream doesn't always come back by itself after the lock: started again on the same display
                emit(["event": "remote_screen", "state": "unlocked", "lock_frames": had])
                if self.running, self.shownDisplay != 0 { self.restart(on: self.shownDisplay) }
            }
        }
    }

    private func startLockStream() {
        guard lockStream == nil, running, shownDisplay != 0, encoderSize.w > 0, encoderSize.h > 0 else { return }
        lockFrames = 0
        let props: [CFString: Any] = [CGDisplayStream.showCursor: false, CGDisplayStream.minimumFrameTime: 1.0 / Double(max(asked?.fps ?? 60, 30))]
        guard let s = CGDisplayStream(dispatchQueueDisplay: shownDisplay, outputWidth: encoderSize.w, outputHeight: encoderSize.h,
                                      pixelFormat: Int32(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                                      properties: props as CFDictionary, queue: frames,
                                      handler: { [weak self] status, _, surface, _ in
            guard let self, status == .frameComplete, let surface else { return }
            var pb: Unmanaged<CVPixelBuffer>?
            guard CVPixelBufferCreateWithIOSurface(nil, surface, nil, &pb) == kCVReturnSuccess, let image = pb?.takeRetainedValue() else { return }
            self.q.async { self.lockFrame(image) }
        }) else {
            emit(["event": "remote_screen", "state": "lock_stream_failed", "why": "create"])
            return
        }
        let err = s.start()
        guard err == .success else {
            emit(["event": "remote_screen", "state": "lock_stream_failed", "why": "start \(err.rawValue)"])
            return
        }
        lockStream = s
        emit(["event": "remote_screen", "state": "lock_stream", "width": encoderSize.w, "height": encoderSize.h])
    }

    private func stopLockStream() {
        lockStream?.stop()
        lockStream = nil
        lockFrames = 0
    }

    /// On `q`: a frame of the lock screen, the whole display at the encoder's size.
    private func lockFrame(_ image: CVImageBuffer) {
        guard running, lockStream != nil, session != nil else { return }
        lockFrames += 1
        wakeTries = 0
        if lockFrames == 1 { emit(["event": "remote_screen", "state": "lock_first_frame"]) }
        if let l = lastRaw, Self.same(l, image) { skipped += 1; return }
        let pts = CMTime(seconds: CACurrentMediaTime(), preferredTimescale: 1_000_000_000)
        lastRaw = image
        lastRawCrop = .whole
        lastPTS = pts
        take(image, pts: pts, captured: CMTimeGetSeconds(pts), crop: .whole, cut: false)
    }

    private static func stopCapture(_ s: SCStream) {
        Task {
            do { try await s.stopCapture() } catch { emit(["event": "remote_screen", "state": "stop_failed", "error": "\(error)"]) }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        emit(["event": "remote_screen", "state": "stopped", "why": "\(error)"])
        // the display went dark at the lock screen (Esc there, or its own sleep): woken, and the picture starts again on it
        if (error as NSError).code == Self.noCaptureSource, RemoteServer.screenLocked {
            q.async { self.wakeAndRestart() }
            return
        }
        onInfo?(.screenFailed("stopped"))
        onStopped?()
    }

    /// SCStreamError's "no display or window to capture": what a dark display gives (2026-12-08, the founder's Mac after Esc at its lock screen)
    private static let noCaptureSource = -3815
    private var wakeTries = 0

    /// On `q`: the display is woken (RemoteWake) and the stream started again on it once it's back. A few tries a second apart: a display
    /// takes a moment to come on and be listed again. Past those, the viewer hears that the picture stopped, as before.
    private func wakeAndRestart() {
        guard !stopped else { return }
        let id = shownDisplay != 0 ? shownDisplay : CGMainDisplayID()
        guard wakeTries < 4 else {
            wakeTries = 0
            onInfo?(.screenFailed("stopped"))
            onStopped?()
            return
        }
        wakeTries += 1
        stopLockStream()
        RemoteWake.display("lock_screen_dark")
        q.asyncAfter(deadline: .now() + 1) {
            guard !self.stopped else { return }
            self.restart(on: id)
        }
    }
}
