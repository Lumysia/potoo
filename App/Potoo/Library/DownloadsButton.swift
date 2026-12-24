import PotooAppModel
import SwiftUI

struct DownloadsToolbarItem: ToolbarContent {
    let app: AppModel
    let section: AppSection

    var body: some ToolbarContent {
        if app.showsDownloads(in: section) {
            ToolbarItem {
                DownloadsButton(section: section)
            }
        }
    }
}

private struct DownloadsButton: View {
    let section: AppSection
    @Environment(AppModel.self) private var app
    @Environment(\.hasRoomForPopovers) private var hasRoomForPopovers
    @Environment(\.presentationOnScreen) private var onScreen

    private var isShown: Binding<Bool> {
        Binding {
            hasRoomForPopovers && onScreen.wrappedValue != .sheet && app.presented == .downloads(section)
        } set: { shows in
            if !shows { app.dismiss(.downloads(section)) }
        }
    }

    var body: some View {
        Button(action: open) {
            DownloadsRing(downloads: app.downloads)
                .overlay(alignment: .topTrailing) {
                    WaitingCount(count: app.library.updates.count)
                }
        }
        .help("Downloads")
        .accessibilityLabel("Downloads")
        .popover(isPresented: isShown, arrowEdge: .bottom) {
            DownloadsView(model: app.downloads, library: app.library, showsDone: false)
                .popoverSize()
                .onAppear { onScreen.wrappedValue = .popover }
                .onDisappear { onScreen.wrappedValue = nil }
        }
        .controllerFocus(isInBar: true, shape: .circle, action: open)
    }

    private func open() {
        app.present(.downloads(section))
    }
}

private struct WaitingCount: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text(count, format: .number)
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(Theme.onFill)
                .padding(.horizontal, 4)
                .frame(minWidth: 16, minHeight: 16)
                .background(.tint, in: .capsule)
                .offset(x: 8, y: -8)
                .accessibilityHidden(true)
        }
    }
}

private struct DownloadsRing: View {
    let downloads: DownloadsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let fraction = downloads.fraction {
            Image(systemName: BarItem.downloads.symbol, variableValue: max(fraction, 0.02))
                .symbolVariableValueMode(.draw)
                .animation(reduceMotion ? nil : .smooth, value: fraction)
                .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
        } else {
            Image(systemName: BarItem.downloads.symbol)
                .symbolEffect(.pulse, isActive: downloads.isActive && !reduceMotion)
        }
    }
}

extension DownloadsModel {
    var fraction: Double? {
        let known = tasks.filter(\.isWorking).compactMap(\.preparation.fraction)
        return known.isEmpty ? nil : known.reduce(0, +) / Double(known.count)
    }
}
