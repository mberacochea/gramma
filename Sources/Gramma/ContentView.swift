import AppKit
import GrammaCore
import SwiftUI

struct ContentView: View {
    @Environment(ModelStore.self) private var models
    @Environment(Checker.self) private var checker
    /// Opens the History window.
    var showHistory: () -> Void = {}

    var body: some View {
        @Bindable var checker = checker

        HSplitView {
            EditorPane()
                .frame(minWidth: 300, idealWidth: 460)
            ResultPane()
                .frame(minWidth: 340, idealWidth: 540)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            StatusBar()
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button("History", systemImage: "clock.arrow.circlepath", action: showHistory)
                    .labelStyle(.titleAndIcon)
                    .help("Show the saved checks (⌘Y)")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Language", systemImage: "globe", selection: $checker.language) {
                    ForEach(Language.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                .fixedSize()
                .help("The language and locale of the text. Gramma uses its spelling and usage rules.")

                Picker("Mode", selection: $checker.mode) {
                    ForEach(CheckMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .help("Grammar: fix errors only. Grammar + Clarity: also make sentences clearer and more natural.")

                if checker.phase == .correcting {
                    Button("Stop", systemImage: "stop.fill") { checker.cancel() }
                        .labelStyle(.titleAndIcon)
                        .keyboardShortcut(".", modifiers: .command)
                        .help("Stop (⌘.)")
                } else {
                    Button("Check", systemImage: "wand.and.sparkles") {
                        checker.check(with: models)
                    }
                    .labelStyle(.titleAndIcon)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(models.engine == nil || checker.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Check the text (⌘↩)")
                }
            }
        }
    }
}

/// A bar at the top of a pane, with a title and optional controls.
struct PaneHeader<Trailing: View>: View {
    var title: String
    var badge: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.headline)
            if let badge {
                Text(badge)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
            }
            Spacer()
            trailing
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

extension PaneHeader where Trailing == EmptyView {
    init(title: String, badge: String? = nil) {
        self.init(title: title, badge: badge) { EmptyView() }
    }
}

private struct EditorPane: View {
    @Environment(Checker.self) private var checker

    var body: some View {
        @Bindable var checker = checker

        VStack(spacing: 0) {
            PaneHeader(title: "Your Text") {
                Text(wordCount)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            // NSTextView adds 5 points of line padding on each side.
            TextEditor(text: $checker.text)
                .font(TextLayout.font)
                .lineSpacing(TextLayout.lineSpacing)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, TextLayout.horizontalPadding - 5)
                .padding(.top, TextLayout.topPadding)
                .overlay(alignment: .topLeading) {
                    if checker.text.isEmpty {
                        Text("Type or paste text here, then press ⌘↩.\nOr copy text in any app and press \(GlobalShortcut.Choice.saved.title).")
                            .font(TextLayout.font)
                            .lineSpacing(TextLayout.lineSpacing)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, TextLayout.horizontalPadding)
                            .padding(.top, TextLayout.topPadding)
                            .allowsHitTesting(false)
                    }
                }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var wordCount: String {
        let words = checker.text.split { $0.isWhitespace || $0.isNewline }.count
        return words == 1 ? "1 word" : "\(words) words"
    }
}
