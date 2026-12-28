import PotooAppModel
import PotooInterface
import SwiftUI

struct DownloadsView: View {
    let app: AppModel
    @Bindable var model: DownloadsModel
    let showsDone: Bool
    @State private var path: [TitleID] = []
    @State private var updateFailure: Reason?
    @Environment(\.dismiss) private var dismiss

    init(app: AppModel, showsDone: Bool) {
        self.app = app
        model = app.downloads
        self.showsDone = showsDone
    }

    var body: some View {
        let list = app.downloadsList
        NavigationStack(path: $path) {
            Group {
                if list.isEmpty {
                    ContentUnavailableView("Nothing Downloading", systemImage: BarItem.downloads.symbol)
                } else {
                    List {
                        ForEach(list.installs) { row in
                            if case .preparing(let preparation) = row.state {
                                PreparingRow(row: row, preparation: preparation) { path.append($0) }
                            }
                        }
                        if !list.updates.isEmpty {
                            UpdatesSection(list: list, library: app.library, open: { path.append($0) }, failure: $updateFailure)
                        }
                    }
                    .reportsContentHeight()
                    .failureAlert($updateFailure)
                }
            }
            .navigationTitle("Downloads")
            .toolbarTitleDisplayMode(.inline)
            .navigationDestination(for: TitleID.self) { title in
                DownloadDetailView(model: model, title: title)
                    .controllerBack()
            }
            .toolbar {
                if showsDone {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .defaultButton { dismiss() }
                            .controllerFocus(isInBar: true) { dismiss() }
                    }
                }
            }
            .failureAlert($model.failure)
        }
    }
}

struct PreparingRow: View {
    let row: DownloadsList.Row
    let preparation: InstallState.Preparation
    let open: (TitleID) -> Void

    var body: some View {
        NavigationLink(value: row.id) {
            DownloadRowLayout(title: row.id, name: row.name) {
                PreparationSummary(preparation: preparation)
                PreparationProgress(preparation: preparation)
            } accessory: {
                EmptyView()
            }
        }
        .controllerFocus { open(row.id) }
    }
}

struct DownloadRowLayout<Status: View, Accessory: View>: View {
    let title: TitleID
    let name: String
    @ViewBuilder let status: Status
    @ViewBuilder let accessory: Accessory
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                TitleArtwork(title: title, cornerRadius: 12)
                    .frame(width: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name)
                        .font(.headline)
                        .lineLimit(2)
                    status
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            accessory
        }
        .padding(.vertical, 2)
    }
}

private struct DownloadDetailView: View {
    let model: DownloadsModel
    let title: TitleID

    var body: some View {
        if let task = model.tasks.first(where: { $0.id == title }) {
            DownloadDetail(model: model, task: task)
        } else {
            ContentUnavailableView("Finished", systemImage: "checkmark.circle")
        }
    }
}

private struct DownloadDetail: View {
    let model: DownloadsModel
    let task: DownloadsModel.Task
    @State private var isConfirmingCancel = false

    var body: some View {
        SettingsForm {
            Section {
                LabeledContent("Status") { PreparationSummary(preparation: task.preparation) }
                if let hostName = task.hostName {
                    LabeledContent("Build Host", value: hostName)
                }
                switch task.preparation {
                case .building(.queued(let ahead, _), _) where ahead > 0:
                    LabeledContent("Builds Ahead", value: ahead, format: .number)
                case .building(.running(let progress), paused: nil):
                    LabeledContent("Step") {
                        Text("\(progress.stepIndex + 1) of \(progress.stepCount): \(Text(buildStep: progress.step.name))")
                    }
                    if let counted = progress.counted {
                        LabeledContent("Done in This Step") { counted.monospacedDigit() }
                    }
                    LabeledContent("Time on This Step", value: progress.elapsed.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
                case .downloading(let transfer):
                    if let waiting = transfer.waiting, waiting.kind == .source {
                        LabeledContent("Waiting Since") { Text(waiting.since, style: .time) }
                    }
                    LabeledContent("Downloaded", value: transfer.downloaded.formatted(.byteCount(style: .file)))
                    LabeledContent("Remaining", value: transfer.remaining.formatted(.byteCount(style: .file)))
                    if let speed = transfer.speedLine {
                        LabeledContent("Speed", value: speed)
                    }
                    if let timeLeft = transfer.timeLeftValue {
                        LabeledContent("Time Left", value: timeLeft)
                    }
                    if transfer.reused > 0 {
                        LabeledContent("Already on This Device", value: transfer.reused.formatted(.byteCount(style: .file)))
                    }
                case .failed(let reason):
                    Text(reason.message)
                        .foregroundStyle(Theme.failure)
                default:
                    EmptyView()
                }
            } footer: {
                if case .building(_, paused: .some) = task.preparation {
                    Text("Someone is playing a game on the build host’s Mac. Your game goes on by itself when they finish.")
                } else if case .downloading(let transfer) = task.preparation, transfer.waiting?.kind == .source {
                    Text("The build host is offline or doesn’t offer this download right now. It goes on by itself once the host is back.")
                }
            }
            if case .downloading(let transfer) = task.preparation, transfer.waiting?.kind == .directPath {
                RelayOffer(transfer: transfer) { await model.allowRelay(task) }
            }
            Section {
                if case .failed = task.preparation {
                    AsyncButton("Try Again") { await model.retry(task) }
                        .controllerFocus()
                } else {
                    Button("Stop Preparing", role: .destructive) { isConfirmingCancel = true }
                        .controllerFocus { isConfirmingCancel = true }
                }
            }
        }
        .busyScope()
        .navigationTitle(task.name)
        .question(isPresented: $isConfirmingCancel) {
            ChoiceList(id: "stop-\(task.id)", title: Text("Stop Preparing This Game?"), message: Text("Only this device stops. What’s already installed stays as it is."), choices: [
                Choice(id: "stop", title: Text("Stop Preparing"), role: .destructive) { Task { await model.cancel(task) } },
            ], startsOnCancel: true)
        }
    }
}

private struct RelayOffer: View {
    let transfer: TransferProgress
    let allow: () async -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            if transfer.offersRelay(at: context.date) {
                let estimate = transfer.relayEstimate
                Section {
                    AsyncButton("Download Through Relay") { await allow() }
                        .controllerFocus()
                } footer: {
                    Text("This device reaches the build host only through a relay right now. The remaining \(estimate.bytes.formatted(.byteCount(style: .file))) would take about \(estimate.duration.formatted(.units(allowed: [.hours, .minutes], width: .wide))) that way.")
                }
            }
        }
    }
}

struct PreparationSummary: View {
    let preparation: InstallState.Preparation

    var body: some View {
        Text(preparation.summary)
    }
}
