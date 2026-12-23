import SwiftUI

enum DividedRowMetrics {
    #if os(macOS)
    static let inset: CGFloat = 9
    static let underTitle: CGFloat = 9
    #else
    static let inset: CGFloat = 0
    static let underTitle: CGFloat = 6
    #endif
    static let spacing: CGFloat = 11
}

struct DividedRows<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Divider().padding(.leading, DividedRowMetrics.inset) }
                    row
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, DividedRowMetrics.inset)
                        .padding(.top, row.id == rows.first?.id ? 0 : DividedRowMetrics.spacing)
                        .padding(.bottom, row.id == rows.last?.id ? 0 : DividedRowMetrics.spacing)
                }
            }
        }
        .padding(.top, DividedRowMetrics.underTitle)
        .padding(.bottom, DividedRowMetrics.inset)
    }
}

struct SpreadLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline) {
            configuration.label
            Spacer(minLength: 12)
            configuration.content
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

struct InfoCellLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            configuration.label
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            configuration.content
                .font(.title3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
