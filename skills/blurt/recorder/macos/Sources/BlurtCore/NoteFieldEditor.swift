// The note field's own editor (BlurtApp NoteBubble; NotePanel hands it out). The words heard are drawn in the field's place
// and become its text only when something is about to be done with them. A key press says so before it is dispatched
// (NoteKeys.stroke); everything else that puts text in or works on it comes straight here: the Edit menu with the mouse, the
// emoji panel, macOS's dictation, a service, a drop. Each asks `willAct` first — the words are the field's by the time the
// command runs, so it lands after them, and ⌘Z takes back that command alone.
//
// Its own, not the panel's shared one: what is set on it (the clear caret over the words heard) never shows in the project
// filter, which types in the same panel.
import AppKit

public final class NoteFieldEditor: NSTextView {
    /// Something is about to put text in, or to work on what is there. True: the words just became the field's text, the
    /// caret after them.
    public var willAct: ((NoteKeys.Stroke) -> Bool)?

    public static func make() -> NoteFieldEditor {
        let e = NoteFieldEditor(frame: .zero)
        e.isFieldEditor = true
        return e
    }

    /// A place worked out before the words came in is no place any more: at the caret. (An input method also sends an
    /// empty text, to end a composition: that is no insertion.)
    private func place(_ r: NSRange, for string: Any) -> NSRange {
        let empty = ((string as? NSAttributedString)?.length ?? (string as? NSString)?.length ?? 0) == 0
        return !empty && willAct?(.inserts) == true ? NSRange(location: NSNotFound, length: 0) : r
    }

    public override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: place(replacementRange, for: string))
    }
    public override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: place(replacementRange, for: string))
    }
    public override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        _ = willAct?(.inserts)
        return super.readSelection(from: pboard, type: type)
    }
    public override func paste(_ sender: Any?) { _ = willAct?(.inserts); super.paste(sender) }
    public override func pasteAsPlainText(_ sender: Any?) { _ = willAct?(.inserts); super.pasteAsPlainText(sender) }
    public override func pasteAsRichText(_ sender: Any?) { _ = willAct?(.inserts); super.pasteAsRichText(sender) }
    public override func selectAll(_ sender: Any?) { _ = willAct?(.edits); super.selectAll(sender) }
    public override func copy(_ sender: Any?) { _ = willAct?(.edits); super.copy(sender) }
    public override func cut(_ sender: Any?) { _ = willAct?(.edits); super.cut(sender) }
    public override func delete(_ sender: Any?) { _ = willAct?(.edits); super.delete(sender) }
}
