import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

/// One of the person's devices, as Apple's account pages show a device: what it is, how it
/// looks in games, and the things that can be done to it.
struct DevicePage: View {
    let model: DevicesModel
    let id: Device.ID
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: Device?
    @State private var draftName = ""
    @State private var change: DeviceChange?

    private var entry: DeviceEntry? { model.entries.first { $0.id == id } }

    var body: some View {
        Group {
            if let entry {
                content(entry)
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
        .navigationTitle(entry?.device.name ?? "")
        .renameDeviceAlert($renaming, draft: $draftName, model: model)
        .deviceChangeQuestion($change, model: model)
    }

    private func content(_ entry: DeviceEntry) -> some View {
        let device = entry.device
        return SettingsForm {
            Section {
                VStack(spacing: 8) {
                    DeviceAvatarView(color: device.color, size: 88)
                    Text(verbatim: device.name).font(.title2.bold())
                    if let marks = entry.marks {
                        Text(verbatim: marks).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Section {
                ChoiceGrid(choices: DeviceRing.colors, chosen: Binding(get: { device.color ?? "" }, set: { color in Task { await model.setRing(color, of: device) } }), name: ColorName.name) { color, _ in
                    Circle().fill(PlayerAvatarView.color(named: color).gradient)
                }
            } header: {
                Text("Ring Color")
            } footer: {
                Text("Shown around your picture for this device in rooms and games.")
            }
            if let details = entry.details {
                Section {
                    LabeledContent("Kind", value: details.kindText)
                    LabeledContent("System", value: details.systemText)
                    LabeledContent("Added", value: details.linked.formatted(.dateTime.month().day().year()))
                    if !device.isThisDevice, let seen = device.lastSeen {
                        LabeledContent("Last Seen", value: seen.formatted(.relative(presentation: .named)))
                    }
                }
            }
            Section {
                Button("Rename", systemImage: "pencil") { rename(device) }
                    .controllerFocus { rename(device) }
                if model.canManage(device) {
                    Button("Make Main Device", systemImage: "star") { change = .makeMain(device) }
                        .controllerFocus { change = .makeMain(device) }
                }
            }
            if model.canManage(device) {
                Section {
                    Button("Remove Device", systemImage: "trash", role: .destructive) { change = .remove(device) }
                        .controllerFocus { change = .remove(device) }
                } footer: {
                    Text("It stops syncing with your other devices. You can add it again as a new device.")
                }
            } else if !device.isThisDevice, let main = model.mainDevice {
                Section {} footer: {
                    Text("Only your main device, \(main.name), can remove devices.")
                }
            }
        }
    }

    private func rename(_ device: Device) {
        draftName = device.name
        renaming = device
    }
}

/// A change to one of the person's devices that is asked before it is made.
enum DeviceChange {
    case remove(Device)
    case makeMain(Device)

    func question(_ model: DevicesModel) -> ChoiceList {
        switch self {
        case .remove(let device):
            ChoiceList(id: "remove-\(device.id)", title: Text("Remove \(device.name) from Your Devices?"), message: Text("It stops syncing with your other devices. You can add it again as a new device."), choices: [
                Choice(id: "remove", title: Text("Remove Device"), role: .destructive) { Task { await model.remove(device) } },
            ], startsOnCancel: true)
        case .makeMain(let device):
            ChoiceList(id: "main-\(device.id)", title: Text("Make \(device.name) Your Main Device?"), message: Text("Your main device approves and removes your other devices."), choices: [
                Choice(id: "main", title: Text("Make Main Device")) { Task { await model.makeMain(device) } },
            ])
        }
    }
}

extension View {
    func deviceChangeQuestion(_ change: Binding<DeviceChange?>, model: DevicesModel) -> some View {
        question(change) { $0.question(model) }
    }

    /// Asks for a device's new name. Typing takes a keyboard, so a controller only cancels it.
    func renameDeviceAlert(_ device: Binding<Device?>, draft: Binding<String>, model: DevicesModel) -> some View {
        alert("Rename Device", isPresented: Binding(get: { device.wrappedValue != nil }, set: { if !$0 { device.wrappedValue = nil } }), presenting: device.wrappedValue) { device in
            TextField("Name", text: draft)
            Button("Cancel", role: .cancel) {}
            Button("Save") { Task { await model.rename(device, to: draft.wrappedValue) } }
        }
        .controllerCancels(while: device.wrappedValue != nil) { device.wrappedValue = nil }
    }
}
