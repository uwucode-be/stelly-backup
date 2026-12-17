import SwiftUI

/// Shows docs/manuel.md, bundled by build-app.sh. Minimal Markdown: headings, bullets, quotes, tables as rows.
struct ManualView: View {
    private let lines: [String] = {
        let text = Bundle.main.url(forResource: "manuel", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "Manuel introuvable."
        return text.components(separatedBy: "\n")
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in row(line) }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .themed()
    }

    @ViewBuilder
    private func row(_ line: String) -> some View {
        if line.hasPrefix("# ") {
            Text(line.dropFirst(2)).font(.system(size: 24, weight: .semibold)).padding(.bottom, 4)
        } else if line.hasPrefix("## ") {
            Text(line.dropFirst(3)).font(.system(size: 17, weight: .semibold)).padding(.top, 12)
        } else if line.hasPrefix("### ") {
            Text(line.dropFirst(4)).font(.system(size: 14, weight: .semibold)).padding(.top, 6)
        } else if line.hasPrefix("> ") {
            inline(String(line.dropFirst(2)))
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card, in: .rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.warning))
        } else if line.hasPrefix("- ") {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                inline(String(line.dropFirst(2)))
            }
        } else if line.hasPrefix("|") {
            let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            if !cells.contains(where: { $0.hasPrefix("---") }) && cells.first != "Symptôme" {
                inline(cells.joined(separator: "  →  ")).padding(.leading, 12)
            }
        } else if !line.isEmpty {
            inline(line)
        }
    }

    private func inline(_ text: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Text((try? AttributedString(markdown: text, options: options)) ?? AttributedString(text))
    }
}
