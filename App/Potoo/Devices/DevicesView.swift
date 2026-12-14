import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore
#if os(iOS)
import VisionKit
#endif

struct DevicesView: View {
    @State private var model: DevicesModel
    @State private var isScanning = false

    init(model: DevicesModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        List {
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
                    HStack {
                        Text(device.name)
                        Spacer()
                        if device.isThisDevice {
                            Text("This Device").foregroundStyle(.secondary)
                        }
                        if device.isKeeper {
                            Text("Main Device").foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        if model.isMainDevice, !device.isThisDevice {
                            AsyncButton("Remove", role: .destructive) { await model.remove(device) }
                            AsyncButton("Make Main") { await model.makeMain(device) }
                        }
                    }
                    .contextMenu {
                        if model.isMainDevice, !device.isThisDevice {
                            AsyncButton("Make Main Device", systemImage: "star") { await model.makeMain(device) }
                            AsyncButton("Remove", systemImage: "trash", role: .destructive) { await model.remove(device) }
                        }
                    }
                }
                #if os(iOS)
                if DataScannerViewController.isSupported, model.devices.count < DevicesModel.limit {
                    Button("Add Device") { isScanning = true }
                }
                #endif
            } header: {
                Text("Your Devices")
            } footer: {
                Text("Up to \(DevicesModel.limit) devices. Your main device approves new ones and can remove them; a removed device stops getting new messages, but what it already has stays on it.")
            }
            Section {
                ForEach(model.hosts, id: \.id) { host in
                    HStack {
                        Label(host.name, systemImage: "desktopcomputer")
                        Spacer()
                        if let status = host.status {
                            Text("\(status.queued) waiting")
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Offline").foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Build Hosts")
            } footer: {
                Text("A build host is added like a friend, with its friend code; its owner then lets you send it games to prepare.")
            }
        }
        .busyScope()
        .navigationTitle("Devices and Hosts")
        .task { await model.follow() }
        #if os(iOS)
        .sheet(isPresented: $isScanning) {
            CodeScanner { payload in
                isScanning = false
                Task { await model.add(scanned: payload) }
            }
            .ignoresSafeArea()
        }
        #endif
        .sheet(item: Binding(get: { model.adding.map(AddingStep.init) }, set: { if $0 == nil { Task { await model.cancelAdding() } } })) { step in
            AddDeviceSheet(step: step.value, model: model)
                .sheetSize()
        }
        .alert("Couldn’t Finish", isPresented: Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })) {
            Button("OK") {}
        } message: {
            Text("Check that you scanned the code Potoo shows on the new device, then try again.")
        }
    }
}

private struct AddingStep: Identifiable {
    let value: DevicesModel.Adding
    var id: Int { 0 }
}

private struct AddDeviceSheet: View {
    let step: DevicesModel.Adding
    let model: DevicesModel

    var body: some View {
        NavigationStack {
            Form {
                switch step {
                case .compare(let words):
                    Section {
                        Text(verbatim: words.joined(separator: "  "))
                            .font(.title3.monospaced())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical)
                    } footer: {
                        Text("The new device shows four words too. Add it only if they’re the same, in the same order.")
                    }
                    Section {
                        AsyncButton("They Match") { await model.confirmWords(match: true) }
                        AsyncButton("They Don’t Match", role: .destructive) { await model.confirmWords(match: false) }
                    }
                case .waiting:
                    HStack {
                        ProgressView()
                        Text("Connecting to the new device…")
                    }
                case .added(let name):
                    Section {
                        Label("\(name) is now one of your devices.", systemImage: "checkmark.circle.fill")
                        Button("Done") { model.finishAdding() }
                    }
                }
            }
            .formStyle(.grouped)
            .busyScope()
            .navigationTitle("Add Device")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { Task { await model.cancelAdding() } }
                }
            }
        }
    }
}

#if os(iOS)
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
