// The key that cancels a take (record.dictation.cancel_key; docs/design/dictation.md §Trigger).
import AppKit
import Carbon.HIToolbox

/// Esc; ⌃Esc or ⇧Esc for people whose Esc means something in the app they dictate into (Claude Code: Esc stops the
/// running turn) — a mistimed Esc, after the take ended, then can't reach it as a cancel the user meant for Blurt; or any
/// combination or F-key of the user's own. Plain Esc is any other key then.
public struct DictationCancelKey: RawRepresentable, Hashable {
    public let combo: KeyCombo

    public static let esc = DictationCancelKey(combo: KeyCombo(mods: 0, code: kVK_Escape)!)
    public static let controlEsc = DictationCancelKey(combo: KeyCombo(mods: controlKey, code: kVK_Escape)!)
    public static let shiftEsc = DictationCancelKey(combo: KeyCombo(mods: shiftKey, code: kVK_Escape)!)
    /// what a picker lists
    public static let presets = [esc, controlEsc, shiftEsc]

    public init(combo: KeyCombo) { self.combo = combo }

    /// As stored: the presets' own names, else the combination ("ctrl+.", "F6").
    public var rawValue: String {
        // (by `combo`: == on a RawRepresentable type is == on this)
        switch combo {
        case Self.esc.combo: return "esc"
        case Self.controlEsc.combo: return "ctrl_esc"
        case Self.shiftEsc.combo: return "shift_esc"
        default: return combo.spec
        }
    }
    public init?(rawValue: String) {
        if let p = Self.presets.first(where: { $0.rawValue == rawValue }) { self = p; return }
        guard let c = KeyCombo.parse(rawValue), c.reserved == nil else { return nil }
        self.init(combo: c)
    }

    public var label: String { combo.label }

    /// A key press cancels: Esc with at least its modifiers (Esc itself with any), another key with exactly its own.
    public func matches(code: Int, flags: NSEvent.ModifierFlags) -> Bool {
        guard code == combo.code else { return false }
        let m = KeyCombo.carbonMods(flags)
        return combo.isEscape ? m & combo.mods == combo.mods : m == combo.mods
    }
}
