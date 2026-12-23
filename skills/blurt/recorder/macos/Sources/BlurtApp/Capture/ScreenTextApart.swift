// ⌥C's reading in a process of its own, for when Vision fails in the running app (BlurtCore ScreenText.reading says why): this same app started
// with a flag, the picture on its stdin and the text on its stdout, nothing on disk.
import AppKit
import BlurtCore

enum ScreenTextApart {
    static let flag = "--read-text"
    /// compiling the model anew took up to 26 s on an overloaded Mac
    private static let patience = 60.0

    private struct Ask: Codable { var png: Data, words: [String] }

    /// Off the main thread.
    static func read(_ image: CGImage, words: [String]) -> ScreenText.Reading? {
        guard let exe = Bundle.main.executableURL, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              let ask = try? JSONEncoder().encode(Ask(png: png, words: words)) else { return nil }
        let p = Process(), input = Pipe(), output = Pipe()
        p.executableURL = exe
        p.arguments = [flag]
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

    static func runCLI() -> Never {
        guard let ask = try? JSONDecoder().decode(Ask.self, from: FileHandle.standardInput.readDataToEndOfFile()),
              let image = NSBitmapImageRep(data: ask.png)?.cgImage, let r = try? ScreenText.reading(of: image, words: ask.words),
              let out = try? JSONEncoder().encode(r) else { exit(1) }
        FileHandle.standardOutput.write(out)
        exit(0)
    }
}
