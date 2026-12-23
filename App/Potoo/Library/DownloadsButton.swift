import PotooAppModel
import SwiftUI

/// Where downloads show: a button in the toolbar of Home and the Library while any game is being
/// prepared or its list is open, drawing the progress as a ring around its arrow as Safari's downloads button does.
/// It opens the list as a popover where there is room for one and as a sheet where there is not.
struct DownloadsToolbarItem: ToolbarContent {
    let app: AppModel
    let section: AppSection

    var body: some ToolbarContent {
        if !app.downloads.tasks.isEmpty || app.downloadsSection == section {
            ToolbarItem {
                DownloadsButton(section: section)
            }
        }
    }
}

private struct DownloadsButton: View {
    let section: AppSection
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var width

    private var isRegular: Bool { width == .regular }

    private var isShown: Binding<Bool> {
        Binding {
            app.downloadsSection == section
        } set: { shows in
            if shows {
                app.downloadsSection = section
            } else if app.downloadsSection == section {
                app.downloadsSection = nil
            }
        }
    }

    var body: some View {
        Button(action: open) {
            DownloadsRing(downloads: app.downloads)
        }
        .help("Downloads")
        .accessibilityLabel("Downloads")
        .popover(isPresented: isRegular ? isShown : .constant(false), arrowEdge: .bottom) {
            DownloadsView(model: app.downloads, showsDone: false).popoverSize()
        }
        .sheet(isPresented: isRegular ? .constant(false) : isShown) {
            DownloadsView(model: app.downloads, showsDone: true).sheetSize()
        }
        .controllerFocus(isInBar: true, shape: .circle, action: open)
    }

    private func open() {
        app.downloadsSection = section
    }
}

private struct DownloadsRing: View {
    let downloads: DownloadsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let fraction = downloads.fraction {
            Image(systemName: "arrow.down.circle", variableValue: max(fraction, 0.02))
                .symbolVariableValueMode(.draw)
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
