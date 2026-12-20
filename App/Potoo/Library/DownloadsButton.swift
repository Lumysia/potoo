import PotooAppModel
import SwiftUI

/// Where downloads show: a button in the toolbar of Home and the Library while any game is being
/// prepared, drawing the progress as a ring around its arrow as Safari's downloads button does.
/// It opens the list as a popover where there is room for one and as a sheet where there is not.
struct DownloadsToolbarItem: ToolbarContent {
    let downloads: DownloadsModel

    var body: some ToolbarContent {
        if !downloads.tasks.isEmpty {
            ToolbarItem {
                DownloadsButton()
            }
        }
    }
}

private struct DownloadsButton: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var width

    private var isRegular: Bool { width == .regular }

    var body: some View {
        @Bindable var app = app
        Button {
            app.isShowingDownloads = true
        } label: {
            DownloadsRing(downloads: app.downloads)
        }
        .help("Downloads")
        .accessibilityLabel("Downloads")
        .popover(isPresented: isRegular ? $app.isShowingDownloads : .constant(false), arrowEdge: .bottom) {
            DownloadsView(model: app.downloads, showsDone: false).popoverSize()
        }
        .sheet(isPresented: isRegular ? .constant(false) : $app.isShowingDownloads) {
            DownloadsView(model: app.downloads, showsDone: true).sheetSize()
        }
    }
}

private struct DownloadsRing: View {
    let downloads: DownloadsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let fraction = downloads.fraction {
            Image(systemName: "arrow.down")
                .font(.caption.weight(.bold))
                .frame(width: 22, height: 22)
                .background {
                    Circle().stroke(.tertiary, lineWidth: 2.5)
                }
                .overlay {
                    Circle()
                        .trim(from: 0, to: max(fraction, 0.02))
                        .stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .animation(reduceMotion ? nil : .smooth, value: fraction)
                .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
        } else {
            Image(systemName: "arrow.down.circle")
                .symbolEffect(.pulse, isActive: downloads.isActive && !reduceMotion)
        }
    }
}

extension DownloadsModel {
    /// How far along the games being prepared are, together: the mean of those that have a
    /// number, nil while none does, as when a host is still starting to build.
    var fraction: Double? {
        let known = tasks.filter(\.isWorking).compactMap(\.preparation.fraction)
        return known.isEmpty ? nil : known.reduce(0, +) / Double(known.count)
    }
}
