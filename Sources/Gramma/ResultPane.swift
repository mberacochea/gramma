import AppKit
import GrammaCore
import SwiftUI

/// Same text metrics as the editor, so both panes line up.
enum TextLayout {
    static let font = Font.system(size: 15)
    static let lineSpacing: CGFloat = 4
    static let horizontalPadding: CGFloat = 16
    static let topPadding: CGFloat = 14
}

struct ResultPane: View {
    @Environment(Checker.self) private var checker

    var body: some View {
        let edits = checker.phase == .correcting ? [] : TextDiff.edits(in: checker.pieces)

        VStack(spacing: 0) {
            PaneHeader(title: "Suggestions", badge: edits.isEmpty ? nil : "\(edits.count)") {
                if checker.phase == .correcting {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Writing…").font(.callout).foregroundStyle(.secondary)
                    }
                } else if let corrected = checker.corrected {
                    Button("Copy", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(corrected, forType: .string)
                    }
                    .help("Copy the corrected text")
                    Button("Accept All", systemImage: "checkmark.circle") { checker.acceptAll() }
                        .keyboardShortcut("a", modifiers: [.command, .shift])
                        .disabled(edits.isEmpty)
                        .help("Apply all suggestions (⇧⌘A)")
                }
            }
            .labelStyle(.titleAndIcon)
            .buttonStyle(.borderless)

            content(edits: edits)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    @ViewBuilder private func content(edits: [Edit]) -> some View {
        if checker.phase == .correcting {
            ScrollView {
                (Text(checker.partial) + Text(" ▍").foregroundColor(.accentColor))
                    .font(TextLayout.font)
                    .lineSpacing(TextLayout.lineSpacing)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, TextLayout.horizontalPadding)
                    .padding(.top, TextLayout.topPadding)
            }
        } else if let message = checker.errorMessage {
            ContentUnavailableView {
                Label("The Check Failed", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message).textSelection(.enabled)
            }
        } else if checker.corrected == nil {
            ContentUnavailableView(
                "No Check Yet",
                systemImage: "text.badge.checkmark",
                description: Text("Suggestions show here after you check a text.")
            )
        } else if edits.isEmpty {
            ContentUnavailableView(
                "No Suggestions",
                systemImage: "checkmark.seal",
                description: Text("The text looks good.")
            )
        } else {
            Suggestions(pieces: checker.pieces, edits: edits)
        }
    }
}

private struct Suggestions: View {
    @Environment(Checker.self) private var checker
    var pieces: [DiffPiece]
    var edits: [Edit]
    @State private var hovered: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if checker.isStale {
                    StaleBanner()
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                }

                Text(DiffText.attributed(pieces, highlighted: hovered))
                    .font(TextLayout.font)
                    .lineSpacing(TextLayout.lineSpacing)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, TextLayout.horizontalPadding)
                    .padding(.top, TextLayout.topPadding)
                    .padding(.bottom, 20)

                Text("CHANGES")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, TextLayout.horizontalPadding)
                    .padding(.bottom, 4)

                ForEach(Array(edits.enumerated()), id: \.offset) { index, edit in
                    Divider().padding(.leading, TextLayout.horizontalPadding)
                    EditRow(
                        number: index + 1,
                        edit: edit.trimmed,
                        reason: checker.reasons[edit.trimmed],
                        isExplaining: checker.phase == .explaining,
                        isHovered: hovered == index,
                        apply: { checker.apply(index) },
                        ignore: { checker.ignore(index) }
                    )
                    .onHover { inside in
                        if inside { hovered = index } else if hovered == index { hovered = nil }
                    }
                }
            }
            .padding(.bottom, 12)
        }
    }
}

private struct StaleBanner: View {
    @Environment(ModelStore.self) private var models
    @Environment(Checker.self) private var checker

    var body: some View {
        HStack {
            Label("You changed the text after the check.", systemImage: "exclamationmark.arrow.circlepath")
                .font(.callout)
            Spacer()
            Button("Check Again") { checker.check(with: models) }
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.yellow.opacity(0.18), in: RoundedRectangle(cornerRadius: 7))
    }
}

private struct EditRow: View {
    var number: Int
    var edit: Edit
    var reason: String?
    var isExplaining: Bool
    var isHovered: Bool
    var apply: () -> Void
    var ignore: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .trailing)

            VStack(alignment: .leading, spacing: 3) {
                ChangeTitle(edit: edit)
                if let reason {
                    Text(reason)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if isExplaining {
                    Text("Explaining this change, please wait.")
                        .font(.callout)
                        .redacted(reason: .placeholder)
                }
            }
            Spacer(minLength: 8)

            HStack(spacing: 12) {
                Button("Ignore", systemImage: "xmark.circle", action: ignore)
                    .foregroundStyle(.secondary)
                    .help("Ignore this suggestion")
                Button("Apply", systemImage: "checkmark.circle.fill", action: apply)
                    .foregroundStyle(.green)
                    .help("Apply this suggestion")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.title3)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
        }
        .padding(.horizontal, TextLayout.horizontalPadding)
        .padding(.vertical, 9)
        .background(isHovered ? Color.accentColor.opacity(0.07) : .clear)
        .contentShape(Rectangle())
    }
}

/// "old → new" with the old text struck through in red and the new text in green.
struct ChangeTitle: View {
    var edit: Edit

    var body: some View {
        let edit = edit.trimmed
        let removed = Text(edit.original).strikethrough().foregroundColor(.red)
        let added = Text(edit.replacement).foregroundColor(.green)
        let text: Text
        if edit.original.isEmpty {
            text = Text("Add ").foregroundColor(.secondary) + added
        } else if edit.replacement.isEmpty {
            text = Text("Remove ").foregroundColor(.secondary) + removed
        } else {
            text = removed + Text("  →  ").foregroundColor(.secondary) + added
        }
        return text.font(.body.weight(.medium))
    }
}

enum DiffText {
    /// The corrected text with removed words in red, added words in green, and a number after each change.
    static func attributed(_ pieces: [DiffPiece], highlighted: Int? = nil) -> AttributedString {
        var result = AttributedString()
        var index = 0
        for piece in pieces {
            switch piece {
            case .same(let text):
                result += AttributedString(text)
            case .change(let edit):
                let strong = highlighted == index
                // Keep the trailing space outside the colored part, so the marks look tidy.
                let original = edit.original.trimmingCharacters(in: .whitespacesAndNewlines)
                let replacement = edit.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
                let trailing = String((edit.replacement.isEmpty ? edit.original : edit.replacement).reversed()
                    .prefix { $0.isWhitespace }.reversed())

                if !original.isEmpty {
                    var removed = AttributedString(original)
                    removed.foregroundColor = .red
                    removed.strikethroughStyle = .single
                    removed.backgroundColor = .red.opacity(strong ? 0.3 : 0.1)
                    result += removed
                }
                if !original.isEmpty && !replacement.isEmpty { result += AttributedString(" ") }
                if !replacement.isEmpty {
                    var added = AttributedString(replacement)
                    added.foregroundColor = .green
                    added.backgroundColor = .green.opacity(strong ? 0.3 : 0.12)
                    result += added
                }
                var number = AttributedString("\(index + 1)")
                number.font = .system(size: 9, weight: .semibold)
                number.baselineOffset = 6
                number.foregroundColor = .secondary
                result += number + AttributedString(trailing)
                index += 1
            }
        }
        return result
    }
}
