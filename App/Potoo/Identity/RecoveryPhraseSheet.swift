import PotooAppModel
import SwiftUI

struct RecoveryPhraseButton: View {
    let model: RecoveryPhraseModel

    var body: some View {
        AsyncButton("Recovery Phrase") { await model.show(for: Self.purpose) }
            .controllerFocus()
    }

    private static var purpose: String {
        #if os(macOS)
        String(localized: "show your recovery phrase", comment: "Completes the Mac's “Potoo is trying to …” when it asks for Touch ID or the password.")
        #else
        String(localized: "Show your recovery phrase.", comment: "Shown under the system's Touch ID or passcode prompt.")
        #endif
    }
}

struct RecoveryWords: View {
    let words: [String]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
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
    }
}

private struct RecoveryPhraseSheet: View {
    let model: RecoveryPhraseModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            SettingsForm {
                if let words = model.words {
                    Section {
                        RecoveryWords(words: words)
                    } footer: {
                        Text("Anyone with these words can take over your identity. Keep them offline.")
                    }
                }
            }
            .navigationTitle("Recovery Phrase")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: model.hide)
                        .defaultButton(model.hide)
                        .controllerFocus(isInBar: true, action: model.hide)
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model.hide() }
        }
        .onDisappear(perform: model.hide)
    }
}

extension View {
    func recoveryPhrase(_ model: RecoveryPhraseModel) -> some View {
        presentsSheet(isPresented: Binding(get: { model.words != nil }, set: { if !$0 { model.hide() } })) {
            RecoveryPhraseSheet(model: model)
                .sheetSize()
        }
        .failureAlert(Binding(get: { model.failure }, set: { model.failure = $0 }))
        .onDisappear(perform: model.stopAsking)
    }
}
