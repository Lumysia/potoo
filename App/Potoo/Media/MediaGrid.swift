import PotooAppModel
import SwiftUI
import BurrowCore

struct MediaGrid: View {
    let attachments: [Attachment]
    var compact = false
    let open: (Int) -> Void

    private var columns: Int {
        switch attachments.count {
        case 1: 1
        case 2, 4: 2
        default: 3
        }
    }

    private var spacing: CGFloat { compact ? 3 : 4 }

    var body: some View {
        Group {
            if attachments.count == 1 {
                tile(0)
                    .aspectRatio(compact ? 1 : 4 / 3, contentMode: .fit)
                    .frame(maxWidth: compact ? 96 : 280, alignment: .leading)
            } else {
                Grid(horizontalSpacing: spacing, verticalSpacing: spacing) {
                    ForEach(rows, id: \.first) { row in
                        GridRow {
                            ForEach(row, id: \.self) { index in tile(index).aspectRatio(1, contentMode: .fit) }
                            ForEach(row.count..<columns, id: \.self) { _ in Color.clear.aspectRatio(1, contentMode: .fit) }
                        }
                    }
                }
                .frame(maxWidth: compact ? 200 : 300, alignment: .leading)
            }
        }
        .clipShape(.rect(cornerRadius: compact ? 8 : 12))
    }

    private var rows: [[Int]] {
        stride(from: 0, to: attachments.count, by: columns).map { Array($0..<min($0 + columns, attachments.count)) }
    }

    private func tile(_ index: Int) -> some View {
        let attachment = attachments[index]
        return Button {
            open(index)
        } label: {
            MediaTile(attachment: attachment)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(MediaKind(mediaType: attachment.mediaType).label(index: index + 1, of: attachments.count))
    }
}

struct MediaTile: View {
    let attachment: Attachment

    var body: some View {
        Color.clear
            .overlay {
                if let preview = attachment.thumbnail, let image = Image(previewData: preview) {
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                        .foregroundStyle(.white, .black.opacity(0.5))
                        .shadow(radius: 2)
                }
            }
            .clipped()
            .contentShape(.rect)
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
