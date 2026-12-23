import Charts
import PotooAppModel
import PotooInterface
import SwiftUI

/// The last weeks of a game as bars, with the way to every day it was played.
struct PlayRecordCard: View {
    let model: GameDetailModel
    @Environment(AppModel.self) private var app
    private static let weeksShown = 12

    var body: some View {
        GameInfoCard(title: "Play Record") {
            DividedRows {
                if let shown = weeks { chart(shown) }
                NavigationLink(value: LibraryDestination.playRecord(model.title)) {
                    Label("Play Time by Day", systemImage: "calendar")
                }
                .controllerFocus { app.push(.playRecord(model.title)) }
            }
        }
    }

    private var weeks: (bars: [PlayedPeriod], range: ClosedRange<Date>)? {
        let calendar = Calendar.current
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: .now),
              let first = calendar.date(byAdding: .weekOfYear, value: 1 - Self.weeksShown, to: thisWeek.start) else { return nil }
        let bars = model.weeksPlayed.filter { $0.start >= first }
        return bars.isEmpty ? nil : (bars, first...thisWeek.end)
    }

    private func chart(_ shown: (bars: [PlayedPeriod], range: ClosedRange<Date>)) -> some View {
        let played = model.playedDevices
        let devices = played.devices(in: shown.bars)
        let isShared = devices.count > 1
        return Chart(shown.bars) { week in
            if isShared {
                ForEach(played.shares(of: week), id: \.device) { share in
                    BarMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value("Hours Played", share.played / .seconds(3600)))
                        .foregroundStyle(by: .value("Device", share.device.label))
                        .accessibilityLabel(Text("\(week.start, format: .dateTime.month().day()), \(share.device.label)"))
                        .accessibilityValue(share.played.playedText)
                }
            } else {
                BarMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value("Hours Played", week.played / .seconds(3600)))
                    .cornerRadius(4)
                    .accessibilityLabel(Text(week.start, format: .dateTime.month().day()))
                    .accessibilityValue(week.played.playedText)
            }
        }
        .chartForegroundStyleScale(domain: devices.map(\.label), range: devices.map(\.shownColor))
        .chartLegend(isShared ? .visible : .hidden)
        .chartXScale(domain: shown.range)
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { mark in
                AxisGridLine()
                AxisValueLabel {
                    if let hours = mark.as(Double.self) {
                        Text(Duration.seconds(hours * 3600).playedText)
                    }
                }
            }
        }
        .frame(height: isShared ? 170 : 140)
    }
}

/// Every day a game was played, by month, latest first.
struct PlayRecordPage: View {
    @State private var model: GameDetailModel

    init(model: GameDetailModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        let played = model.playedDevices
        let isShared = played.devices(in: model.daysPlayed).count > 1
        List {
            ForEach(months, id: \.start) { month in
                Section {
                    ForEach(month.days) { day in
                        LabeledContent {
                            Text(day.played.playedText).monospacedDigit()
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(day.start, format: .dateTime.weekday(.wide).month().day())
                                if isShared {
                                    ForEach(played.shares(of: day).filter { $0.played >= .seconds(60) }, id: \.device) { DeviceShareLine(share: $0) }
                                }
                            }
                        }
                    }
                } header: {
                    Text(month.start, format: .dateTime.year().month(.wide))
                }
            }
        }
        .overlay {
            if model.isLoaded, model.daysPlayed.isEmpty {
                ContentUnavailableView("Not Played Yet", systemImage: "calendar")
            }
        }
        .navigationTitle("Play Record")
        .task { await model.follow() }
    }

    private var months: [(start: Date, days: [PlayedPeriod])] {
        Dictionary(grouping: model.daysPlayed) { Calendar.current.dateInterval(of: .month, for: $0.start)?.start ?? $0.start }
            .map { ($0.key, $0.value) }
            .sorted { $0.start > $1.start }
    }
}

/// One device's part of a day: its colour, its name and how long.
private struct DeviceShareLine: View {
    let share: PlayedDevices.Share

    var body: some View {
        Label {
            Text("\(share.device.label) · \(share.played.playedText)")
        } icon: {
            Image(systemName: "circle.fill").foregroundStyle(share.device.shownColor)
        }
        .labelStyle(.titleAndIcon)
        .imageScale(.small)
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

extension PlayedDevice {
    var label: String { name ?? String(localized: "Other Devices") }
    var shownColor: Color { PlayerAvatarView.colors[color ?? ""] ?? .gray }
}

extension Duration {
    /// A length of play in hours and minutes.
    var playedText: String {
        formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
