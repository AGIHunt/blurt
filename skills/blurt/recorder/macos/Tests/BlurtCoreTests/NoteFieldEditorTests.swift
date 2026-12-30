// BlurtCore/NoteFieldEditor.swift: whatever puts text into the note's field over the words heard lands after them — a paste, the
// emoji panel, a dead key — and what works on text has them to work on. A real text field in a panel that is never shown;
// `willAct` does what BlurtApp's NoteBubble does with the words.
import AppKit
import XCTest
@testable import BlurtCore

final class NoteFieldEditorTests: XCTestCase {
    private final class Panel: NSPanel {
        weak var note: NSTextField?
        let editor = NoteFieldEditor.make()
        override var canBecomeKey: Bool { true }
        override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
            if let f = note, object as AnyObject? === f { return editor }
            return super.fieldEditor(createFlag, for: object)
        }
    }
    private var panel: Panel!
    private var field: NSTextField!, filter: NSTextField!
    private var ed: NoteFieldEditor { panel.editor }
    /// the words on the screen, until something takes them
    private var heard: String?
    private var asked: [NoteKeys.Stroke] = []
    private let caret = NSRange(location: NSNotFound, length: 0)

    override func setUp() {
        _ = NSApplication.shared
        panel = Panel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 60))
        filter = NSTextField(frame: NSRect(x: 0, y: 60, width: 200, height: 20))
        panel.note = field
        panel.contentView?.addSubview(field)
        panel.contentView?.addSubview(filter)
        asked = []
        ed.willAct = { [unowned self] s in
            asked.append(s)
            guard let w = heard, NoteKeys.State(mode: .fresh, voice: .words).takesWords(before: s) else { return false }
            heard = nil
            let r = NoteWords.settle(w, over: nil, field: field.stringValue, selection: ed.selectedRange())!
            field.stringValue = r.text
            ed.setSelectedRange(r.selection)
            field.placeholderString = "Note"
            return true
        }
        panel.makeFirstResponder(field)
        field.placeholderString = "the button is grey"
        heard = "the button is grey"
    }

    override func tearDown() { panel.makeFirstResponder(nil); panel.close(); panel = nil }

    func testAPasteLandsAfterTheWordsAndIsUndoneAlone() {
        let pb = NSPasteboard(name: .init("dev.blurt.test.note.\(getpid())"))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString(", make it blue", forType: .string)
        XCTAssertTrue(ed.readSelection(from: pb))           // what Paste, a service and a drop come down to
        XCTAssertEqual(field.stringValue, "the button is grey, make it blue")
        XCTAssertEqual(ed.selectedRange(), NSRange(location: 32, length: 0))
        ed.undoManager?.undo()
        XCTAssertEqual(field.stringValue, "the button is grey")
    }

    func testTheEmojiPanelAndDictationLandAfterTheWords() {
        // (with a place worked out while the field was empty)
        ed.insertText("🙂", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(field.stringValue, "the button is grey🙂")
    }

    func testADeadKeyComposesAfterTheWords() {
        ed.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: caret)
        XCTAssertTrue(ed.hasMarkedText())
        XCTAssertEqual(ed.string, "the button is grey´")
        ed.insertText("é", replacementRange: caret)
        XCTAssertEqual(field.stringValue, "the button is greyé")
    }

    func testSelectAllThenTypingReplacesTheWords() {
        ed.selectAll(nil)
        XCTAssertEqual(ed.selectedRange(), NSRange(location: 0, length: 18))
        ed.insertText("blue", replacementRange: caret)
        XCTAssertEqual(field.stringValue, "blue")
    }

    /// An input method that began before anything was said commits beside the words: they are put in before its text, from the
    /// field's own "text changed" (NoteBubble.textChanged, NoteKeys .joinWords), and the caret stays after it.
    func testACompositionThatBeganBeforeTheWords() {
        final class Watch: NSObject, NSTextFieldDelegate {
            var changed: () -> Void = {}
            func controlTextDidChange(_ n: Notification) { changed() }
        }
        let watch = Watch()
        field.delegate = watch
        heard = nil
        ed.setMarkedText("gai lan", selectedRange: NSRange(location: 7, length: 0), replacementRange: caret)
        watch.changed = { [unowned self] in
            guard !ed.hasMarkedText(), let r = NoteWords.settle("按钮太灰了", over: nil, field: field.stringValue, selection: ed.selectedRange()) else { return }
            watch.changed = {}
            field.stringValue = r.text
            ed.setSelectedRange(r.selection)
        }
        ed.insertText("改蓝", replacementRange: caret)
        XCTAssertEqual(field.stringValue, "按钮太灰了改蓝")
        XCTAssertEqual(ed.selectedRange(), NSRange(location: 7, length: 0))
        ed.insertText("色", replacementRange: caret)
        XCTAssertEqual(field.stringValue, "按钮太灰了改蓝色")
    }

    /// Something was said and nothing is on the screen yet: only the prompt changes, in the middle of the insertion.
    func testTypingWhileTheWordsAreStillToCome() {
        ed.willAct = { [unowned self] _ in
            guard heard != nil else { return false }
            heard = nil
            field.placeholderString = ""
            return true
        }
        ed.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: caret)
        XCTAssertTrue(ed.hasMarkedText())
        ed.insertText("é", replacementRange: caret)
        ed.insertText("a ", replacementRange: caret)
        XCTAssertEqual(field.stringValue, "éa ")
        XCTAssertEqual(ed.selectedRange(), NSRange(location: 3, length: 0))
    }

    /// The keyboard coming to the field, its text or its prompt set, an input method ending with nothing: none of it is the user's.
    func testNothingElseTakesTheWords() {
        panel.makeFirstResponder(filter)
        panel.makeFirstResponder(field)
        field.placeholderString = "the button is grey and small"
        field.stringValue = ""
        ed.insertText("", replacementRange: caret)
        ed.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: caret)
        ed.undoManager?.undo()
        XCTAssertEqual(asked, [])
        XCTAssertNotNil(heard)
    }

    func testTheClearCaretStaysOutOfTheFilter() {
        XCTAssertTrue(field.currentEditor() === ed)
        ed.insertionPointColor = .clear
        panel.makeFirstResponder(filter)
        let other = filter.currentEditor() as? NSTextView
        XCTAssertNotNil(other)
        XCTAssertFalse(other === ed)
        XCTAssertNotEqual(other?.insertionPointColor, .clear)
    }
}
