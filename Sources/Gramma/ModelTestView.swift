import SwiftUI

/// The Model Test tab of Settings: how Gramma tests the models, and the results.
/// The text uses Simplified Technical English: short sentences, one instruction in each sentence.
struct ModelTestView: View {
    private struct Result: Identifiable {
        var model: String
        var score: String
        var changed: String
        var time: String
        var id: String { model }
    }

    /// From bench/score.py on an M4 Pro. Keep the same values as the README.
    private let results = [
        Result(model: "Qwen3 4B", score: "0.90", changed: "2 of 11", time: "0.46 s"),
        Result(model: "Qwen3.5 2B", score: "0.80", changed: "1 of 11", time: "0.25 s"),
        Result(model: "Qwen3 1.7B", score: "0.79", changed: "2 of 11", time: "0.20 s"),
        Result(model: "Llama 3.2 3B", score: "0.76", changed: "6 of 11", time: "0.40 s"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Topic("What the test does") {
                    Paragraph("The test gives the same 48 texts to each model. 37 texts have errors. 11 texts are correct.")
                    Paragraph("Each text has one or more correct versions. These versions are the references.")
                    Paragraph("The model corrects each text in Grammar mode. Then the test compares the changes of the model with the changes in the reference.")
                }

                Topic("How the test counts the changes") {
                    Paragraph("The test divides each text into words and punctuation marks. A change is a part of the text that the model removes, adds or replaces.")
                    Bullet("A correct change is also in the reference.")
                    Bullet("A wrong change is not in the reference.")
                    Bullet("A missed change is in the reference, but the model does not make it.")
                    Paragraph("Some texts have more than one reference. For these texts, the test uses the reference that is nearest to the answer of the model.")
                }

                Topic("How the test calculates the score") {
                    Term("Precision", "The number of correct changes, divided by the number of all changes of the model. A model with high precision makes few wrong changes.")
                    Term("Recall", "The number of correct changes, divided by the number of changes in the references. A model with high recall finds most errors.")
                    Term("Score (F0.5)", "A value from 0 to 1 that combines precision and recall. Precision has two times the weight of recall. A wrong change is worse than a missed error, because you must find the wrong change and undo it. A higher score is better.")
                    Term("Correct texts changed", "The number of correct texts that the model changed. A lower number is better.")
                    Term("Time per text", "The median time to correct one text, on an M4 Pro. The speed on your Mac can be different.")
                }

                Topic("Results") {
                    resultsTable
                    Paragraph("The test did not include the other models in the list yet.")
                }

                Topic("Limits of the test") {
                    Bullet("The test set is small. Do not compare small differences, for example 0.80 and 0.79.")
                    Bullet("The test does not examine Grammar + Clarity mode. In this mode, the model can rewrite a sentence in many correct ways.")
                    Bullet("The test does not examine the reasons for the changes.")
                }

                Topic("How to test a model") {
                    Paragraph("Open Terminal in the Gramma project folder. Download the model:")
                    Command("scripts/get-models.sh mlx-community/Qwen3.5-4B-4bit")
                    Paragraph("Run the test. Each line of the result file has the answer of the model for one text:")
                    Command("mkdir -p results\nbuild/DerivedData/Build/Products/Release/gramma-cli \\\n    --model mlx-community/Qwen3.5-4B-4bit --grammar-only \\\n    --bench bench/grammar-set.jsonl > results/Qwen3.5-4B.jsonl")
                    Paragraph("Calculate the scores of all result files:")
                    Command("python3 bench/score.py bench/grammar-set.jsonl results/*.jsonl")
                    Paragraph("To add a text to the test, add a line to bench/grammar-set.jsonl. Put the text in \"text\" and its correct versions in \"refs\". For a correct text, make the text the first reference.")
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var resultsTable: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
            GridRow {
                Text("Model")
                Text("Score").gridColumnAlignment(.trailing)
                Text("Correct texts changed").gridColumnAlignment(.trailing)
                Text("Time per text").gridColumnAlignment(.trailing)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            Divider()
            ForEach(results) { result in
                GridRow {
                    Text(result.model)
                    Text(result.score)
                    Text(result.changed)
                    Text(result.time)
                }
                .monospacedDigit()
            }
        }
        .padding(12)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
    }
}

private struct Topic<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content
        }
    }
}

private struct Paragraph: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}

private struct Bullet: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            Paragraph(text)
        }
        .padding(.leading, 4)
    }
}

private struct Term: View {
    var name: String
    var text: String
    init(_ name: String, _ text: String) {
        self.name = name
        self.text = text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).fontWeight(.semibold)
            Paragraph(text).foregroundStyle(.secondary)
        }
    }
}

private struct Command: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(.callout, design: .monospaced))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
    }
}
