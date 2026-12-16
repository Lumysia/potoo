import PotooAppModel
import PotooInterface
import SwiftUI

/// A game's album: its screenshots as a grid, each opening full size.
struct AlbumView: View {
    @State private var model: AlbumModel
    @State private var viewing: AlbumViewing?
    @State private var request: AlbumRequest?

    init(model: AlbumModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        Group {
            if !model.isLoaded {
                ProgressView()
            } else if model.items.isEmpty {
                ContentUnavailableView {
                    Label("No Screenshots", systemImage: "photo.on.rectangle")
                } description: {
                    Text("Screenshots you take while playing this game appear here.")
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 320), spacing: 8)], spacing: 8) {
                        ForEach(model.items) { item in
                            tile(item)
                        }
                    }
                    .padding()
                }
            }
        }
        .navigationTitle("Screenshots")
        .task { await model.follow() }
        .failureAlert($model.failure)
        .albumViewer($viewing, model: model)
        .albumRequests($request, model: model)
    }

    private func tile(_ item: MediaItem) -> some View {
        Button {
            viewing = AlbumViewing(item: item.id)
        } label: {
            AlbumThumbnail(item: item)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Screenshot, \(item.captured.formatted(date: .abbreviated, time: .shortened))"))
        .contextMenu { AlbumItemActions(item: item, request: $request) }
    }
}

private struct AlbumThumbnail: View {
    let item: MediaItem
    @State private var image: Image?

    var body: some View {
        Color.secondary.opacity(0.15)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let image {
                    image
                        .resizable()
                        .scaledToFill()
                } else if item.kind == .recording {
                    Image(systemName: "video")
                        .font(.title)
                        .foregroundStyle(.secondary)
                }
            }
            .clipShape(.rect(cornerRadius: 8))
            .contentShape(.rect(cornerRadius: 8))
            .task(id: item.id) {
                if item.kind == .screenshot { image = await Image.decoded(from: item.location, maxPixel: 640) }
            }
    }
}

struct AlbumViewing: Identifiable {
    let id = UUID()
    let item: MediaID
}

private extension View {
    func albumViewer(_ viewing: Binding<AlbumViewing?>, model: AlbumModel) -> some View {
        #if os(macOS)
        sheet(item: viewing) { opened in
            AlbumViewer(model: model, first: opened.item)
                .frame(minWidth: 640, idealWidth: 900, minHeight: 480, idealHeight: 640)
        }
        #else
        fullScreenCover(item: viewing) { opened in
            AlbumViewer(model: model, first: opened.item)
        }
        #endif
    }
}

private struct AlbumViewer: View {
    let model: AlbumModel
    let first: MediaID
    @Environment(\.dismiss) private var dismiss
    @State private var position: MediaID?
    @State private var request: AlbumRequest?

    private var current: MediaItem? {
        model.items.first { $0.id == (position ?? first) } ?? model.items.first
    }

    var body: some View {
        NavigationStack {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(model.items) { item in
                        Group {
                            switch item.kind {
                            case .screenshot: ZoomableImage(url: item.location)
                            case .recording: VideoPage(url: item.location, isCurrent: item.id == current?.id)
                            }
                        }
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $position)
            .background(.black)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                if let current {
                    ToolbarItem(placement: .principal) {
                        Text(current.captured, format: .dateTime.month().day().hour().minute())
                            .font(.headline)
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Menu("Actions", systemImage: "ellipsis.circle") { AlbumItemActions(item: current, request: $request) }
                    }
                }
            }
            .toolbarTitleDisplayMode(.inline)
            #if os(iOS)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            #endif
        }
        .albumRequests($request, model: model)
        .onAppear { position = first }
        .onChange(of: model.items.isEmpty) { _, isEmpty in
            if isEmpty { dismiss() }
        }
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(1) }
        .preferredColorScheme(.dark)
    }

    private func step(_ delta: Int) -> KeyPress.Result {
        guard let current, let index = model.items.firstIndex(of: current), model.items.indices.contains(index + delta) else { return .ignored }
        withAnimation { position = model.items[index + delta].id }
        return .handled
    }
}
