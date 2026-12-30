import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

struct DevicesSheet: View {
    let model: DevicesModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DevicesView(model: model)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .controllerFocus(isInBar: true) { dismiss() }
                    }
                }
        }
    }
}

struct DevicesView: View {
    @Environment(AppModel.self) private var app
    @State private var model: DevicesModel
    @State private var isAddingDevice = false
    @State private var renaming: Device?
    @State private var draftName = ""
    @State private var change: DeviceChange?

    init(model: DevicesModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            if !model.requests.isEmpty {
                Section("Waiting for Approval") {
                    ForEach(model.requests) { request in
                        HStack(spacing: 12) {
                            DeviceAvatarView(color: nil)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: request.name)
                                Text("Wants to join your devices")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            AsyncButton("Deny") { await model.deny(request) }
                                .secondaryButton()
                                .controllerFocus(shape: .capsule)
                            AsyncButton("Approve") { await model.approve(request, for: OwnerPurpose.devices) }
                                .buttonStyle(.borderedProminent)
                                .controllerFocus(shape: .capsule)
                        }
                    }
                }
            }
            Section {
                ForEach(model.entries) { entry in
                    PageLink {
                        DevicePage(model: model, id: entry.id)
                    } label: {
                        DeviceRow(entry: entry)
                    }
                    .rowActions(title: Text(verbatim: entry.device.name), actions(for: entry.device))
                }
                if model.devices.count < DevicesModel.limit {
                    Button("Add Device", systemImage: "plus") { isAddingDevice = true }
                        .controllerFocus { isAddingDevice = true }
                }
            } header: {
                Text("Your Devices")
            } footer: {
                Text("Up to \(DevicesModel.limit) devices. Your main device approves and removes them.")
            }
            if let hosts = app.buildHosts(on: model.burrow) {
                Section {
                    PageLink {
                        FeaturePage.buildHosts(hosts)
                    } label: {
                        Label("Build Hosts", systemImage: "desktopcomputer")
                    }
                } footer: {
                    Text("The Macs that build games for your devices.")
                }
            }
        }
        .busyScope()
        .navigationTitle("Devices and Hosts")
        .task { await model.follow() }
        .presentsSheet(isPresented: $isAddingDevice, onDismiss: { Task { await model.cancelAdding() } }) {
            AddDeviceSheet(model: model)
                .sheetSize()
        }
        .renameDeviceAlert($renaming, draft: $draftName, model: model)
        .deviceChangeQuestion($change, model: model)
        .failureAlert(model.failure, covered: isAddingDevice) { model.failure = nil }
        .failureAlert(Binding(get: { isAddingDevice ? nil : model.refusal }, set: { model.refusal = $0 }))
    }

    private func rename(_ device: Device) {
        draftName = device.name
        renaming = device
    }

    private func actions(for device: Device) -> [Choice] {
        let rename = Choice(id: "rename", title: Text("Rename"), systemImage: "pencil") { self.rename(device) }
        guard model.canManage(device) else { return [rename] }
        return [
            rename,
            Choice(id: "remove", title: Text("Remove"), systemImage: "trash", role: .destructive) { change = .remove(device) },
            Choice(id: "main", title: Text("Make Main Device"), systemImage: "star") { change = .makeMain(device) },
        ]
    }
}

private struct DeviceRow: View {
    let entry: DeviceEntry

    var body: some View {
        HStack(spacing: 12) {
            DeviceAvatarView(color: entry.device.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.device.name)
                if let about = entry.about {
                    Text(verbatim: about)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let marks = entry.marks {
                    Text(verbatim: marks)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private enum AddDevicePage: Hashable {
    case scan
}

struct AddDeviceSheet: View {
    let model: DevicesModel
    @Environment(\.dismiss) private var dismiss
    @State private var path: [AddDevicePage] = []
    @State private var link = ""

    private var canAdd: Bool { model.adding == nil && !model.isLinking && !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func add() {
        guard canAdd else { return }
        Task { await model.add(link: link) }
    }

    private static func isLink(_ text: String) -> Bool {
        text.hasPrefix(LinkPayload.prefix)
    }

    private func finish() {
        model.finishAdding()
        dismiss()
    }

    var body: some View {
        NavigationStack(path: $path) {
            SettingsForm {
                switch model.adding {
                case nil:
                    methods
                case .compare(let words, let confirmed):
                    Section {
                        Text(verbatim: words.joined(separator: "  "))
                            .font(.title3.monospaced())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical)
                    } footer: {
                        Text("Add it only if the new device shows the same words.")
                    }
                    Section {
                        if confirmed {
                            HStack {
                                ProgressView()
                                Text("Waiting for the new device…")
                            }
                        } else {
                            AsyncButton("They Match") { await model.confirmWords(match: true, for: OwnerPurpose.devices) }
                                .controllerFocus()
                            AsyncButton("They Don’t Match", role: .destructive) { await model.confirmWords(match: false, for: OwnerPurpose.devices) }
                                .controllerFocus()
                        }
                    }
                case .waiting:
                    HStack {
                        ProgressView()
                        Text("Connecting to the new device…")
                    }
                case .added(let name):
                    Section {
                        Label("\(name) is now one of your devices.", systemImage: "checkmark.circle.fill")
                    }
                }
            }
            .busyScope()
            .navigationTitle("Add Device")
            .failureAlert(model.failure) { model.failure = nil }
            .failureAlert(Binding(get: { model.refusal }, set: { model.refusal = $0 }))
            .toolbar {
                if case .added = model.adding {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: finish)
                            .defaultButton(finish)
                            .controllerFocus(isInBar: true, action: finish)
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    if model.adding == nil {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Add", action: add)
                                .defaultButton(add)
                                .controllerFocus(isInBar: true, action: add)
                                .disabled(!canAdd)
                        }
                    }
                }
            }
            #if os(iOS)
            .navigationDestination(for: AddDevicePage.self) { _ in
                ScanCodeView(prompt: "Point the camera at the code on the new device.", accepts: Self.isLink) { payload in
                    path = []
                    Task { await model.add(link: payload) }
                }
            }
            #endif
        }
    }

    @ViewBuilder
    private var methods: some View {
        Section {
            CodeReaderRows(accepts: Self.isLink, scan: { path.append(.scan) }) { payload in
                Task { await model.add(link: payload) }
            }
            TextField("Link from the New Device", text: $link)
                .font(.body.monospaced())
                .controllerField()
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .onSubmit(add)
        } footer: {
            #if os(iOS)
            Text("On the new device, choose “Use the Identity from Another Device”, then scan its code or paste its link here.")
            #else
            Text("On the new device, choose “Use the Identity from Another Device”, then paste its link here.")
            #endif
        }
    }
}
