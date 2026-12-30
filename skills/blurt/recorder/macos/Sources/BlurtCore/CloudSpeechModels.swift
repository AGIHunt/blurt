// Speech recognition on a connected service (Settings → Models & API, 2026-12-31; docs/design/system.md §3.4): a service is
// connected once, whatever it is for, and each job picks a model on it. Model Studio and Volcengine Speech have recognisers
// of their own ("qwen3-asr-flash", "volcengine-seedasr"); any OpenAI-compatible service is asked by a model id that names it,
// "cloud:<service id>:<model>" (transcribe.py service_entry), so two jobs can be on two companies and neither moves the
// other's recordings. Pure, so the rules are unit-tested (CloudSpeechModelsTests).
import Foundation

public enum CloudSpeechModels {
    public static let prefix = "cloud:"

    public static func id(service: String, model: String) -> String { prefix + service + ":" + model }

    /// "cloud:groq:whisper-large-v3-turbo" → ("groq", "whisper-large-v3-turbo"); nil: a model of the catalogue. A model's own
    /// id may have a ":", a service's never does.
    public static func parts(_ id: String?) -> (service: String, model: String)? {
        guard let id, id.hasPrefix(prefix) else { return nil }
        let p = id.dropFirst(prefix.count).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard p.count == 2, !p[0].isEmpty, !p[1].trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return (p[0], p[1])
    }

    /// The service can be asked to recognise speech: one with a recogniser Blurt knows, or the user's own address.
    public static func hears(_ p: CloudPreset) -> Bool { p.speech || p.id == "custom-openai" }

    /// Asked by "cloud:<service>:<model>" (OpenAI's /audio/transcriptions), not by a recogniser of its own.
    public static func byService(_ p: CloudPreset) -> Bool { hears(p) && CloudServiceUse.recognizer(preset: p.id) == nil }

    /// The service's own recognition models, its default first; only at its own address (a relay may have others).
    public static func known(_ s: CloudService) -> [String] {
        guard let home = s.endpoint?.baseURL, CloudSpeechKeys.sameService(home, s.effectiveBaseURL) else { return [] }
        return known(preset: s.preset)
    }
    public static func known(preset: String) -> [String] {
        switch preset {
        case "openai": return ["gpt-transcribe", "whisper-1"]
        case "groq": return ["whisper-large-v3-turbo", "whisper-large-v3"]
        default: return []
        }
    }

    /// The models the recognition menu lists for a connected service: its default, then the ones added on it.
    public static func listed(_ s: CloudService) -> [String] {
        guard byService(s.info) else { return [] }
        let first = known(s).prefix(1)
        return first + s.added(.speech).filter { !first.contains($0) }
    }
}

/// The one-time move of the speech-only connection (asr.cloud["openai-compatible"], v1.0.4–1.5.2) into the list of services,
/// so nobody types a key again.
public enum CloudSpeechMove {
    public struct Plan: Equatable {
        public let service: CloudService
        public let model: String
        /// the key saved for speech goes to this new service (false: one already connected, with the same key)
        public let new: Bool
        public init(service: CloudService, model: String, new: Bool) { self.service = service; self.model = model; self.new = new }
    }

    /// `own`: that connection's address and model with its key in (nil: none, or its key is gone). `sameKey`: a connected
    /// service whose key is that one. `openAI`: OpenAI connected with its key, whose key speech used when there was no `own`.
    public static func plan(own: (base: String, model: String)?, sameKey: (CloudService) -> Bool, openAI: CloudService?,
                            openAIModel: String, inUse: Bool, setup: CloudSetup) -> Plan? {
        guard let own else {
            guard inUse, let o = openAI else { return nil }
            return Plan(service: o, model: openAIModel, new: false)
        }
        guard !own.base.isEmpty, !own.model.isEmpty else { return nil }
        if let s = setup.services.first(where: { CloudSpeechModels.byService($0.info) && CloudSpeechKeys.sameService($0.effectiveBaseURL, own.base) && sameKey($0) }) {
            return Plan(service: s, model: own.model, new: false)
        }
        let taken = Set(setup.services.map(\.preset)), ids = Set(setup.services.map(\.id))
        for p in ["openai", "groq"] where !taken.contains(p) {
            guard let home = CloudPreset.preset(p)?.endpoint(nil)?.baseURL, CloudSpeechKeys.sameService(home, own.base) else { continue }
            return Plan(service: CloudService(id: CloudService.newID(preset: p, taken: ids), preset: p, baseURL: own.base == home ? "" : own.base),
                        model: own.model, new: true)
        }
        return Plan(service: CloudService(id: CloudService.newID(preset: "custom-openai", taken: ids), preset: "custom-openai", baseURL: own.base),
                    model: own.model, new: true)
    }
}
