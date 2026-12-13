import PotooAppModel
import PotooInterface
import SwiftUI

struct WorkshopView: View {
    @State private var model: WorkshopModel
    @State private var confirmingCode: WorkshopItem?

    init(model: WorkshopModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        List {
            ForEach(model.items, id: \.entry.id) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.entry.name.resolved(for: Locale.preferredLanguages))
                        .font(.headline)
                    let summary = item.entry.summary.resolved(for: Locale.preferredLanguages)
                    if !summary.isEmpty {
                        Text(summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if let problem = item.problem {
                        Text(problem.message)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    controls(item)
                }
                .padding(.vertical, 4)
            }
        }
        .overlay {
            if model.items.isEmpty {
                ContentUnavailableView("Nothing in the Workshop", systemImage: "puzzlepiece.extension", description: Text("Mods your friends share for this game appear here."))
            }
        }
        .navigationTitle("Workshop")
        .task { await model.follow() }
        .failureAlert($model.failure)
        .confirmationDialog(
            "Prepare the Game Again with This Mod?",
            isPresented: Binding(get: { confirmingCode != nil }, set: { if !$0 { confirmingCode = nil } }),
            titleVisibility: .visible,
            presenting: confirmingCode
        ) { item in
            Button("Send to Build Host and Prepare") { Task { await model.setEnabled(true, item) } }
        } message: { _ in
            Text("This mod changes the game’s code, so its files go to your build host and the game is prepared again. Only use mods from people you trust.")
        }
    }

    @ViewBuilder
    private func controls(_ item: WorkshopItem) -> some View {
        HStack {
            if item.subscribed {
                Toggle(isOn: Binding(get: { model.isEnabled(item) }, set: { isOn in
                    if isOn, model.needsRebuild(item) {
                        confirmingCode = item
                    } else {
                        Task { await model.setEnabled(isOn, item) }
                    }
                })) {
                    if model.needsRebuild(item) {
                        Text("Use in This Game (Prepares It Again)")
                    } else {
                        Text("Use from Next Launch")
                    }
                }
                .disabled(!item.ready)
            } else {
                Button("Subscribe") { Task { await model.subscribe(item) } }
                    .buttonStyle(.bordered)
            }
        }
        .contextMenu {
            if item.subscribed {
                Button("Unsubscribe", systemImage: "minus.circle", role: .destructive) { Task { await model.unsubscribe(item) } }
            }
        }
    }
}
