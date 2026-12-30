// Model Studio's speech models: the measured ones by their product's names, the default first (docs/design/
// first-minute-speech.md §2.4). qwen3-asr-flash goes through its OpenAI-compatible API, the qwen-audio 3.1 ASR Flash model
// (2026-11) through its own HTTP API (transcribe.py dashscope_protocol); its models that only stream or read a file by URL
// can't be used. Storage: asr.cloud["qwen3-asr-flash"].model; "" always means the default, so a better default reaches
// everyone who didn't pick one. Another service's models: BlurtCore CloudSpeechModels.
import Foundation

struct CloudModelChoice: Hashable {
    let id: String
    /// the measurement's line (Dictation.strings `dictation.cloud.model.note.*`), nil = not measured
    let note: String?
    /// the product's name where the id is only an API's ("Qwen3-ASR Flash" for qwen3-asr-flash); nil: the id is the name
    var name: String? = nil
    var title: String { name ?? id }
}

enum CloudModels {
    static let dashScopeDefault = "qwen3-asr-flash"
    static let dashScope = [CloudModelChoice(id: dashScopeDefault, note: "speech.qwen3_asr", name: "Qwen3-ASR Flash"),
                            CloudModelChoice(id: "qwen-audio-3.1-asr-flash", note: "speech.qwen_audio_31", name: "Qwen Audio 3.1 ASR")]
}
