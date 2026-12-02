import Foundation

/// One part of a word-level diff: unchanged text, or one change.
public enum DiffPiece: Equatable, Sendable {
    case same(String)
    case change(Edit)
}

/// A change from the original text to the corrected text. One side can be empty.
public struct Edit: Hashable, Sendable {
    public var original: String
    public var replacement: String

    public init(original: String, replacement: String) {
        self.original = original
        self.replacement = replacement
    }

    /// The edit without the whitespace at each end, for display and as a key for reasons.
    public var trimmed: Edit {
        Edit(
            original: original.trimmingCharacters(in: .whitespacesAndNewlines),
            replacement: replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}

public enum TextDiff {
    /// Splits text into words, and keeps the whitespace after each word on that word.
    static func tokens(_ text: String) -> [Substring] {
        var result: [Substring] = []
        var start = text.startIndex
        var previousIsSpace = false
        var seenWord = false
        for index in text.indices {
            let isSpace = text[index].isWhitespace
            if !isSpace && previousIsSpace && seenWord {
                result.append(text[start..<index])
                start = index
            }
            if !isSpace { seenWord = true }
            previousIsSpace = isSpace
        }
        if start < text.endIndex { result.append(text[start...]) }
        return result
    }

    /// Returns the word-level changes that turn `old` into `new`.
    public static func diff(from old: String, to new: String) -> [DiffPiece] {
        let a = tokens(old)
        let b = tokens(new)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in b.difference(from: a) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }

        var pieces: [DiffPiece] = []
        var pending = Edit(original: "", replacement: "")
        func flushEdit() {
            if !pending.original.isEmpty || !pending.replacement.isEmpty {
                pieces.append(.change(pending))
                pending = Edit(original: "", replacement: "")
            }
        }

        var i = 0
        var j = 0
        while i < a.count || j < b.count {
            if i < a.count, removed.contains(i) {
                pending.original += a[i]; i += 1
            } else if j < b.count, inserted.contains(j) {
                pending.replacement += b[j]; j += 1
            } else {
                flushEdit()
                if case .same(let text) = pieces.last {
                    pieces[pieces.count - 1] = .same(text + a[i])
                } else {
                    pieces.append(.same(String(a[i])))
                }
                i += 1; j += 1
            }
        }
        flushEdit()
        return pieces
    }

    public static func edits(in pieces: [DiffPiece]) -> [Edit] {
        pieces.compactMap { if case .change(let edit) = $0 { edit } else { nil } }
    }

    /// Builds a text from the pieces. `useReplacement` says, for the n-th change, which side to use.
    public static func text(from pieces: [DiffPiece], useReplacement: (Int) -> Bool) -> String {
        var result = ""
        var editIndex = 0
        for piece in pieces {
            switch piece {
            case .same(let text):
                result += text
            case .change(let edit):
                result += useReplacement(editIndex) ? edit.replacement : edit.original
                editIndex += 1
            }
        }
        return result
    }
}
