import SatelliteNebula
import Testing
import UIKit
@testable import Pawlaroid

@MainActor
struct PhotoPathEditorTests {
    private let year = PhotoPath.variables[2]

    /// An editor of the text, with its cursor at the | or its selection between two of them.
    private func editor(_ marked: String) -> PhotoPathEditor {
        let pieces = marked.components(separatedBy: "|")
        let editor = PhotoPathEditor(pieces.joined())
        editor.textView.selectedRange = NSRange(location: pieces[0].utf16.count, length: pieces.count > 2 ? pieces[1].utf16.count : 0)
        return editor
    }

    private func marked(_ editor: PhotoPathEditor) -> String {
        guard editor.textView.selectedRange.length == 0 else { return "a selection" }
        return (editor.textView.text as NSString).replacingCharacters(in: editor.textView.selectedRange, with: "|")
    }

    private func colored(_ editor: PhotoPathEditor) -> [String] {
        let text = editor.textView.textStorage
        var colored: [String] = []
        text.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: text.length)) { color, range, _ in
            if color as? UIColor == UIColor(.accentPrimary) { colored.append((text.string as NSString).substring(with: range)) }
        }
        return colored
    }

    /// Types the text the way the keyboard does.
    private func enter(_ text: String, in editor: PhotoPathEditor) {
        let view = editor.textView
        if editor.textView(view, shouldChangeTextIn: view.selectedRange, replacementText: text) { view.insertText(text) }
    }

    @Test("A path is changed once it differs from both the one it started as and the saved one")
    func isChanged() {
        let editor = editor("a|")
        #expect(!editor.isChanged(from: "a"))
        #expect(!editor.isChanged(from: "ab"))
        enter("b", in: editor)
        #expect(editor.isChanged(from: "a"))
        #expect(!editor.isChanged(from: "ab"))
    }

    @Test("A variable goes in at the cursor or in place of the selection, and the cursor lands after it", arguments: [
        ("a/|/b", "a/{YYYY}|/b"),
        ("|", "{YYYY}|"),
        ("|a", "{YYYY}|a"),
        ("a/|{MM}|/b", "a/{YYYY}|/b"),
        ("|a/b|", "{YYYY}|"),
        ("👩‍👩‍👧/Cafe\u{301}/|/b", "👩‍👩‍👧/Cafe\u{301}/{YYYY}|/b"),
    ])
    func addsVariable(before: String, after: String) {
        let editor = editor(before)
        editor.add(year)
        #expect(marked(editor) == after)
        #expect(editor.path.text == editor.textView.text)
    }

    @Test("The cursor starts at the end")
    func startsAtEnd() {
        #expect(marked(PhotoPathEditor("a/{MM}")) == "a/{MM}|")
    }

    @Test("Only whole variables are colored", arguments: [
        ("My {USER_ID}{MM}/{YEAR}{", ["{USER_ID}{MM}"]),
        ("{USER_ID/{MM}", ["{MM}"]),
        ("é👍🏽/{MM}\u{301}", ["{MM}"]),
        ("a/b", []),
    ])
    func colorsVariables(path: String, expected: [String]) {
        #expect(colored(PhotoPathEditor(path)) == expected)
    }

    @Test("A half-deleted variable loses its color and keeps the cursor, and undo brings both back")
    func halfDeleted() throws {
        let editor = editor("a/{YYYY}|/{MM}")
        editor.textView.deleteBackward()
        #expect(marked(editor) == "a/{YYYY|/{MM}")
        #expect(colored(editor) == ["{MM}"])
        try #require(editor.textView.undoManager).undo()
        #expect(editor.path.text == "a/{YYYY}/{MM}")
        #expect(colored(editor) == ["{YYYY}", "{MM}"])
    }

    @Test("Text typed after a variable isn't colored")
    func typedAfterVariable() {
        let editor = editor("a/{MM}|/b")
        enter("x", in: editor)
        #expect(marked(editor) == "a/{MM}x|/b")
        #expect(colored(editor) == ["{MM}"])
    }

    @Test("An added variable can be undone")
    func undoesVariable() throws {
        let editor = editor("a/|{MM}|/b")
        editor.add(year)
        try #require(editor.textView.undoManager).undo()
        #expect(editor.path.text == "a/{MM}/b")
    }

    @Test("Return adds nothing")
    func returnKey() {
        let editor = editor("a/|/b")
        enter("\n", in: editor)
        #expect(marked(editor) == "a/|/b")
    }

    @Test("A paste loses its line breaks and styles, and the cursor lands after it", .timeLimit(.minutes(1)))
    func paste() async throws {
        let editor = editor("a/|/b/c/d")
        let styled = NSAttributedString(string: "x\r\n{DD}\u{2028}y\n", attributes: [.foregroundColor: UIColor.red, .font: UIFont.systemFont(ofSize: 40)])
        editor.textView.paste(itemProviders: [NSItemProvider(object: styled)])
        while editor.path.text == "a//b/c/d" { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(marked(editor) == "a/x{DD}y|/b/c/d")
        #expect(colored(editor) == ["{DD}"])
        var fonts: Set<UIFont?> = []
        editor.textView.textStorage.enumerateAttribute(.font, in: NSRange(location: 0, length: editor.path.text.utf16.count)) { font, _, _ in fonts.insert(font as? UIFont) }
        #expect(fonts == [editor.textView.font])
    }
}
