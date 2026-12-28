import PotooInterface
import SwiftUI

struct FoldedRows<Item: Identifiable, Row: View>: View {
    let rows: [FoldedRow<Item>]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        ForEach(rows) { folded in
            switch folded {
            case .heading(let title):
                title.text
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case .item(let item):
                row(item)
            case .group(let title, let rows):
                FoldedGroup(title: title, rows: rows, row: row)
            }
        }
    }
}

private struct FoldedGroup<Item: Identifiable, Row: View>: View {
    let title: FoldTitle
    let rows: [FoldedRow<Item>]
    let row: (Item) -> Row
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            FoldedRows(rows: rows, row: row)
        } label: {
            title.text
                .badge(rows.reduce(0) { $0 + $1.items.count })
                .controllerFocus { withAnimation { isExpanded.toggle() } }
        }
    }
}

private enum FoldedRowID<ID: Hashable>: Hashable {
    case item(ID)
    case title(FoldTitle)
}

extension FoldedRow: @retroactive Identifiable where Item: Identifiable {
    public var id: AnyHashable {
        switch self {
        case .heading(let title): FoldedRowID<Item.ID>.title(title)
        case .item(let item): FoldedRowID.item(item.id)
        case .group(let title, _): FoldedRowID<Item.ID>.title(title)
        }
    }
}

private extension FoldTitle {
    var text: Text {
        switch self {
        case .name(let name): Text(verbatim: name)
        case .letters(let first, let last): Text(verbatim: first == last ? first : "\(first)–\(last)")
        case .forThisGame: Text("For This Game")
        case .others: Text("Others")
        }
    }
}
