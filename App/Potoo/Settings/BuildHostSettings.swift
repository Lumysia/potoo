#if os(macOS)
import PotooAppModel
import ServiceManagement
import SwiftUI

struct BuildHostSettings: View {
    @State private var model: ThisMacHostModel
    @State private var choosing = false

    init(model: ThisMacHostModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            Section {
                Toggle("Use This Mac to Build Games", isOn: Binding(get: { model.isOn }, set: { on in
                    if on { choosing = true } else { Task { await model.turnOff() } }
                }))
                switch model.state {
                case .off:
                    EmptyView()
                case .on(let folder, let name):
                    LabeledContent("Host Folder") { Text(verbatim: folder.path) }
                    LabeledContent("Name") {
                        if let name { Text(verbatim: name) } else { Text("Starting…") }
                    }
                    Button("Choose Another Folder…") { choosing = true }
                case .needsApproval(let folder):
                    LabeledContent("Host Folder") { Text(verbatim: folder.path) }
                    Text("Allow Potoo in System Settings › General › Login Items & Extensions so it can build in the background.")
                    Button("Open System Settings") { SMAppService.openSystemSettingsLoginItems() }
                }
            } footer: {
                Text("Keeps building while Potoo is closed.")
            }
            if case .on = model.state {
                Section {
                    Toggle("Make Pipeline Archives", isOn: Binding(get: { model.makesPipelineArchives }, set: { on in
                        Task { await model.setMakesPipelineArchives(on) }
                    }))
                } footer: {
                    Text("Compiling takes a long time for big games. With it off, each device builds its own pipelines the first time it plays.")
                }
            }
        }
        .navigationTitle("Build Host")
        .task { await model.reload() }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            if case .success(let folder) = result { Task { await model.turnOn(folder: folder) } }
        }
        .failureAlert($model.failure)
    }
}
#endif
