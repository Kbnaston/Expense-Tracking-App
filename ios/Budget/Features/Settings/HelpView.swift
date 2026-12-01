import SwiftUI

/// Help & FAQ: ready-made answers, browsable by topic and searchable by keyword.
struct HelpView: View {
    @State private var query = ""
    @State private var topic: HelpArticle.Topic?
    @State private var expanded: Set<String> = []

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var results: [HelpArticle] { HelpArticle.search(trimmedQuery) }

    private static let suggestions = ["Safe to spend", "Autopay", "Reminders", "Savings plan", "Export", "Face ID"]

    var body: some View {
        List {
            if trimmedQuery.isEmpty {
                browse
            } else {
                searchResults
            }
            contactSection
        }
        .themedListBackground()
        .navigationTitle("Help & FAQ")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search, e.g. bills or budget")
        .searchSuggestions {
            if trimmedQuery.isEmpty {
                ForEach(Self.suggestions, id: \.self) { Text($0).searchCompletion($0) }
            }
        }
        .onChange(of: trimmedQuery) { _, _ in
            // Open the best match so the answer shows without another tap.
            if let first = results.first { expanded = [first.id] } else { expanded = [] }
        }
    }

    // MARK: Browse

    @ViewBuilder
    private var browse: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("How can we help?").font(.title3.weight(.bold))
                    Text("Pick a topic or search. Every answer is right here, no internet needed.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        TopicChip(title: "All", symbol: "square.grid.2x2", selected: topic == nil) { select(nil) }
                        ForEach(HelpArticle.Topic.allCases) { item in
                            TopicChip(title: item.rawValue, symbol: item.symbol, selected: topic == item) { select(item) }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollClipDisabled()
            }
            .padding(.vertical, 6)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))

        if let topic {
            articleSection(topic.rawValue, symbol: topic.symbol, articles: HelpArticle.all.filter { $0.topic == topic })
        } else {
            articleSection("Popular questions", symbol: "star.fill", articles: HelpArticle.popular)
            ForEach(HelpArticle.Topic.allCases) { item in
                articleSection(item.rawValue, symbol: item.symbol, articles: HelpArticle.all.filter { $0.topic == item })
            }
        }
    }

    private func select(_ newTopic: HelpArticle.Topic?) {
        withAnimation(.snappy) {
            topic = newTopic
            expanded = []
        }
    }

    // MARK: Search

    @ViewBuilder
    private var searchResults: some View {
        if results.isEmpty {
            Section {
                ContentUnavailableView {
                    Label("No answers for \"\(trimmedQuery)\"", systemImage: "magnifyingglass")
                } description: {
                    Text("Try a simpler word, like \"bill\", \"budget\" or \"goal\".")
                }
                ForEach(HelpArticle.popular.prefix(3)) { article in
                    ArticleRow(article: article, isExpanded: binding(for: article))
                }
            } header: {
                Text("You might be looking for")
            }
        } else {
            Section {
                ForEach(results) { article in
                    ArticleRow(article: article, isExpanded: binding(for: article), showsTopic: true)
                }
            } header: {
                Text("\(results.count) answer\(results.count == 1 ? "" : "s")")
            }
        }
    }

    // MARK: Pieces

    private func articleSection(_ title: String, symbol: String, articles: [HelpArticle]) -> some View {
        Section {
            ForEach(articles) { article in
                ArticleRow(article: article, isExpanded: binding(for: article))
            }
        } header: {
            Label(title, systemImage: symbol)
        }
    }

    private var contactSection: some View {
        Section {
            if let url = URL(string: "mailto:\(AppInfo.supportEmail)") {
                Link(destination: url) {
                    Label("Contact support", systemImage: "envelope")
                }
            }
        } header: {
            Text("Still stuck?")
        } footer: {
            Text("\(Brand.title) · \(Brand.slogan)\nPebble is not a bank and does not provide financial advice.")
        }
    }

    private func binding(for article: HelpArticle) -> Binding<Bool> {
        Binding {
            expanded.contains(article.id)
        } set: { open in
            withAnimation(.snappy) {
                if open { expanded.insert(article.id) } else { expanded.remove(article.id) }
            }
        }
    }
}

/// A question that opens to show its answer.
private struct ArticleRow: View {
    let article: HelpArticle
    @Binding var isExpanded: Bool
    var showsTopic = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { isExpanded.toggle() } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        if showsTopic {
                            Label(article.topic.rawValue, systemImage: article.topic.symbol)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Theme.accent)
                        }
                        Text(article.question)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded ? "Hides the answer" : "Shows the answer")

            if isExpanded {
                Text(article.answer)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 4)
    }
}

/// A topic filter button.
private struct TopicChip: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Theme.accent : Theme.card, in: Capsule())
                .overlay { Capsule().strokeBorder(selected ? Color.clear : Color.primary.opacity(0.1)) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

#Preview {
    NavigationStack { HelpView() }
}
