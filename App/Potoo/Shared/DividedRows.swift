import SwiftUI

/// Rows one under another with a hairline between each two, as a grouped form draws them, for a
/// box that isn't a form: a `GroupBox` in a Mac page laid out in columns.
struct DividedRows<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Divider() }
                    row
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 9)
                }
            }
        }
        .padding(.horizontal, 6)
    }
}

/// A fact's name at the leading edge and its value at the trailing one, as a form row has them,
/// for rows outside a form.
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
