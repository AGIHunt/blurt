import AppKit
import BlurtCore
import AVFoundation
import Carbon.HIToolbox
import CoreMedia
import os
import ScreenCaptureKit
import ServiceManagement

// MARK: - Options & utilities

struct Options {
    var out = ""
    var events: String? = nil
    var standalone = false         // launched as an app (no --out): lives in the menu bar, records into a workspace
    var fps = 30
    var maxWidth = 2560
    var countdown = 3
    var lang: String? = nil       // --lang en|zh-Hans: overrides config `lang` (K10, Loc.setting)
    var region: CGRect? = nil      // skip picker (global top-left points)
    var lastRegion: CGRect? = nil  // offered in the picker
    var preselect: CGRect? = nil   // picker opens with this selection (testing / "last region")
    var mic = true
    var micName: String? = nil
    var systemAudio = false        // second audio track: what the Mac plays (meeting voices, demo sound), macOS 13+
    var live = true                // mic also → <session>/live/audio.pcm for live.py (LiveAudio.swift); --no-live

    static func parse() -> Options {
        var o = Options()
        var it = CommandLine.arguments.dropFirst().makeIterator()
        func rect(_ s: String?) -> CGRect? {
            guard let p = s?.split(separator: ",").compactMap({ Double($0) }), p.count == 4 else { return nil }
            return CGRect(x: p[0], y: p[1], width: p[2], height: p[3])
        }
        while let a = it.next() {
            switch a {
            case "--out": o.out = it.next() ?? o.out
            case "--events": o.events = it.next()
            case "--fps": o.fps = Int(it.next() ?? "") ?? o.fps
            case "--max-width": o.maxWidth = Int(it.next() ?? "") ?? o.maxWidth
            case "--countdown": o.countdown = Int(it.next() ?? "") ?? o.countdown
            case "--lang": o.lang = it.next()
            case "--region": o.region = rect(it.next())
            case "--last-region": o.lastRegion = rect(it.next())
            case "--preselect": o.preselect = rect(it.next())
            case "--no-mic": o.mic = false
            case "--mic": o.micName = it.next()
            case "--system-audio": o.systemAudio = true
            case "--no-live": o.live = false
            default: break
            }
        }
        if o.out.isEmpty { o.standalone = true }
        return o
    }
}

// MARK: - Config shared with record.py (~/.blurt/config.json)

// BLURT_HOME (as in record.py) relocates config/build state; tests use it to stay out of the user's real setup.
let blurtHome = BlurtPaths.home
let configURL = BlurtPaths.config

func readConfig() -> [String: Any] { Config.shared.all }

func recordConfig() -> [String: Any] { Config.shared.record }

func setRecordConfig(_ key: String, _ value: Any?) { Config.shared.set("record." + key, value) }

func saveLastRegion(_ r: CGRect) { setRecordConfig("last_region", [Int(r.minX), Int(r.minY), Int(r.width), Int(r.height)]) }

func lastRegionFromConfig() -> CGRect? {
    guard let r = recordConfig()["last_region"] as? [Double], r.count == 4 else { return nil }
    return CGRect(x: r[0], y: r[1], width: r[2], height: r[3])
}

func emit(_ obj: [String: Any]) {
    if let d = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
       let s = String(data: d, encoding: .utf8) {
        print(s)
        fflush(stdout)
        if RemoteLog.keeps(obj) { RemoteLog.logger.notice("\(s, privacy: .public)") }
        else if let c = CaptureLog.line(obj) { CaptureLog.logger.notice("\(c, privacy: .public)") }
    }
    if let line = DragLog.line(obj, at: Date().timeIntervalSince1970) { DragLogFile.append(line) }
}

/// Screen captures that failed or were slow (⌥A, ⌥C / ⌥T) and dictations slow to come, kept in the system log
/// (`log show --predicate 'subsystem == "dev.blurt.recorder" AND category == "capture"'`): a report of "no screenshot" or
/// "no text" on a busy Mac (2026-11-23) had nothing to go on. Timings and outcomes only, never the text.
enum CaptureLog {
    static let logger = Logger(subsystem: "dev.blurt.recorder", category: "capture")
    static let events: Set<String> = ["snap_failed", "screen_help", "still_late", "still_timeout", "snap_still_fallback", "screen_text",
                                      "screen_text_failed", "dictation_slow", "dictation_polish_skip", "dictation_polish_skipped",
                                      "sound_slow", "sound_late"]

    static func line(_ obj: [String: Any]) -> String? {
        guard let e = obj["event"] as? String, events.contains(e) else { return nil }
        var o = obj
        o["text"] = nil
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

/// The phone's comings and goings, and this Mac's own viewer windows' (`viewer_*`), kept in the system log (`log show --predicate 'subsystem == "dev.blurt.recorder" AND category ==
/// "remote"'`): a normal launch's stdout goes nowhere, and a phone that can't get in leaves nothing else to go on. States only; the
/// every-two-seconds picture figures, the tests' input lines and anything with a pairing link in it (a test build prints one) stay
/// on stdout.
enum RemoteLog {
    static let logger = Logger(subsystem: "dev.blurt.recorder", category: "remote")
    private static let kept: Set<String> = ["remote_screen_mac", "remote_screen_phone", "remote_input", "remote_pairing"]

    static func keeps(_ obj: [String: Any]) -> Bool {
        guard let e = obj["event"] as? String, e.hasPrefix("remote_") || e.hasPrefix("viewer_"), !kept.contains(e) else { return false }
        return obj["link"] == nil && obj["url"] == nil
    }
}

/// <BLURT_HOME>/logs/card-drag.log (BlurtCore DragLog): a card drag's events, kept where a normal launch's stdout isn't.
enum DragLogFile {
    static let url = blurtHome.appendingPathComponent("logs").appendingPathComponent(DragLog.fileName)
    private static let queue = DispatchQueue(label: "dev.blurt.draglog", qos: .utility)

    static func append(_ line: String) {
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let n = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, n > DragLog.maxBytes {
                let old = url.appendingPathExtension("1")
                try? fm.removeItem(at: old)
                try? fm.moveItem(at: url, to: old)
            }
            guard let d = (line + "\n").data(using: .utf8) else { return }
            if let h = try? FileHandle(forWritingTo: url) {
                defer { try? h.close() }
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: d)
            } else {
                try? d.write(to: url)
            }
        }
    }
}

/// Global coordinates: AppKit uses bottom-left origin, CoreGraphics / ScreenCaptureKit use top-left.
var primaryHeight: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }
func toCG(_ r: NSRect) -> CGRect { CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height) }
func toNS(_ r: CGRect) -> NSRect { NSRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height) }

/// Our chrome (the island, hanging cards, the note bubble, live captions, the ink stage, flashes) can be captured by
/// other tools — ⌘⇧4, WeChat's screenshot, a screen share — so people can show and report it (the founder,
/// 2026-10-30: "otherwise I can't even screenshot it"). Blurt's own recordings, snaps and loupe stills leave it out
/// through their content filters (Recorder / Snap: every window of this process above the normal level).
let chromeSharing: NSWindow.SharingType = .readOnly

/// BLURT_TEST_BACKGROUND=1 (test copies run while someone works at the Mac): the app never takes the keyboard — no
/// activation, its windows go in behind everyone else's — and App Nap is held off so a hidden window still keeps time.
let testBackground: Bool = {
    let on = ProcessInfo.processInfo.environment["BLURT_TEST_BACKGROUND"] == "1"
    if on { backgroundActivity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "test run in the background") }
    return on
}()
private var backgroundActivity: NSObjectProtocol?

func activateApp() {
    if testBackground { return }
    if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
}

func hostNow() -> CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }


func pill(_ text: String, font: NSFont, fg: NSColor, bg: NSColor, at p: NSPoint, pad: CGFloat = 8, icon: BlurtIcon? = nil) -> NSRect {
    let s = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: fg])
    let sz = s.size()
    let iw = icon == nil ? 0 : pillIconWidth(font)
    let r = NSRect(x: p.x, y: p.y, width: sz.width + pad * 2 + iw, height: sz.height + pad)
    bg.setFill()
    NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
    if let icon = icon {     // a brand icon in front of the text (never an emoji)
        let side = (font.pointSize * 1.2).rounded()
        icon.image(size: side, color: fg).draw(in: NSRect(x: r.minX + pad, y: r.midY - side / 2, width: side, height: side),
                                               from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    s.draw(at: NSPoint(x: r.minX + pad + iw, y: r.minY + pad / 2))
    return r
}

/// Room an icon takes in a pill: the icon (1.2 × the font size) and a gap.
func pillIconWidth(_ font: NSFont) -> CGFloat { (font.pointSize * 1.2).rounded() + 6 }

/// The user guide (docs/guide.md on GitHub — its English half or its Chinese half, by the app's language): Help in the
/// menus and Settings → General, and the lines that point to one of its sections.
enum Help {
    static let repo = "https://github.com/AGIHunt/blurt"

    /// `section`: "update" (keeping the app and the skill current); nil = the top of the guide.
    static func guideURL(section: String? = nil) -> URL {
        let zh = Loc.language.hasPrefix("zh")
        let anchor: String
        switch section {
        case "update": anchor = zh ? "9-更新" : "9-updating"        // GitHub's anchors for "### 9. Updating" / "### 9. 更新"
        default: anchor = zh ? "中文" : "english"
        }
        return URL(string: "\(repo)/blob/main/docs/guide.md#" + (anchor.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? anchor))!
    }
}
