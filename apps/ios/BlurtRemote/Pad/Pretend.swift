// Debug builds only: the main screen as if a computer were connected, for layout work and screenshots without one (apps/ios/README.md
// §Develop). `SIMCTL_CHILD_BLURT_REMOTE_PRETEND=1` lights the keys; `=screen` also shows a made-up desktop where the picture goes.
// Tests set the fold here, since a simulator without one can't report it.
#if DEBUG
import BlurtRemoteKit
import UIKit

enum Pretend {
    static var connected = ProcessInfo.processInfo.environment["BLURT_REMOTE_PRETEND"] != nil
    static var screen = ["screen", "chat"].contains(ProcessInfo.processInfo.environment["BLURT_REMOTE_PRETEND"])
    /// `=chat`: the desktop is somebody's message being written, in type large enough to read on a phone
    static let chat = ProcessInfo.processInfo.environment["BLURT_REMOTE_PRETEND"] == "chat"
    /// `BLURT_REMOTE_PRETEND_BOARD=1`: with the computer keyboard out
    static var board = ProcessInfo.processInfo.environment["BLURT_REMOTE_PRETEND_BOARD"] != nil
    /// stands in for UIKit's reserved regions
    static var surround: PadSurround?
    /// and for the safe area: a render of another device's room on whatever simulator runs the tests
    static var safe: UIEdgeInsets?
    /// `BLURT_REMOTE_PRETEND_DISPLAYS=1`: a laptop with a monitor beside it, for the display switcher
    static let displays: [RemoteDisplay] = ProcessInfo.processInfo.environment["BLURT_REMOTE_PRETEND_DISPLAYS"] == nil ? [] : [
        RemoteDisplay(id: "1", name: "Built-in Retina Display", x: 0, y: 0, width: 1728, height: 1117, main: true),
        RemoteDisplay(id: "2", name: "DELL P2725QE", x: 1728, y: -523, width: 2560, height: 1440, main: false),
    ]
    /// `BLURT_REMOTE_PRETEND_TRANSFERS=1`: the Transfer sheet's list filled with each kind of row, and a computer that takes files and gives its
    /// clipboard; `=sheet` opens the sheet, `=toast` shows the pad's toast for an image copied (docs/design/remote-files.md)
    static let transfers = ProcessInfo.processInfo.environment["BLURT_REMOTE_PRETEND_TRANSFERS"]

    /// `BLURT_REMOTE_PRETEND_EDIT=listening|words|working|applied|change|longchange|preview|copied|undone|nothing|failed|refused|typed|alone|dictating|old`, with BLURT_REMOTE_TEST_HOST: voice edit at that
    /// point, through what a computer would have said (docs/design/voice-edit.md). `old`: a computer that can't do it
    static let edit = ProcessInfo.processInfo.environment["BLURT_REMOTE_PRETEND_EDIT"]

    static func fillEdit() {
        guard let e = edit else { return }
        let l = Link.shared, zh = Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true
        if e == "old" { return l.pretend(features: []) }
        func take() {
            l.press(.edit, down: true)
            l.press(.edit, down: false)
            l.pretend(.dictation(.listening))
            // the level comes and goes as a voice does
            l.pretend(.level(0.55))
        }
        switch e {
        case "listening": take()
        case "words":
            take()
            l.pretend(.live(committed: zh ? "把时间改成周四下午三点，" : "Move it to Thursday at three, ", pending: zh ? "最后一句短一点" : "and make the last"))
        case "working":
            take()
            l.pretend(.live(committed: zh ? "把时间改成周四下午三点，最后一句短一点" : "Move it to Thursday at three, and make the last sentence shorter", pending: ""))
            l.pretend(.dictation(.polishing))
        case "typed": l.pretend(.typed(dictated(zh: zh)))
        case "alone":
            l.pretend(.typed(dictated(zh: zh)))
            l.pretendOver()
        case "dictating":
            l.pretend(.dictation(.listening))
            l.pretend(.live(committed: zh ? "初稿我今晚发出来，" : "I’ll send the first draft tonight, ", pending: zh ? "大家明天" : "please take"))
        case "preview": l.pretend(.edited(outcome: .preview, changes: 1, text: zh
            ? "各位好：\n\n发布会改到周四下午三点，地点不变，仍在三楼会议室。请在周三中午前确认各自的演示内容，并把最终版幻灯片放进共享文件夹。\n\n如果时间不合适，请今天回复我，我来协调。\n\n谢谢。"
            : "Hi all,\n\nThe launch review has moved to Thursday at 3 pm, in the same room on the third floor. Please confirm your demos by Wednesday noon and put the final slides in the shared folder.\n\nIf the new time doesn’t work for you, reply today and I’ll sort it out.\n\nThanks."))
        case "applied": l.pretend(.edited(outcome: .applied, changes: 3))
        case "change": l.pretend(.edited(outcome: .applied, changes: 1, text: zh ? "三点 → 四点" : "three → four"))
        case "longchange": l.pretend(.edited(outcome: .applied, changes: 1, text: zh ? "大家明天上午看一下 → 大家周四下午三点前看一下" : "take a look tomorrow morning → take a look by Thursday at three"))
        case "refused":
            take()
            l.pretend(.dictation(.idle))
            l.pretend(.notice(zh ? "未找到要修改的内容。" : "Couldn’t find the text to change."))
            l.pretend(.edited(outcome: .failed, changes: 0))
        default: if let o = RemoteEditOutcome(rawValue: e) { l.pretend(.edited(outcome: o, changes: 0)) }
        }
    }

    /// `BLURT_REMOTE_PRETEND_SIZE=375x667`: the app in that much of the screen, for a phone there's no simulator of
    static let size: CGSize? = ProcessInfo.processInfo.environment["BLURT_REMOTE_PRETEND_SIZE"].flatMap {
        let p = $0.split(separator: "x").compactMap { Double($0) }
        return p.count == 2 ? CGSize(width: p[0], height: p[1]) : nil
    }

    private static func message(aspect: CGFloat) -> UIImage {
        let w: CGFloat = 1512, h = (w / aspect).rounded(), f = UIGraphicsImageRendererFormat()
        f.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).image { _ in
            func fill(_ c: UIColor, _ r: CGRect, _ radius: CGFloat = 0) { c.setFill(); UIBezierPath(roundedRect: r, cornerRadius: radius).fill() }
            func say(_ t: String, _ r: CGRect, _ size: CGFloat = 44, _ c: UIColor = .init(white: 0.12, alpha: 1), _ weight: UIFont.Weight = .regular) {
                (t as NSString).draw(with: r, options: .usesLineFragmentOrigin, attributes: [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: c], context: nil)
            }
            fill(UIColor(red: 0.42, green: 0.52, blue: 0.62, alpha: 1), CGRect(x: 0, y: 0, width: w, height: h))
            fill(UIColor(white: 0.98, alpha: 1), CGRect(x: 40, y: 40, width: w - 80, height: h - 80), 24)
            for (i, c) in [UIColor.systemRed, .systemYellow, .systemGreen].enumerated() { fill(c, CGRect(x: 72 + CGFloat(i) * 40, y: 68, width: 24, height: 24), 12) }
            say("项目讨论", CGRect(x: 230, y: 56, width: 600, height: 60), 40, .init(white: 0.2, alpha: 1), .semibold)
            fill(UIColor(white: 0.9, alpha: 1), CGRect(x: 40, y: 124, width: w - 80, height: 2))
            fill(UIColor(white: 0.91, alpha: 1), CGRect(x: 80, y: 160, width: 900, height: 92), 26)
            say("方案的初稿什么时候能看到？", CGRect(x: 112, y: 178, width: 860, height: 60))
            fill(UIColor(red: 0.16, green: 0.5, blue: 0.95, alpha: 1), CGRect(x: w - 80 - 560, y: 284, width: 560, height: 92), 26)
            say("今晚写完，稍等。", CGRect(x: w - 80 - 528, y: 302, width: 520, height: 60), 44, .white)
            let box = CGRect(x: 80, y: 430, width: w - 160, height: 250)
            fill(UIColor(white: 0.8, alpha: 1), box, 26)
            fill(.white, box.insetBy(dx: 3, dy: 3), 23)
            let written = edit != nil
            say(written ? dictated(zh: true) : "发消息", box.insetBy(dx: 32, dy: 26), 44, written ? .init(white: 0.12, alpha: 1) : .init(white: 0.65, alpha: 1))
        }
    }

    private static func dictated(zh: Bool) -> String {
        zh ? "初稿我今晚发出来，大家明天上午看一下，有问题直接在文档里评论。" : "I’ll send the first draft tonight. Please take a look tomorrow morning and comment in the doc."
    }

    /// The rows: one going out in a batch, the next waiting, photos being prepared, one paused each way (Continue on the one going out),
    /// one coming in, two received, one sent, one that couldn't go.
    static func fillTransfers(peer: String) {
        let docs = Link.documents, now = Date()
        // received files that exist, so a tap has something to open
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300)).jpegData(withCompressionQuality: 0.8) { c in
            UIColor(red: 0.95, green: 0.93, blue: 0.86, alpha: 1).setFill()
            c.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
            ("3. 解方程 2x + 5 = 17" as NSString).draw(at: CGPoint(x: 30, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 26), .foregroundColor: UIColor.darkGray])
        }
        try? photo.write(to: docs.appendingPathComponent("作业 3.jpg"))
        try? Data("报价".utf8).write(to: docs.appendingPathComponent("Q4 报价单.xlsx"))
        func r(_ id: String, _ name: String, _ size: Int, _ done: Int, incoming: Bool, _ phase: TransferRow.Phase, index: Int? = nil, count: Int? = nil,
               file: String? = nil, left: Double? = nil, ago: Double) -> TransferRow {
            TransferRow(id: id, wire: id, name: name, size: size, done: done, incoming: incoming, phase: phase, index: index, count: count, peer: peer,
                        file: file, at: now.addingTimeInterval(-ago), secondsLeft: left)
        }
        Transfers.shared.pretend([
            r("out-1", "片段 2.mov", 412_000_000, 148_000_000, incoming: false, .going, index: 2, count: 3, left: 184, ago: 10),
            r("out-2", "片段 3.mov", 236_000_000, 0, incoming: false, .waiting, index: 3, count: 3, ago: 10),
            r("in-1", "设计稿.zip", 86_000_000, 35_000_000, incoming: true, .going, left: 42, ago: 30),
            r("prep-1", String(localized: "\(3) items"), 0, 0, incoming: false, .preparing, ago: 5),
            r("out-3", "Q3 汇报.key", 52_000_000, 31_700_000, incoming: false, .paused, ago: 60),
            r("in-4", "课堂录音.m4a", 64_000_000, 20_500_000, incoming: true, .paused, ago: 90),
            r("in-2", "作业 3.jpg", photo.count, photo.count, incoming: true, .done, file: "作业 3.jpg", ago: 300),
            r("in-3", "Q4 报价单.xlsx", 48_200, 48_200, incoming: true, .done, file: "Q4 报价单.xlsx", ago: 900),
            r("out-4", "合同扫描.pdf", 2_400_000, 2_400_000, incoming: false, .done, ago: 1800),
            r("out-5", "旧备份.zip", 5_100_000_000, 0, incoming: false, .failed("too_big"), ago: 3600),
        ])
    }

    /// `BLURT_REMOTE_PRETEND_TURN=left|right|down`: the window turns that way once it's up, for screenshots of a simulator nobody turns
    static func turn(_ s: UIWindowScene?) {
        guard let t = ProcessInfo.processInfo.environment["BLURT_REMOTE_PRETEND_TURN"], let s else { return }
        let o: UIInterfaceOrientationMask = t == "left" ? .landscapeLeft : t == "right" ? .landscapeRight : t == "down" ? .portraitUpsideDown : .portrait
        s.requestGeometryUpdate(.iOS(interfaceOrientations: o))
    }

    /// A desktop of the computer's shape: a menu bar, a terminal with an agent at work, an editor beside it. Nothing personal.
    static func desktop(aspect: CGFloat) -> UIImage {
        if chat { return message(aspect: aspect) }
        let w: CGFloat = 1512, h = (w / aspect).rounded()
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).image { c in
            let g = c.cgContext
            let wall = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor(red: 0.16, green: 0.22, blue: 0.36, alpha: 1).cgColor,
                                                                                     UIColor(red: 0.42, green: 0.30, blue: 0.46, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
            g.drawLinearGradient(wall, start: .zero, end: CGPoint(x: w, y: h), options: [])
            UIColor(white: 0.1, alpha: 0.55).setFill()
            g.fill(CGRect(x: 0, y: 0, width: w, height: 30))
            let bar: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: UIColor.white]
            ("  Terminal     File   Edit   View   Window   Help" as NSString).draw(at: CGPoint(x: 18, y: 6), withAttributes: bar)
            ("Mon 9:41" as NSString).draw(at: CGPoint(x: w - 110, y: 6), withAttributes: bar)

            func window(_ r: CGRect, title: String, dark: Bool, lines: [(String, UIColor)], size: CGFloat) {
                let p = UIBezierPath(roundedRect: r, cornerRadius: 12)
                g.saveGState()
                g.setShadow(offset: CGSize(width: 0, height: 10), blur: 30, color: UIColor(white: 0, alpha: 0.45).cgColor)
                (dark ? UIColor(red: 0.09, green: 0.09, blue: 0.11, alpha: 1) : UIColor(white: 0.97, alpha: 1)).setFill()
                p.fill()
                g.restoreGState()
                for (i, c) in [UIColor.systemRed, .systemYellow, .systemGreen].enumerated() {
                    c.setFill()
                    UIBezierPath(ovalIn: CGRect(x: r.minX + 16 + CGFloat(i) * 20, y: r.minY + 13, width: 12, height: 12)).fill()
                }
                (title as NSString).draw(at: CGPoint(x: r.midX - CGFloat(title.count) * 3.6, y: r.minY + 10),
                                         withAttributes: [.font: UIFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: dark ? UIColor(white: 0.7, alpha: 1) : UIColor(white: 0.35, alpha: 1)])
                var y = r.minY + 46
                for (t, col) in lines {
                    (t as NSString).draw(at: CGPoint(x: r.minX + 20, y: y), withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: size, weight: .regular), .foregroundColor: col])
                    y += size * 1.55
                    if y > r.maxY - 20 { break }
                }
            }
            let grey = UIColor(white: 0.62, alpha: 1), white = UIColor(white: 0.92, alpha: 1), mint = UIColor(red: 0.38, green: 0.86, blue: 0.74, alpha: 1)
            let orange = UIColor(red: 0.96, green: 0.62, blue: 0.38, alpha: 1)
            window(CGRect(x: 40, y: 60, width: w * 0.5, height: h - 100), title: "~/projects/notes — claude", dark: true, lines: [
                ("> Add a dark mode toggle to the settings page", white),
                ("", grey),
                ("● I'll look at how settings are laid out first.", mint),
                ("  Read src/settings/SettingsView.swift (212 lines)", grey),
                ("  Read src/theme/Theme.swift (88 lines)", grey),
                ("", grey),
                ("● The theme already has light and dark palettes.", mint),
                ("  I'll add a toggle that switches between them", white),
                ("  and remembers the choice.", white),
                ("", grey),
                ("  Update src/settings/SettingsView.swift", orange),
                ("   + Toggle(\"Dark Mode\", isOn: $prefs.dark)", mint),
                ("   + .onChange(of: prefs.dark) { theme.apply($0) }", mint),
                ("", grey),
                ("  Run swift test", orange),
                ("   Executed 48 tests, with 0 failures", grey),
                ("", grey),
                ("● Done. The toggle is under Appearance.", mint),
                ("", grey),
                ("> ▌", white),
            ], size: 17)
            window(CGRect(x: w * 0.5 + 64, y: 90, width: w * 0.5 - 104, height: h - 160), title: "SettingsView.swift", dark: false, lines: [
                ("struct SettingsView: View {", UIColor(red: 0.6, green: 0.2, blue: 0.6, alpha: 1)),
                ("    @ObservedObject var prefs: Prefs", UIColor(white: 0.25, alpha: 1)),
                ("", grey),
                ("    var body: some View {", UIColor(white: 0.25, alpha: 1)),
                ("        Form {", UIColor(white: 0.25, alpha: 1)),
                ("            Section(\"Appearance\") {", UIColor(red: 0.75, green: 0.2, blue: 0.15, alpha: 1)),
                ("                Toggle(\"Dark Mode\",", UIColor(red: 0.75, green: 0.2, blue: 0.15, alpha: 1)),
                ("                       isOn: $prefs.dark)", UIColor(white: 0.25, alpha: 1)),
                ("            }", UIColor(white: 0.25, alpha: 1)),
                ("            Section(\"Account\") {", UIColor(red: 0.75, green: 0.2, blue: 0.15, alpha: 1)),
                ("                Text(\"Signed in\")", UIColor(white: 0.25, alpha: 1)),
                ("            }", UIColor(white: 0.25, alpha: 1)),
                ("        }", UIColor(white: 0.25, alpha: 1)),
                ("    }", UIColor(white: 0.25, alpha: 1)),
                ("}", UIColor(white: 0.25, alpha: 1)),
            ], size: 15)
        }
    }
}
#endif
