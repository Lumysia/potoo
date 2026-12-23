import CoreImage.CIFilterBuiltins
import PotooAppModel
import PotooInterface
import SwiftUI

struct IdentitySheet: View {
    let model: IdentityModel

    var body: some View {
        NavigationStack {
            Group {
                switch model.step {
                case .choose, nil: ChooseIdentityView(model: model)
                case .saveRecoveryPhrase(let words): RecoveryPhraseView(words: words, model: model)
                case .showLinkCode(let qr, let shortCode): LinkCodeView(qr: qr, shortCode: shortCode)
                case .compareWords(let words, let confirmed): CompareWordsView(words: words, confirmed: confirmed, model: model)
                case .waitingForKeeper(let keeper): WaitingForKeeperView(keeper: keeper)
                case .catchingUp: CatchingUpView()
                case .recover: RecoverView(model: model)
                }
            }
            .toolbar {
                if model.step.allowsCancel {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: model.cancel)
                            .disabled(!model.canCancel)
                            .controllerFocus(isInBar: true, action: model.cancel)
                    }
                }
            }
        }
        .interactiveDismissDisabled()
        .controllerCommands { $0 == .back && !(model.step.allowsCancel && model.canCancel) }
        .question(model.failure.map { ChoiceList.failure(Text($0.message)) }, style: .alert) { model.failure = nil }
        .question(model.conflict.map(Self.conflict), style: .alert) { model.conflict = nil }
    }

    private static func conflict(_ player: Player) -> ChoiceList {
        ChoiceList(id: "conflict-\(player.id)", title: Text("Already Used Here"), message: Text("\(player.name) already plays with this identity on this device. Switch to \(player.name) to use it."), choices: [], startsOnCancel: true, cancelTitle: Text("OK"))
    }
}

private extension IdentityModel.Failure {
    var message: LocalizedStringResource {
        switch self {
        case .wrongPhrase: "That recovery phrase isn’t right. Check every word and their order."
        case .burrow(let error): error.message
        case .device(let reason): reason.message
        }
    }
}

private extension Optional<IdentityModel.Step> {
    var allowsCancel: Bool {
        if case .saveRecoveryPhrase = self { false } else { true }
    }
}

private struct ChooseIdentityView: View {
    let model: IdentityModel
    @State private var name = ""

    var body: some View {
        SettingsForm {
            Section {
                TextField("Your Name", text: $name)
                    .textContentType(.nickname)
                    .disabled(model.isWorking)
                    .controllerField()
                Button(action: create) {
                    ProgressLabel(isRunning: model.working == .create) { Text("Create Online Identity") }
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isWorking)
                .controllerFocus(action: create)
            } header: {
                Text("New to Potoo Online")
            } footer: {
                Text("Friends, rooms and build hosts need an online identity. This device becomes your main device.")
            }
            Section {
                Button(action: link) {
                    ProgressLabel(isRunning: model.working == .link) { Text("Use the Identity from Another Device") }
                }
                .disabled(model.isWorking)
                .controllerFocus(action: link)
                Button("Recover with Recovery Phrase", action: model.showRecovery)
                    .disabled(model.isWorking)
                    .controllerFocus(action: model.showRecovery)
            } header: {
                Text("Already Have One")
            }
        }
        .navigationTitle("Online Identity")
        .onAppear { if name.isEmpty { name = model.player.name } }
    }

    private func create() {
        Task { await model.create(name: name.trimmingCharacters(in: .whitespacesAndNewlines), deviceName: DeviceName.current) }
    }

    private func link() {
        Task { await model.link(deviceName: DeviceName.current) }
    }
}

private struct RecoveryPhraseView: View {
    let words: [String]
    let model: IdentityModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SettingsForm {
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: typeSize.isAccessibilitySize ? 1 : 3), alignment: .leading, spacing: 10) {
                    ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(index + 1, format: .number)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Text(verbatim: word)
                                .font(.body.monospaced())
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, 6)
                .copyable(words.joined(separator: " "), sensitive: true)
            } footer: {
                Text("Write these words down in order and keep them offline. They’re the only way back if you lose every device, and they’re shown only now.")
            }
            Section {
                Button("I Wrote Them Down in Order", action: model.confirmRecoveryPhraseSaved)
                    .controllerFocus(isDefault: true, action: model.confirmRecoveryPhraseSaved)
            }
        }
        .navigationTitle("Recovery Phrase")
    }
}

private struct LinkCodeView: View {
    let qr: Data
    let shortCode: String

    private var link: String { LinkPayload.text(qr: qr, shortCode: shortCode) }

    var body: some View {
        SettingsForm {
            Section {
                VStack(spacing: 16) {
                    if let image = QRCode.image(for: Data(link.utf8)) {
                        image
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 240)
                            .accessibilityLabel(Text("Code to scan"))
                    }
                    Text(verbatim: shortCode)
                        .font(.title2.monospaced())
                        .copyable(shortCode)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical)
            } footer: {
                Text("On a device that has your identity, open Me › Devices and Hosts › Add Device and scan this code, or paste its link there.")
            }
            Section {
                ShareLink(item: link) {
                    Label("Share Link", systemImage: "square.and.arrow.up")
                }
                .copyable(link)
            }
        }
        .navigationTitle("Link This Device")
    }
}

private struct CompareWordsView: View {
    let words: [String]
    let confirmed: Bool
    let model: IdentityModel

    var body: some View {
        SettingsForm {
            Section {
                Text(verbatim: words.joined(separator: "  "))
                    .font(.title3.monospaced())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical)
            } footer: {
                Text("Continue only if your other device shows the same words.")
            }
            Section {
                if confirmed {
                    HStack {
                        ProgressView()
                        Text("Waiting for your other device…")
                    }
                } else {
                    Button("They Match") { confirm(true) }
                        .controllerFocus { confirm(true) }
                    Button("They Don’t Match", role: .destructive) { confirm(false) }
                        .controllerFocus { confirm(false) }
                }
            }
        }
        .navigationTitle("Compare Words")
    }

    private func confirm(_ match: Bool) {
        Task { await model.confirmWords(match: match) }
    }
}

private struct CatchingUpView: View {
    var body: some View {
        ContentUnavailableView {
            ProgressView()
        } description: {
            Text("Bringing over your friends, chats and settings from your other devices…")
        }
        .navigationTitle("Getting Your Data")
    }
}

private struct WaitingForKeeperView: View {
    let keeper: String

    var body: some View {
        ContentUnavailableView {
            ProgressView()
        } description: {
            Text("Approve this device on \(keeper), your main device.")
        }
        .navigationTitle("Waiting for Approval")
    }
}

private struct RecoverView: View {
    let model: IdentityModel
    @State private var text = ""

    var body: some View {
        SettingsForm {
            Section {
                Label("Your identity and your place among your friends come back.", systemImage: "checkmark.circle")
                Label("Chats come back from your friends’ devices.", systemImage: "arrow.triangle.2.circlepath")
                Label("Private settings, favorites and notes kept only on lost devices don’t come back. Saves in iCloud aren’t affected.", systemImage: "xmark.circle")
            } header: {
                Text("What Recovery Brings Back")
            }
            Section {
                ProseField(title: "24 Words", text: $text)
                    .lineLimit(4...8)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .disabled(model.isWorking)
                    .controllerField()
                Button(action: recover) {
                    ProgressLabel(isRunning: model.working == .recover) { Text("Recover") }
                }
                .disabled(text.split(whereSeparator: \.isWhitespace).count != 24 || model.isWorking)
                .controllerFocus(action: recover)
            }
        }
        .navigationTitle("Recover")
    }

    private func recover() {
        Task { await model.recover(phrase: text, deviceName: DeviceName.current) }
    }
}

enum QRCode {
    static func image(for data: Data) -> Image? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage, let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return Image(decorative: cgImage, scale: 1)
    }
}

enum DeviceName {
    static var current: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        UIDevice.current.name
        #endif
    }
}

extension View {
    /// Setting up, linking or recovering an online identity, shown by the presentation in front:
    /// a sheet asked for from under another sheet waits unseen.
    func identitySheet(_ model: IdentityModel, isInFront: Bool = true) -> some View {
        sheet(isPresented: Binding(get: { isInFront && model.step != nil }, set: { if !$0 { model.cancel() } })) {
            IdentitySheet(model: model)
                .sheetSize()
        }
    }
}
