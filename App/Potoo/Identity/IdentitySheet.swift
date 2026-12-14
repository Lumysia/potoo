import CoreImage.CIFilterBuiltins
import PotooAppModel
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
                case .compareWords(let words): CompareWordsView(words: words, model: model)
                case .waitingForKeeper(let keeper): WaitingForKeeperView(keeper: keeper)
                case .recover: RecoverView(model: model)
                }
            }
            .toolbar {
                if model.step.allowsCancel {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { model.cancel() }
                            .disabled(!model.canCancel)
                    }
                }
            }
        }
        .interactiveDismissDisabled()
        .alert("Couldn’t Finish", isPresented: Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })) {
            Button("OK") {}
        } message: {
            Text("Check your connection and try again.")
        }
        .alert("Already a Player Here", isPresented: Binding(get: { model.conflict != nil }, set: { if !$0 { model.conflict = nil } }), presenting: model.conflict) { _ in
            Button("OK") {}
        } message: { player in
            Text("This online identity belongs to \(player.name) on this device. Switch to \(player.name) to play with it.")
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
        Form {
            Section {
                TextField("Your Name", text: $name)
                    .textContentType(.nickname)
                    .disabled(model.isWorking)
                Button {
                    Task { await model.create(name: name.trimmingCharacters(in: .whitespacesAndNewlines), deviceName: DeviceName.current) }
                } label: {
                    ProgressLabel(isRunning: model.working == .create) { Text("Create Online Identity") }
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isWorking)
            } header: {
                Text("New to Potoo Online")
            } footer: {
                Text("Friends, rooms, build hosts and iCloud saves need an online identity. Your games and saves on this device work without one. This device becomes your main device, which approves your other devices.")
            }
            Section {
                Button {
                    Task { await model.link(deviceName: DeviceName.current) }
                } label: {
                    ProgressLabel(isRunning: model.working == .link) { Text("Use the Identity from Another Device") }
                }
                .disabled(model.isWorking)
                Button("Recover with Recovery Phrase") { model.showRecovery() }
                    .disabled(model.isWorking)
            } header: {
                Text("Already Have One")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Online Identity")
        .onAppear { if name.isEmpty { name = model.player.name } }
    }
}

private struct RecoveryPhraseView: View {
    let words: [String]
    let model: IdentityModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Form {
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
            } footer: {
                Text("Write these 24 words down in order and keep them offline. They are the only way back to your identity if you lose every device, and Potoo shows them only now.")
            }
            Section {
                Button("I Wrote Them Down in Order") { model.confirmRecoveryPhraseSaved() }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Recovery Phrase")
    }
}

private struct LinkCodeView: View {
    let qr: Data
    let shortCode: String

    var body: some View {
        Form {
            Section {
                VStack(spacing: 16) {
                    if let image = QRCode.image(for: Data(LinkPayload.text(qr: qr, shortCode: shortCode).utf8)) {
                        image
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 240)
                            .accessibilityLabel(Text("Code to scan"))
                    }
                    Text(verbatim: shortCode)
                        .font(.title2.monospaced())
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical)
            } footer: {
                Text("On a device that already has your identity, open Me, then Devices, then Add Device, and scan this code or type the short code.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Link This Device")
    }
}

private struct CompareWordsView: View {
    let words: [String]
    let model: IdentityModel

    var body: some View {
        Form {
            Section {
                Text(verbatim: words.joined(separator: "  "))
                    .font(.title3.monospaced())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical)
            } footer: {
                Text("Your other device shows four words too. Continue only if they’re the same, in the same order.")
            }
            Section {
                Button { Task { await model.confirmWords(match: true) } } label: {
                    ProgressLabel(isRunning: model.working == .compareWords) { Text("They Match") }
                }
                Button("They Don’t Match", role: .destructive) { Task { await model.confirmWords(match: false) } }
            }
            .disabled(model.isWorking)
        }
        .formStyle(.grouped)
        .navigationTitle("Compare Words")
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
        Form {
            Section {
                Label("Your identity and your place among your friends come back.", systemImage: "checkmark.circle")
                Label("Chats and history return as friends’ devices that still have them share them again.", systemImage: "arrow.triangle.2.circlepath")
                Label("Private settings, favorites and notes kept only on lost devices don’t come back. Saves in iCloud aren’t affected.", systemImage: "xmark.circle")
            } header: {
                Text("What Recovery Brings Back")
            }
            Section {
                TextField("24 Words", text: $text, axis: .vertical)
                    .lineLimit(4...8)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .disabled(model.isWorking)
                Button { Task { await model.recover(phrase: text, deviceName: DeviceName.current) } } label: {
                    ProgressLabel(isRunning: model.working == .recover) { Text("Recover") }
                }
                .disabled(text.split(whereSeparator: \.isWhitespace).count != 24 || model.isWorking)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Recover")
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
