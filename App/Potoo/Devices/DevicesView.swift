import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore
#if os(iOS)
import VisionKit
#endif

struct DevicesView: View {
    @State private var model: DevicesModel
    @State private var isAddingDevice = false
    @State private var choosing: Device?
    @State private var renaming: Device?
    @State private var draftName = ""

    init(model: DevicesModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            if !model.requests.isEmpty {
                Section("Waiting for Approval") {
                    ForEach(model.requests) { request in
                        HStack {
                            Text(request.name)
                            Spacer()
                            AsyncButton("Deny") { await model.deny(request) }
                                .buttonStyle(.bordered)
                            AsyncButton("Approve") { await model.approve(request) }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
            Section {
                ForEach(model.devices) { device in
                    Button {
                        choosing = device
                    } label: {
                        DeviceRow(device: device)
                    }
                    .foregroundStyle(.primary)
                    .rowActions {
                        Button("Rename", systemImage: "pencil") { rename(device) }
                        if model.canManage(device) {
                            AsyncButton("Remove", systemImage: "trash", role: .destructive) { await model.remove(device) }
                            AsyncButton("Make Main Device", systemImage: "star") { await model.makeMain(device) }
                        }
                    }
                }
                if model.devices.count < DevicesModel.limit {
                    Button("Add Device") { isAddingDevice = true }
                }
            } header: {
                Text("Your Devices")
            } footer: {
                Text("Up to \(DevicesModel.limit) devices. Your main device approves and removes them.")
            }
            if !model.hosts.isEmpty || model.thisMac?.people.isEmpty == false {
                Section("Build Hosts") {
                    ForEach(model.hosts, id: \.id) { host in
                        LabeledContent {
                            if let status = host.status {
                                if status.queued > 0 {
                                    Text("\(status.queued) waiting")
                                } else {
                                    Text("Online")
                                }
                            } else {
                                Text("Offline")
                            }
                        } label: {
                            Label(host.name, systemImage: "desktopcomputer")
                        }
                    }
                    if let thisMac = model.thisMac {
                        ForEach(thisMac.people) { person in
                            HostPersonRow(person: person) { allow in await thisMac.answer(person, allow: allow) }
                        }
                    }
                }
            }
        }
        .busyScope()
        .navigationTitle("Devices and Hosts")
        .task { await model.follow() }
        .sheet(isPresented: $isAddingDevice, onDismiss: { Task { await model.cancelAdding() } }) {
            AddDeviceSheet(model: model)
                .sheetSize()
        }
        .confirmationDialog(
            choosing.map { Text(verbatim: $0.name) } ?? Text(verbatim: ""),
            isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } }),
            titleVisibility: .visible,
            presenting: choosing
        ) { device in
            Button("Rename") { rename(device) }
            if model.canManage(device) {
                Button("Make Main Device") { Task { await model.makeMain(device) } }
                Button("Remove Device", role: .destructive) { Task { await model.remove(device) } }
            }
        } message: { device in
            if model.canManage(device) {
                Text("It stops syncing with your other devices. You can add it again as a new device.")
            } else if let main = model.mainDevice, !main.isThisDevice {
                Text("Only your main device, \(main.name), can remove devices.")
            }
        }
        .alert("Rename Device", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { device in
            TextField("Name", text: $draftName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { Task { await model.rename(device, to: draftName) } }
        }
        .failureAlert(model.failure, covered: isAddingDevice) { model.failure = nil }
    }

    private func rename(_ device: Device) {
        draftName = device.name
        renaming = device
    }
}

private struct DeviceRow: View {
    let device: Device

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: device.name)
            if let status {
                Text(verbatim: status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var status: String? {
        var parts: [String] = []
        if device.isThisDevice { parts.append(String(localized: "This Device")) }
        if device.isKeeper { parts.append(String(localized: "Main Device")) }
        if !device.isThisDevice, let seen = device.lastSeen {
            parts.append(String(localized: "Last seen \(seen.formatted(.relative(presentation: .named)))"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

private enum AddDevicePage: Hashable {
    case scan
}

private struct AddDeviceSheet: View {
    let model: DevicesModel
    @Environment(\.dismiss) private var dismiss
    @State private var path: [AddDevicePage] = []
    @State private var link = ""

    private var canAdd: Bool { model.adding == nil && !model.isLinking && !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func add() {
        guard canAdd else { return }
        Task { await model.add(link: link) }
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
                            AsyncButton("They Match") { await model.confirmWords(match: true) }
                            AsyncButton("They Don’t Match", role: .destructive) { await model.confirmWords(match: false) }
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
            .toolbar {
                if case .added = model.adding {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            model.finishAdding()
                            dismiss()
                        }
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    if model.adding == nil {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Add", action: add)
                                .disabled(!canAdd)
                        }
                    }
                }
            }
            #if os(iOS)
            .navigationDestination(for: AddDevicePage.self) { _ in
                ScanCodeView { payload in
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
            #if os(iOS)
            if DataScannerViewController.isSupported {
                NavigationLink(value: AddDevicePage.scan) {
                    Label("Scan Code", systemImage: "qrcode.viewfinder")
                }
            }
            #endif
            TextField("Link from the New Device", text: $link)
                .font(.body.monospaced())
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

#if os(iOS)
private struct ScanCodeView: View {
    let found: (String) -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if DataScannerViewController.isAvailable {
                CodeScanner(found: found)
                    .ignoresSafeArea()
                    .overlay(alignment: .bottom) {
                        Text("Point the camera at the code on the new device.")
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .glassEffect(.regular, in: .capsule)
                            .padding()
                    }
            } else {
                ContentUnavailableView {
                    Label("Camera Isn’t Available", systemImage: "camera.fill")
                } description: {
                    Text("Allow Potoo to use the camera in Settings to scan the code.")
                } actions: {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            }
        }
        .navigationTitle("Scan Code")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CodeScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        private var done = false

        init(found: @escaping (String) -> Void) {
            self.found = found
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for case .barcode(let barcode) in items {
                if let payload = barcode.payloadStringValue, payload.hasPrefix(LinkPayload.prefix) {
                    done = true
                    scanner.stopScanning()
                    found(payload)
                    return
                }
            }
        }
    }
}
#endif

private struct HostPersonRow: View {
    let person: HostPerson
    let answer: (Bool) async -> Void

    var body: some View {
        LabeledContent {
            if person.isAllowed {
                AsyncButton("Remove", role: .destructive) { await answer(false) }
            } else {
                HStack {
                    AsyncButton("Decline") { await answer(false) }
                    AsyncButton("Allow") { await answer(true) }
                }
            }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: person.name)
                    Text(person.isAllowed ? "Can build games on this Mac" : "Wants to build games on this Mac")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "person.crop.circle")
            }
        }
    }
}
