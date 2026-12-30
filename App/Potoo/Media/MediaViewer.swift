import AVKit
import ImageIO
import PotooAppModel
import PotooBell
import SwiftUI
import BurrowCore

struct MediaViewing: Identifiable {
    let id = UUID()
    let attachments: [Attachment]
    var index: Int
}

extension View {
    func mediaViewer(item: Binding<MediaViewing?>, store: AttachmentStore) -> some View {
        #if os(macOS)
        sheet(item: item) { viewing in
            MediaViewer(viewing: viewing, store: store)
                .frame(minWidth: 640, idealWidth: 900, minHeight: 480, idealHeight: 640)
        }
        #else
        fullScreenCover(item: item) { viewing in
            MediaViewer(viewing: viewing, store: store)
        }
        #endif
    }
}

private struct MediaViewer: View {
    let viewing: MediaViewing
    let store: AttachmentStore
    @Environment(\.dismiss) private var dismiss
    @State private var position: Int?

    private var current: Int { position ?? viewing.index }
    private var shown: Attachment { viewing.attachments[min(current, viewing.attachments.count - 1)] }

    var body: some View {
        NavigationStack {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(viewing.attachments.indices, id: \.self) { index in
                        MediaPage(attachment: viewing.attachments[index], store: store, isCurrent: index == current)
                            .containerRelativeFrame([.horizontal, .vertical])
                            .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $position)
            .hoverArrows(canGoBack: current > 0, canGoForward: current < viewing.attachments.count - 1, goBack: { _ = step(-1) }, goForward: { _ = step(1) })
            .background(Theme.scrim)
            .overlay(alignment: .bottom) {
                OriginalButton(attachment: shown, store: store)
                    .padding(.bottom, 16)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .controllerFocus(isInBar: true) { dismiss() }
                }
                if viewing.attachments.count > 1 {
                    ToolbarItem(placement: .principal) {
                        Text("\(current + 1) of \(viewing.attachments.count)")
                            .font(.headline)
                            .monospacedDigit()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let url = store.bestFile(of: shown) {
                        ShareLink(item: url)
                    }
                }
            }
            .toolbarTitleDisplayMode(.inline)
            #if os(iOS)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            #endif
        }
        .onAppear { position = viewing.index }
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(1) }
        .controllerCommands(isFallback: true) { command in
            switch command {
            case .move(.left): step(-1) == .handled
            case .move(.right): step(1) == .handled
            default: false
            }
        }
        .inputLayer()
        .preferredColorScheme(.dark)
    }

    private func step(_ delta: Int) -> KeyPress.Result {
        let target = current + delta
        guard viewing.attachments.indices.contains(target) else { return .ignored }
        withAnimation { position = target }
        return .handled
    }
}

private struct OriginalButton: View {
    let attachment: Attachment
    let store: AttachmentStore

    var body: some View {
        if let original = attachment.original, let state = store.originalState(of: attachment) {
            switch state {
            case .ready:
                EmptyView()
            case .idle:
                button(Text("Load Original (\(size(of: original)))"))
            case .fetching(let fraction):
                button(fraction.map { Text("Loading Original… \($0.formatted(.percent.precision(.fractionLength(0))))") } ?? Text("Loading Original…"))
                    .monospacedDigit()
                    .disabled(true)
            case .waiting:
                button(Text("Waiting for the sender to be online"))
                    .disabled(true)
            case .failed:
                button(Text("Couldn’t Load Original. Try Again"))
            }
        }
    }

    private func button(_ title: Text) -> some View {
        Button { store.loadOriginal(attachment) } label: { title }
            .buttonStyle(.glass)
            .controllerFocus(shape: .capsule) { store.loadOriginal(attachment) }
    }

    private func size(of original: AttachmentOriginal) -> String {
        Int64(original.file.size).formatted(.byteCount(style: .file))
    }
}

private struct MediaPage: View {
    let attachment: Attachment
    let store: AttachmentStore
    let isCurrent: Bool

    var body: some View {
        Group {
            switch store.state(of: attachment) {
            case .ready(let url):
                switch MediaKind(mediaType: attachment.mediaType) {
                case .image: ZoomableImage(url: original ?? url, preview: attachment.thumbnail, maxPixel: original == nil ? 3072 : 6144)
                case .video: VideoPage(url: url, isCurrent: isCurrent)
                case .other: FilePage(attachment: attachment, url: url)
                }
            case .idle, .fetching:
                Loading(preview: attachment.thumbnail, fraction: fraction, isWaiting: false)
            case .waiting:
                Loading(preview: attachment.thumbnail, fraction: nil, isWaiting: true)
            case .failed:
                ContentUnavailableView {
                    Label("Can’t Load This", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("The person who sent it may be offline. Try again later.")
                } actions: {
                    Button("Try Again") { store.load(attachment) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .task(id: isCurrent) { if isCurrent { store.load(attachment) } }
    }

    private var original: URL? {
        if case .ready(let url) = store.originalState(of: attachment) { url } else { nil }
    }

    private var fraction: Double? {
        if case .fetching(let fraction) = store.state(of: attachment) { fraction } else { nil }
    }
}

private struct Loading: View {
    let preview: Data?
    let fraction: Double?
    var isWaiting = false

    var body: some View {
        ZStack {
            if let preview, let image = Image(previewData: preview) {
                image
                    .resizable()
                    .scaledToFit()
                    .blur(radius: 12)
                    .opacity(0.6)
            }
            VStack(spacing: 10) {
                if let fraction {
                    ProgressView(value: fraction)
                        .progressViewStyle(.circular)
                } else {
                    ProgressView()
                }
                if isWaiting {
                    Text("Waiting for the sender to be online")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isWaiting ? Text("Waiting for the sender to be online") : Text("Loading"))
    }
}

private struct ZoomableImage: View {
    let url: URL
    let preview: Data?
    let maxPixel: Int
    @State private var image: Image?
    @State private var zoom: CGFloat = 1
    @State private var settledZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var settledOffset: CGSize = .zero

    var body: some View {
        Group {
            if let image {
                image
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(zoom)
                    .offset(offset)
                    .gesture(drag)
                    .gesture(magnify)
                    .onTapGesture(count: 2) { reset(toggle: true) }
            } else {
                Loading(preview: preview, fraction: nil)
            }
        }
        .task(id: url) { if let decoded = await Image.decoded(from: url, maxPixel: maxPixel) { image = decoded } }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { zoom = max(1, settledZoom * $0.magnification) }
            .onEnded { _ in
                settledZoom = zoom
                if zoom <= 1 { reset(toggle: false) }
            }
    }

    private var drag: some Gesture {
        DragGesture()
            .onChanged { if zoom > 1 { offset = CGSize(width: settledOffset.width + $0.translation.width, height: settledOffset.height + $0.translation.height) } }
            .onEnded { _ in settledOffset = offset }
    }

    private func reset(toggle: Bool) {
        withAnimation(.smooth) {
            let zoomIn = toggle && zoom <= 1
            zoom = zoomIn ? 2.5 : 1
            settledZoom = zoom
            offset = .zero
            settledOffset = .zero
        }
    }
}

private struct VideoPage: View {
    let url: URL
    let isCurrent: Bool
    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
            } else {
                ProgressView()
            }
        }
        .task(id: url) { player = AVPlayer(url: url) }
        .onChange(of: isCurrent, initial: true) { _, current in
            if current { player?.play() } else { player?.pause() }
        }
        .onChange(of: player) { _, player in
            if isCurrent { player?.play() }
        }
        .onDisappear { player?.pause() }
    }
}

private struct FilePage: View {
    let attachment: Attachment
    let url: URL

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text(attachment.name)
                .font(.headline)
            Text(Int64(attachment.file.size), format: .byteCount(style: .file))
                .foregroundStyle(.secondary)
            ShareLink(item: url)
        }
    }
}
