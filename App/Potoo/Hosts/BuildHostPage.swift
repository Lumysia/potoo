import PotooAppModel
import PotooInterface
import SwiftUI

/// One build host the person uses: how it is doing, and the two things that can be done to it.
struct BuildHostPage: View {
    let model: BuildHostsModel
    let id: HostEntry.ID
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: HostEntry?
    @State private var draftName = ""
    @State private var removing: HostEntry?

    private var entry: HostEntry? { model.used.first { $0.id == id } }

    var body: some View {
        Group {
            if let entry {
                content(entry)
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
        .navigationTitle(entry?.host.name ?? "")
        .task { await model.followHosts() }
        .renameHostAlert($renaming, draft: $draftName, model: model)
        .removeHostDialog($removing, model: model)
    }

    private func content(_ entry: HostEntry) -> some View {
        SettingsForm {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 56))
                        .foregroundStyle(.secondary)
                    Text(verbatim: entry.host.name).font(.title2.bold())
                    Text(verbatim: entry.text).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
            }
            Section {
                Button("Rename", systemImage: "pencil") {
                    draftName = entry.host.name
                    renaming = entry
                }
            }
            Section {
                Button("Remove Build Host", systemImage: "trash", role: .destructive) { removing = entry }
            } footer: {
                Text("It stops building games for you on all your devices. Games you installed stay, and you can add it again with its friend code.")
            }
        }
    }
}
