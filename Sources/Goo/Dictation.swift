import AppKit

/// Types transcribed text into whatever app the user is in.
///
/// Paste is used rather than synthesising each keystroke: it is instant, and it
/// survives text fields that fight with rapid synthetic key events. The user's
/// clipboard is put back afterwards.
enum Dictation {
    static func insert(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let pasteboard = NSPasteboard.general
        let saved = copyEverything(from: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(trimmed, forType: .string)

        pressCommandV()

        // Restoring immediately races the paste, so give the target app a moment.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            pasteboard.clearContents()
            if !saved.isEmpty {
                pasteboard.writeObjects(saved)
            }
        }
    }

    /// Takes a copy of the whole pasteboard, not just its text.
    ///
    /// Only the string was being saved and put back, so dictating a sentence
    /// while an image, a file, or anything with formatting was on the clipboard
    /// destroyed it — silently, and after the fact, which is the worst way to
    /// lose something somebody deliberately copied.
    ///
    /// Every representation of every item is kept, because an item usually
    /// carries several — a copied cell is text and HTML and a private type the
    /// source application understands — and putting back only one of them
    /// quietly downgrades what the user had.
    private static func copyEverything(from pasteboard: NSPasteboard) -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
    }

    private static func pressCommandV() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let vKey: CGKeyCode = 0x09
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
