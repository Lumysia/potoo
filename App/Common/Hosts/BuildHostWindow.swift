#if os(macOS)
import PotooAppModel
import PotooInterface
import SwiftUI

struct BuildHostWindow: View {
    static let id = "build-host"

    private enum Pane: Hashable {
        case activity, stored
    }

    let whereToStart: LocalizedStringKey
    @State private var model: BuildHostActivityModel
    @State private var pane = Pane.activity
    @State private var deleting: StoredBuild?

    init(model: BuildHostActivityModel, whereToStart: LocalizedStringKey) {
        self.whereToStart = whereToStart
        _model = State(initialValue: model)
    }

    var body: some View {
        Group {
            if !model.isOn {
                ContentUnavailableView("Build Host Is Stopped", systemImage: "hammer", description: Text(whereToStart))
            } else if pane == .activity {
                activity
            } else {
                stored
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $pane) {
                    Text("Build Activity").tag(Pane.activity)
                    Text("Stored Builds").tag(Pane.stored)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
        .frame(minWidth: 520, minHeight: 360)
        .task { await model.follow() }
        .failureAlert($model.failure)
        .question($deleting) { build in
            ChoiceList(id: "delete-\(build.id)", title: Text("Delete This Build?"), message: Text("A device that asks for it again waits for a new build."), choices: [
                Choice(id: "delete", title: Text("Delete"), role: .destructive) { Task { await model.delete(build) } },
            ])
        }
        .controllerPanes($pane, in: [.activity, .stored])
        .controllerFocusGroup()
        .choicePanelHost()
    }

    private var activity: some View {
        List {
            Section("Now") {
                if model.open.isEmpty {
                    Text("Nothing is building.").foregroundStyle(.secondary)
                }
                if model.paused != nil {
                    Text("Paused while a game plays on this Mac.").foregroundStyle(.secondary)
                }
                ForEach(model.open) { job in
                    HostJobRow(job: job, engine: model.engines.name(of: job.engine)) {
                        Button("Cancel") { Task { await model.cancel(job) } }
                            .controllerFocus { Task { await model.cancel(job) } }
                    }
                }
            }
            Section("Recent") {
                if model.recent.isEmpty {
                    Text("No recent jobs.").foregroundStyle(.secondary)
                }
                ForEach(model.recent) { job in
                    HostJobRow(job: job, engine: model.engines.name(of: job.engine)) {
                        if job.kind == .game, job.state != .built {
                            Button("Build Again") { Task { await model.buildAgain(job) } }
                                .controllerFocus { Task { await model.buildAgain(job) } }
                        }
                    }
                }
            }
        }
    }

    private var stored: some View {
        List {
            Section {
                if model.builds.isEmpty {
                    Text("Games this Mac has built are kept here.").foregroundStyle(.secondary)
                }
                ForEach(model.builds) { build in
                    LabeledContent {
                        HStack(spacing: 12) {
                            Text(build.bytes, format: .byteCount(style: .file)).foregroundStyle(.secondary)
                            Button("Delete", role: .destructive) { deleting = build }
                                .controllerFocus { deleting = build }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: build.name)
                            (model.isOffered(build)
                                ? Text("\(build.platform.label) · \(model.engines.name(of: build.engine)) · Last used \(build.lastUsed, format: .relative(presentation: .named))")
                                : Text("\(build.platform.label) · \(model.engines.name(of: build.engine)), no longer offered · Last used \(build.lastUsed, format: .relative(presentation: .named))"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 2) {
                if let available = model.availableBytes {
                    Text("\(model.storedBytes.formatted(.byteCount(style: .file))) in builds, \(available.formatted(.byteCount(style: .file))) available")
                }
                if model.builds.contains(where: { !model.isOffered($0) }) {
                    Text("Builds made with an engine version this Mac no longer offers can be deleted.")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }
}

private struct HostJobRow<Actions: View>: View {
    let job: HostJob
    let engine: String
    @ViewBuilder let actions: Actions
    @State private var showsLog = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                icon.frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: job.name)
                    detail.font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                status.font(.callout).foregroundStyle(.secondary)
                actions
            }
            if job.state == .running {
                VStack(alignment: .leading, spacing: 3) {
                    PreparationBar(fraction: job.progress?.bar)
                    if let left = job.progress?.timeLeft {
                        left.font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 28)
            }
            if job.state == .failed, !job.logTail.isEmpty {
                Button(showsLog ? "Hide Log" : "Show Log") { showsLog.toggle() }
                    .buttonStyle(.link)
                    .controllerFocus { showsLog.toggle() }
                    .font(.caption)
                    .padding(.leading, 28)
                if showsLog {
                    Text(verbatim: job.logTail.joined(separator: "\n"))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 28)
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var icon: some View {
        switch job.state {
        case .running: ProgressView().controlSize(.small)
        case .queued: Image(systemName: "clock").foregroundStyle(.secondary)
        case .built: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
        case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(Theme.failure)
        case .cancelled: Image(systemName: "minus.circle").foregroundStyle(.secondary)
        }
    }

    private var detail: Text {
        let what = job.kind == .pipelines ? Text("Pipeline Archive · \(job.platform.label)") : Text(job.platform.label)
        let made = Text("\(what) · \(engine)")
        return job.askedBy.isEmpty ? made : Text("\(made) · For \(job.askedBy.formatted(.list(type: .and)))")
    }

    @ViewBuilder private var status: some View {
        switch job.state {
        case .queued:
            Text("Waiting")
        case .running:
            job.progress?.line ?? Text("Starting…")
        case .built:
            finished(Text("Built"))
        case .failed:
            finished(job.failedStep.map { Text("Failed at \(Text(buildStep: $0))") } ?? Text("Failed"))
        case .cancelled:
            finished(Text("Cancelled"))
        }
    }

    private func finished(_ outcome: Text) -> Text {
        guard let finished = job.finished else { return outcome }
        return Text("\(outcome) · \(finished, format: .relative(presentation: .named))")
    }
}

private extension Platform {
    var label: LocalizedStringResource {
        switch self {
        case .iOS: "iPhone and iPad"
        case .macOS: "Mac"
        }
    }
}
#endif
