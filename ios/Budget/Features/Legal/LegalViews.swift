import SwiftUI

enum LegalDocument: String, CaseIterable, Identifiable {
    case privacy, terms, disclaimer, licenses

    /// Bump when the Terms or Privacy Policy change materially; users are asked to accept again.
    static let currentVersion = "2026-11-30.3"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .privacy: "Privacy Policy"
        case .terms: "Terms of Service"
        case .disclaimer: "Financial Disclaimer"
        case .licenses: "Licenses"
        }
    }

    var symbol: String {
        switch self {
        case .privacy: "hand.raised.fill"
        case .terms: "doc.text.fill"
        case .disclaimer: "exclamationmark.shield.fill"
        case .licenses: "books.vertical.fill"
        }
    }

    var text: String {
        guard let url = Bundle.main.url(forResource: rawValue, withExtension: "md", subdirectory: "Legal"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "This document could not be loaded. Contact \(AppInfo.supportEmail)."
        }
        return text
    }
}

struct LegalDocumentView: View {
    let document: LegalDocument

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(MarkdownBlock.parse(document.text).enumerated()), id: \.offset) { _, block in
                    block.view
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Minimal Markdown renderer for the bundled legal documents.
enum MarkdownBlock {
    case heading(Int, String)
    case bullet(String)
    case quote(String)
    case paragraph(String)

    static func parse(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("#") {
                flush()
                let level = line.prefix(while: { $0 == "#" }).count
                if level > 1 { blocks.append(.heading(level, String(line.dropFirst(level)).trimmingCharacters(in: .whitespaces))) }
            } else if line.hasPrefix("- ") {
                flush()
                blocks.append(.bullet(String(line.dropFirst(2))))
            } else if line.hasPrefix(">") {
                flush()
                blocks.append(.quote(String(line.dropFirst()).trimmingCharacters(in: .whitespaces)))
            } else {
                paragraph.append(line)
            }
        }
        flush()
        return blocks
    }

    private static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    @ViewBuilder var view: some View {
        switch self {
        case .heading(let level, let text):
            Text(Self.inline(text))
                .font(level == 2 ? .title3.bold() : .headline)
                .padding(.top, level == 2 ? 10 : 4)
                .accessibilityAddTraits(.isHeader)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                Text(Self.inline(text))
            }
            .font(.callout)
        case .quote(let text):
            Text(Self.inline(text))
                .font(.footnote)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        case .paragraph(let text):
            Text(Self.inline(text)).font(.callout)
        }
    }
}

struct LegalLinksSection: View {
    var body: some View {
        Section("Legal") {
            ForEach(LegalDocument.allCases) { document in
                NavigationLink {
                    LegalDocumentView(document: document)
                } label: {
                    Label(document.title, systemImage: document.symbol)
                }
            }
        }
    }
}
