import BurrowCore
import PotooAppModel
import PotooBurrow
import SwiftUI

struct ChatSearchSheet: View {
    let scope: Scope
    let burrow: Burrow
    let show: (FoundMessage) -> Void
    @State private var search: MessageSearch
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    init(scope: Scope, burrow: Burrow, show: @escaping (FoundMessage) -> Void) {
        self.scope = scope
        self.burrow = burrow
        self.show = show
        _search = State(initialValue: MessageSearch(burrow: burrow) { [scope] })
    }

    var body: some View {
        NavigationStack {
            List(search.found) { found in
                Button { open(found) } label: {
                    FoundMessageRow(found: found, query: search.query, title: burrow.friends.directory.name(of: found.message.sender).text)
                }
                .buttonStyle(.wholeArea)
                .controllerFocus(shape: .rounded(10), action: { open(found) })
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .overlay {
                if search.found.isEmpty, !search.query.isEmpty, search.query == SearchQuery(text) {
                    ContentUnavailableView.search(text: text)
                }
            }
            .pickerSearch(text: $text)
            .navigationTitle("Search in Chat")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .controllerFocus(shape: .capsule, action: { dismiss() })
                }
            }
            .task(id: text) { await search.find(text) }
            .failureAlert(search.failure) { search.failure = nil }
        }
    }

    private func open(_ found: FoundMessage) {
        dismiss()
        show(found)
    }
}

struct FoundMessageRow: View {
    let found: FoundMessage
    let query: SearchQuery
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(verbatim: ChatDates.brief(for: found.message.sentAt))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .layoutPriority(1)
            }
            Text(verbatim: query.excerpt(of: found.message.text ?? ""))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }
}
