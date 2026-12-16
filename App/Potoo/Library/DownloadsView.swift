import PotooAppModel
import PotooInterface
import SwiftUI

struct DownloadsView: View {
    @Bindable var model: DownloadsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if model.tasks.isEmpty {
                    ContentUnavailableView("Nothing Downloading", systemImage: "arrow.down.circle")
                } else {
                    List(model.tasks) { task in
                        NavigationLink(value: task.id) {
                            DownloadRow(task: task)
                        }
                    }
                    .reportsContentHeight()
                }
            }
            .navigationTitle("Downloads")
            .toolbarTitleDisplayMode(.inline)
            .navigationDestination(for: TitleID.self) { title in
                DownloadDetailView(model: model, title: title)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .failureAlert($model.failure)
        }
    }
}

private struct DownloadRow: View {
    let task: DownloadsModel.Task

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(task.name)
                .font(.headline)
            PreparationSummary(preparation: task.preparation)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let fraction = task.preparation.fraction {
                ProgressView(value: fraction)
            }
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
                case .building(let progress?):
                    LabeledContent("Step") {
                        Text("\(progress.stepIndex + 1) of \(progress.stepCount): \(Text(buildStep: progress.step.name))")
                    }
                    LabeledContent("Time on This Step", value: progress.elapsed.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
                case .downloading(let transfer):
                    LabeledContent("Downloaded", value: transfer.downloaded.formatted(.byteCount(style: .file)))
                    LabeledContent("Remaining", value: max(transfer.toDownload - transfer.downloaded, 0).formatted(.byteCount(style: .file)))
                    if transfer.reused > 0 {
                        LabeledContent("Already on This Device", value: transfer.reused.formatted(.byteCount(style: .file)))
                    }
                case .failed(let reason):
                    Text(reason.message)
                        .foregroundStyle(.red)
                default:
                    EmptyView()
                }
            }
            if case .downloading(let transfer) = task.preparation, transfer.waitingForDirectPathSince != nil {
                RelayOffer(transfer: transfer) { await model.allowRelay(task) }
            }
            Section {
                if case .failed = task.preparation {
                    AsyncButton("Try Again") { await model.retry(task) }
                } else {
                    Button("Stop Preparing", role: .destructive) { isConfirmingCancel = true }
                }
            }
        }
        .busyScope()
        .navigationTitle(task.name)
        .confirmationDialog("Stop Preparing This Game?", isPresented: $isConfirmingCancel, titleVisibility: .visible) {
            AsyncButton("Stop Preparing", role: .destructive) { await model.cancel(task) }
        } message: {
            Text("Only this device stops. What’s already installed stays as it is.")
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
        switch preparation {
        case .building: Text("Preparing on Build Host")
        case .downloadable: Text("Ready to Download")
        case .downloading(let transfer) where transfer.waitingForDirectPathSince != nil:
            Text("Waiting for a Direct Connection")
        case .downloading(let transfer):
            if let fraction = transfer.fraction {
                Text("Downloading \(fraction, format: .percent.precision(.fractionLength(0)))")
            } else {
                Text("Downloading")
            }
        case .placing: Text("Installing")
        case .failed: Text("Couldn’t Prepare")
        }
    }
}

extension InstallState.Preparation {
    var fraction: Double? {
        switch self {
        case .building(let progress): progress?.progress?.fraction
        case .downloading(let transfer): transfer.fraction
        default: nil
        }
    }
}
