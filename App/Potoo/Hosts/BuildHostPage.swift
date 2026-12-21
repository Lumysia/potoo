import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

/// One build host the person uses, made like a friend's page: the host and how it is doing, the
/// name it has on this person's devices, and the way to stop using it.
struct BuildHostPage: View {
    let model: BuildHostsModel
    let id: HostEntry.ID
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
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
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await model.followHosts() }
        .onAppear { name = model.person(id)?.nickname ?? "" }
        .onChange(of: model.person(id)?.nickname) { _, new in name = new ?? "" }
        .removeHostDialog($removing, model: model)
        .failureAlert(model.failure) { model.failure = nil }
    }

    private func content(_ entry: HostEntry) -> some View {
        SettingsForm {
            ProfileTop(name: entry.host.name) {
                HostAvatarView(size: 96)
            } details: {
                Text(verbatim: entry.text)
            } actions: {}
            Section {
                LabeledContent("Name") {
                    TextField("Name", text: $name, prompt: Text(verbatim: model.person(id)?.profile.name ?? entry.host.name))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .submitLabel(.done)
                        .onSubmit { Task { await model.rename(id, to: name) } }
                }
            } footer: {
                Text("Only you see this name. Leave it empty to use the name the host gives itself.")
            }
            Section {
                Button("Remove Build Host", role: .destructive) { removing = entry }
                    .formRowButtons()
            } footer: {
                Text("It stops building games for you on all your devices. Games you installed stay, and you can add it again with its friend code.")
            }
        }
    }
}
