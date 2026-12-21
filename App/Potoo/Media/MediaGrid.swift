import PotooAppModel
import ImageIO
import SwiftUI
import BurrowCore

struct MediaGrid: View {
    let attachments: [Attachment]
    let store: AttachmentStore
    var compact = false
    var fillsColumn = false
    var showsWhole = false
    let open: (Int) -> Void

    private static let tallest: CGFloat = 560

    private var columns: Int {
        switch attachments.count {
        case 1: 1
        case 2, 4: 2
        default: 3
        }
    }

    private var spacing: CGFloat { compact ? 3 : 4 }

    var body: some View {
        if attachments.count == 1 {
            single
        } else {
            Grid(horizontalSpacing: spacing, verticalSpacing: spacing) {
                ForEach(rows, id: \.first) { row in
                    GridRow {
                        ForEach(row, id: \.self) { index in tile(index).aspectRatio(1, contentMode: .fit) }
                        ForEach(row.count..<columns, id: \.self) { _ in Color.clear.aspectRatio(1, contentMode: .fit) }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: cornerRadius))
            .frame(maxWidth: compact ? 200 : (fillsColumn ? .infinity : 300), alignment: .leading)
        }
    }

    private var cornerRadius: CGFloat { compact ? 8 : 12 }

    @ViewBuilder
    private var single: some View {
        if showsWhole {
            tile(0)
                .aspectRatio(attachments[0].previewAspect, contentMode: .fit)
                .clipShape(.rect(cornerRadius: cornerRadius))
                .frame(maxWidth: .infinity, maxHeight: Self.tallest, alignment: .leading)
        } else {
            tile(0)
                .aspectRatio(compact ? 1 : 4 / 3, contentMode: .fit)
                .clipShape(.rect(cornerRadius: cornerRadius))
                .frame(maxWidth: compact ? 96 : (fillsColumn ? .infinity : 280), alignment: .leading)
        }
    }

    private var rows: [[Int]] {
        stride(from: 0, to: attachments.count, by: columns).map { Array($0..<min($0 + columns, attachments.count)) }
    }

    private func tile(_ index: Int) -> some View {
        let attachment = attachments[index]
        return Button {
            open(index)
        } label: {
            MediaTile(attachment: attachment, store: store)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(MediaKind(mediaType: attachment.mediaType).label(index: index + 1, of: attachments.count))
    }
}

private extension Attachment {
    var previewAspect: CGFloat {
        guard
            let thumbnail,
            let source = CGImageSourceCreateWithData(thumbnail as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Double,
            let height = properties[kCGImagePropertyPixelHeight] as? Double,
            width > 0, height > 0
        else { return 4 / 3 }
        return min(max(width / height, 0.5), 2.4)
    }
}

/// One photo or video of a message or a moment. Until a photo's own file is on this device the
/// tile has only the small picture that travels with the message; drawn at the tile's size that
/// would be a mosaic, so it is shown blurred with a sign that the photo is on its way, the way
/// the viewer does.
struct MediaTile: View {
    let attachment: Attachment
    let store: AttachmentStore
    @State private var full: Image?

    private var isImage: Bool { MediaKind(mediaType: attachment.mediaType) == .image }
    private var readyFile: URL? {
        if isImage, case .ready(let url) = store.state(of: attachment) { url } else { nil }
    }

    var body: some View {
        Color.clear
            .overlay {
                if let full {
                    full
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let preview = attachment.thumbnail, let image = Image(previewData: preview) {
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .blur(radius: isImage ? 14 : 4, opaque: true)
                        .overlay {
                            if isImage {
                                arrival
                                    .frame(width: 22, height: 22)
                                    .padding(8)
                                    .background(Theme.scrim.opacity(0.35), in: .circle)
                            }
                        }
                } else {
                    Rectangle().fill(.fill.tertiary)
                        .overlay { Image(systemName: MediaKind(mediaType: attachment.mediaType).symbol).foregroundStyle(.secondary) }
                }
            }
            .overlay {
                if MediaKind(mediaType: attachment.mediaType) == .video {
                    Image(systemName: "play.circle.fill")
                        .font(.title)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Theme.onFill, Theme.scrim.opacity(0.5))
                        .shadow(radius: 2)
                }
            }
            .clipped()
            .contentShape(.rect)
            .task(id: readyFile) {
                if isImage, readyFile == nil { store.load(attachment) }
                if let readyFile { full = await Image.decoded(from: readyFile, maxPixel: 1200) }
            }
    }
}

private extension MediaTile {
    /// How the photo's file is coming along: fetching, or waiting for the device that has it.
    @ViewBuilder
    var arrival: some View {
        switch store.state(of: attachment) {
        case .fetching(let fraction?):
            ProgressView(value: fraction)
                .progressViewStyle(.circular)
                .tint(Theme.onFill)
                .accessibilityLabel(Text("Loading"))
        case .waiting:
            Image(systemName: "icloud.slash")
                .foregroundStyle(Theme.onFill)
                .accessibilityLabel(Text("Waiting for the sender to be online"))
        case .failed:
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Theme.onFill)
                .accessibilityLabel(Text("Couldn’t Load"))
        case .idle, .fetching, .ready:
            ProgressView()
                .controlSize(.small)
                .tint(Theme.onFill)
                .accessibilityLabel(Text("Loading"))
        }
    }
}

extension MediaKind {
    var symbol: String {
        switch self {
        case .image: "photo"
        case .video: "video"
        case .other: "doc"
        }
    }

    func label(index: Int, of count: Int) -> Text {
        switch self {
        case .image: Text("Photo \(index) of \(count)")
        case .video: Text("Video \(index) of \(count)")
        case .other: Text("File \(index) of \(count)")
        }
    }
}

extension Image {
    init?(previewData data: Data) {
        #if canImport(UIKit)
        guard let image = UIImage(data: data) else { return nil }
        self.init(uiImage: image)
        #else
        guard let image = NSImage(data: data) else { return nil }
        self.init(nsImage: image)
        #endif
    }
}

extension Image {
    static func decoded(from url: URL, maxPixel: Int) async -> Image? {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return Image(decorative: image, scale: 1)
        }.value
    }
}
