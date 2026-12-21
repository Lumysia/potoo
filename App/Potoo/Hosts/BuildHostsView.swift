import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

/// Where the build hosts a person uses are added, renamed and removed, the same on every device.
/// A Mac that can run a host of its own also turns it on here, below the hosts it uses.
struct BuildHostsView: View {
    @State private var model: BuildHostsModel
    @State private var renaming: HostEntry?
    @State private var draftName = ""
    @State private var removing: HostEntry?

    init(model: BuildHostsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            Section {
                ForEach(model.used) { entry in
                    NavigationLink {
                        BuildHostPage(model: model, id: entry.id)
                    } label: {
                        HostRow(name: entry.host.name, detail: entry.text)
                    }
                    .rowActions {
                        Button("Rename", systemImage: "pencil") {
                            draftName = entry.host.name
                            renaming = entry
                        }
                        Button("Remove", systemImage: "trash", role: .destructive) { removing = entry }
                    }
                }
                ForEach(model.waiting) { person in
                    HostRow(name: person.displayName, detail: String(localized: "Waiting for its owner to allow you"))
                }
                NavigationLink {
                    AddBuildHostView(model: model)
                } label: {
                    Label("Add Build Host", systemImage: "plus")
                }
            } header: {
                Text("Build Hosts")
            } footer: {
                Text("Add a build host with the friend code its owner gives you. Once they allow you, its games appear in Add Game.")
            }
            #if os(macOS)
            if let thisMac = model.thisMac {
                ThisMacHostSections(model: thisMac, entry: model.thisMacEntry)
            }
            #endif
        }
        .busyScope()
        .navigationTitle("Build Hosts")
        .task { await model.follow() }
        .renameHostAlert($renaming, draft: $draftName, model: model)
        .removeHostDialog($removing, model: model)
        .failureAlert(model.failure) { model.failure = nil }
        #if os(macOS)
        .failureAlert(Binding(get: { model.thisMac?.failure }, set: { model.thisMac?.failure = $0 }))
        #endif
    }
}

struct HostRow: View {
    let name: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "desktopcomputer")
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name)
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func renameHostAlert(_ host: Binding<HostEntry?>, draft: Binding<String>, model: BuildHostsModel) -> some View {
        alert("Rename Build Host", isPresented: Binding(get: { host.wrappedValue != nil }, set: { if !$0 { host.wrappedValue = nil } }), presenting: host.wrappedValue) { entry in
            TextField("Name", text: draft)
            Button("Cancel", role: .cancel) {}
            Button("Save") { Task { await model.rename(entry.id, to: draft.wrappedValue) } }
        } message: { _ in
            Text("Leave it empty to use the name the host gives itself.")
        }
    }

    func removeHostDialog(_ host: Binding<HostEntry?>, model: BuildHostsModel) -> some View {
        confirmationDialog("Remove Build Host?", isPresented: Binding(get: { host.wrappedValue != nil }, set: { if !$0 { host.wrappedValue = nil } }), titleVisibility: .visible, presenting: host.wrappedValue) { entry in
            AsyncButton("Remove “\(entry.host.name)”", role: .destructive) { await model.remove(entry.id) }
        } message: { entry in
            Text("\(entry.host.name) stops building games for you on all your devices. Games you installed stay, and you can add it again with its friend code.")
        }
    }
}
