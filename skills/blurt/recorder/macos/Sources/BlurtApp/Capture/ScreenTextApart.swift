// ⌥C's reading in a process of its own, for when Vision fails in the running app (BlurtCore ScreenText.reading says why): this same app started
// with a flag, the picture on its stdin and the text on its stdout, nothing on disk. The same process gets Vision's model ready ahead of the first
// ⌥C (`prepare`).
import AppKit
import BlurtCore

enum ScreenTextApart {
    static let flag = "--read-text"
    /// compiling the model anew took up to 26 s on an overloaded Mac
    private static let patience = 60.0

    private struct Ask: Codable { var png: Data, words: [String] }

    /// Off the main thread.
    static func read(_ image: CGImage, words: [String]) -> ScreenText.Reading? { read(image, words: words, quality: .userInitiated) }

    private static func read(_ image: CGImage, words: [String], quality: QualityOfService) -> ScreenText.Reading? {
        guard let exe = Bundle.main.executableURL, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              let ask = try? JSONEncoder().encode(Ask(png: png, words: words)) else { return nil }
        let p = Process(), input = Pipe(), output = Pipe()
        p.executableURL = exe
        p.arguments = [flag]
        p.qualityOfService = quality
        p.standardInput = input
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let late = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + patience, execute: late)
        defer { late.cancel() }
        try? input.fileHandleForWriting.write(contentsOf: ask)
        try? input.fileHandleForWriting.close()
        let said = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? try? JSONDecoder().decode(ScreenText.Reading.self, from: said) : nil
    }

    // MARK: - Ahead of the first ⌥C
    //
    // macOS compiles Vision's model for the Neural Engine at an app's first reading, and again when macOS brings another model or empties the app's
    // Caches folder: 11–14 s on an M5 Max, with ⌥C waiting for it (2026-12-31, docs/design/screen-text.md §1a″). One line is read in a process of its
    // own a while after launch and after waking: 0.2 s when the model is there, and no memory kept here.

    private static var preparing = false
    private static var prepared: Date?
    /// macOS can bring another model while the app runs; a wake soon after the last time needn't ask again
    private static let again: TimeInterval = 6 * 3600

    /// On the main thread.
    static func prepare(_ why: String, after delay: TimeInterval) {
        guard !preparing, prepared.map({ Date().timeIntervalSince($0) > again }) ?? true else { return }
        preparing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            let skip: String? = ProcessInfo.processInfo.isLowPowerModeEnabled ? "low_power" : MemoryPressure.shared.recent ? "memory_pressure" : nil
            if let s = skip {
                preparing = false
                return emit(["event": "screen_text_prepare", "why": why, "skipped": s])
            }
            DispatchQueue.global(qos: .utility).async {
                let t0 = Date()
                let ok = sample().flatMap { read($0, words: [], quality: .utility) }.map { !$0.text.isEmpty } ?? false
                DispatchQueue.main.async {
                    preparing = false
                    if ok { prepared = Date() }
                    emit(["event": "screen_text_prepare", "why": why, "ok": ok, "ms": Int(Date().timeIntervalSince(t0) * 1000)])
                }
            }
        }
    }

    /// One line of text: with nothing to read, Vision doesn't load the model that reads.
    private static func sample() -> CGImage? {
        guard let c = CGContext(data: nil, width: 320, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 320, height: 200))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Blurt 123", attributes: [
            .font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black]))
        c.textPosition = CGPoint(x: 60, y: 86)
        CTLineDraw(line, c)
        return c.makeImage()
    }

    static func runCLI() -> Never {
        guard let ask = try? JSONDecoder().decode(Ask.self, from: FileHandle.standardInput.readDataToEndOfFile()),
              let image = NSBitmapImageRep(data: ask.png)?.cgImage, let r = try? ScreenText.reading(of: image, words: ask.words),
              let out = try? JSONEncoder().encode(r) else { exit(1) }
        FileHandle.standardOutput.write(out)
        exit(0)
    }
}
