#if os(iOS)
import PotooAppModel
import PotooInterface
import SwiftUI
import UniformTypeIdentifiers

struct InGameOverlayView: View {
    @Bindable var overlay: InGameOverlayModel
    let play: PlayModel
    @State private var isConfirmingQuit = false
    @State private var isPickingAmiibo = false

    var body: some View {
        ZStack(alignment: .leading) {
            Color.clear
                .contentShape(.rect)
                .ignoresSafeArea()
                .onTapGesture { resume() }
                .accessibilityHidden(true)
            NavigationStack {
                menu
                    .containerBackground(.clear, for: .navigation)
                    .navigationDestination(for: Page.self) { destination in
                        page(destination)
                            .containerBackground(.clear, for: .navigation)
                    }
            }
            .scrollContentBackground(.hidden)
            .frame(maxWidth: 420)
            .glassEffect(.regular, in: .rect(cornerRadius: 28))
            .padding()
        }
        .busyScope()
        .failureAlert($overlay.failure)
    }

    private enum Page: Hashable {
        case room(RoomID)
        case adjustments
    }

    private var menu: some View {
        SettingsForm {
            Section {
                if let room = overlay.session.room {
                    NavigationLink(value: Page.room(room)) {
                        Label("Room", systemImage: "person.2")
                    }
                }
                if overlay.adjustments != nil {
                    NavigationLink(value: Page.adjustments) {
                        Label("Adjustments", systemImage: "slider.horizontal.3")
                    }
                }
                if overlay.offersAmiibo {
                    Button("Scan Amiibo…", systemImage: "dot.radiowaves.left.and.right") { isPickingAmiibo = true }
                }
                if overlay.offersScreenshot {
                    AsyncButton("Take Screenshot", systemImage: "camera") { await play.takeScreenshot() }
                }
                Button("Quit Game", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { isConfirmingQuit = true }
            }
            Section {
                Button(action: resume) {
                    Label("Resume", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(overlay.gameName)
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $isPickingAmiibo, allowedContentTypes: [UTType(filenameExtension: "bin") ?? .data]) { result in
            guard case .success(let file) = result else { return }
            Task {
                let opened = file.startAccessingSecurityScopedResource()
                await play.scanAmiibo(file)
                if opened { file.stopAccessingSecurityScopedResource() }
            }
        }
        .confirmationDialog(Text("Quit \(overlay.gameName)?"), isPresented: $isConfirmingQuit, titleVisibility: .visible) {
            AsyncButton("Quit Game", role: .destructive) { await overlay.quit() }
        } message: {
            Text("Anything not saved in the game is lost.")
        }
    }

    @ViewBuilder
    private func page(_ page: Page) -> some View {
        switch page {
        case .room(let id):
            RoomView(model: play.room(id), play: play, inGame: true)
        case .adjustments:
            if let adjustments = overlay.adjustments {
                SettingsView(model: adjustments)
                    .navigationTitle("Adjustments")
            }
        }
    }

    private func resume() {
        Task { await play.closeOverlay() }
    }
}
#endif
