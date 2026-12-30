// Which key a cloud speech request may carry, and where it may go (2026-12-30): a key belongs to the service it was typed for.
// Before, changing the service from Groq to OpenAI with the key field left empty sent Groq's key to OpenAI, and removing
// Groq's key moved the recordings to OpenAI when that was connected for polish. Pure, so the rules are unit-tested.
import Foundation

public enum CloudSpeechKeys {
    /// The same service: scheme, host and port (a path or a trailing slash doesn't change who gets the key).
    public static func sameService(_ a: String, _ b: String) -> Bool {
        func at(_ s: String) -> [String]? {
            guard let u = URLComponents(string: s.trimmingCharacters(in: .whitespacesAndNewlines)), let scheme = u.scheme?.lowercased(),
                  let host = u.host?.lowercased(), !host.isEmpty else { return nil }
            return [scheme, host, String(u.port ?? (scheme == "http" ? 80 : 443))]
        }
        guard let x = at(a), let y = at(b) else { return false }
        return x == y
    }

    public enum Source: Equatable {
        /// the OpenAI-compatible speech connection, with its own key
        case own
        /// OpenAI, connected under Cloud model APIs
        case openAI
        case none
    }

    /// Who the OpenAI-compatible recogniser asks. `own`: that connection's address when the user set one up (nil: never),
    /// `ownKey`: its key is there; `openAI`: the connected OpenAI's address (nil: not connected, or without its key).
    public static func source(own: String?, ownKey: Bool, openAI: String?) -> Source {
        if ownKey { return .own }
        guard let openAI else { return .none }
        // a connection to another company whose key is gone stays without one: never OpenAI in its place
        if let own, !sameService(own, openAI) { return .none }
        return .openAI
    }
}
