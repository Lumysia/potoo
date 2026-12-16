import PotooAppModel
import PotooInterface
import SwiftUI

/// What the player asked to do with one album item.
enum AlbumRequest {
    case post(MediaItem)
    case share(MediaItem)
    case delete(MediaItem)
}

/// The actions on one album item, for a context menu or a toolbar menu. The view that shows
/// them answers the request with `albumRequests`.
struct AlbumItemActions: View {
    let item: MediaItem
    @Binding var request: AlbumRequest?
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.identity.burrow != nil {
            Button("Post to Moments", systemImage: "sparkles") { request = .post(item) }
        }
        #if os(macOS)
        ShareLink(item: item.location)
        Button("Show in Finder", systemImage: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting([item.location])
        }
        #else
        Button("Share", systemImage: "square.and.arrow.up") { request = .share(item) }
        #endif
        Button("Delete", systemImage: "trash", role: .destructive) { request = .delete(item) }
    }
}

extension View {
    func albumRequests(_ request: Binding<AlbumRequest?>, model: AlbumModel) -> some View {
        modifier(AlbumRequests(request: request, model: model))
    }
}

private struct AlbumRequests: ViewModifier {
    @Binding var request: AlbumRequest?
    let model: AlbumModel
    @Environment(AppModel.self) private var app

    private var posting: Binding<MediaItem?> {
        Binding(get: { if case .post(let item) = request { item } else { nil } }, set: { if $0 == nil { request = nil } })
    }

    private var sharing: Binding<MediaItem?> {
        Binding(get: { if case .share(let item) = request { item } else { nil } }, set: { if $0 == nil { request = nil } })
    }

    private var deleting: MediaItem? {
        if case .delete(let item) = request { item } else { nil }
    }

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Delete This Screenshot?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { request = nil } }), titleVisibility: .visible, presenting: deleting) { item in
                AsyncButton("Delete", role: .destructive) { await model.remove(item) }
            } message: { _ in
                Text("It’s removed from this device.")
            }
            .sheet(item: posting) { item in
                if let burrow = app.identity.burrow {
                    MomentComposer(model: app.moments(on: burrow), mode: .post, attaching: [item.location])
                }
            }
            #if os(iOS)
            .sheet(item: sharing) { item in
                ActivitySheet(url: item.location)
                    .presentationDetents([.medium, .large])
            }
            #endif
    }
}

#if os(iOS)
/// The system's share sheet without Save Image: that action needs a photo library usage string,
/// and the app declares none because the engine would then send every screenshot to Photos
/// instead of the album.
private struct ActivitySheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.excludedActivityTypes = [.saveToCameraRoll]
        return sheet
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}
#endif
