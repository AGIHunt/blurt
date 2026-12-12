// Whether Blurt is listening or recording: a dictation, a voice note, a capture's note, the Lab (every NoteVoice, the
// phone's microphone included), or a screen recording, from its countdown on. The history's player (DictationPlayer)
// goes silent on it, so a recording played back is never heard by the mic.
import AppKit
import BlurtCore

enum MicUse {
    /// Posted as it starts (before the microphone opens, on the caller's thread) and as it ends.
    static let changed = Notification.Name("dev.blurt.mic-use.changed")
    private static let voices = NSHashTable<NoteVoice>.weakObjects()

    static var active: Bool { (NSApp.delegate as? App)?.rec != nil || voices.allObjects.contains(where: \.running) }

    /// A NoteVoice started or stopped (its `running`; main thread).
    static func voiceChanged(_ v: NoteVoice) {
        if v.running { voices.add(v) } else { voices.remove(v) }
        NotificationCenter.default.post(name: changed, object: nil)
    }
}
