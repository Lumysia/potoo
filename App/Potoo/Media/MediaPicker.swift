import PhotosUI
import PotooAppModel
import SwiftUI

@MainActor
@Observable
final class MediaPicker {
    var selection: MediaSelection
    var picked: [PhotosPickerItem] = []
    private(set) var isImporting = false
    private(set) var problems: [MediaProblem] = []

    init(limit: Int) {
        selection = MediaSelection(limit: limit)
    }

    func importPicked() async {
        guard !picked.isEmpty else { return }
        isImporting = true
        let drafts = await MediaImport.drafts(from: picked)
        problems = selection.add(drafts)
        MediaImport.discard(drafts.filter { draft in !selection.items.contains { $0.id == draft.id } })
        picked = []
        isImporting = false
    }

    func attach(_ files: [URL]) async {
        guard !files.isEmpty else { return }
        isImporting = true
        let drafts = await MediaImport.drafts(copying: files)
        problems = selection.add(drafts)
        MediaImport.discard(drafts.filter { draft in !selection.items.contains { $0.id == draft.id } })
        isImporting = false
    }

    func remove(_ item: MediaDraft) {
        selection.remove(item.id)
        MediaImport.discard([item])
    }

    func discard() {
        MediaImport.discard(selection.items)
        selection.removeAll()
    }

    func finish() {
        selection.removeAll()
        problems = []
    }
}

struct MediaPickerButton<Label: View>: View {
    @Bindable var picker: MediaPicker
    @ViewBuilder let label: Label

    var body: some View {
        PhotosPicker(selection: $picker.picked, maxSelectionCount: max(1, picker.selection.remaining), matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
            label
        }
        .disabled(picker.selection.remaining == 0 || picker.isImporting)
        .onChange(of: picker.picked) { _, items in
            if !items.isEmpty { Task { await picker.importPicked() } }
        }
    }
}

struct PickedMediaStrip: View {
    let picker: MediaPicker
    var size: CGFloat = 72

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(picker.selection.items) { item in
                    PickedThumbnail(item: item, size: size) { picker.remove(item) }
                }
            }
        }
        .scrollIndicators(.hidden)
    }
}

private struct PickedThumbnail: View {
    let item: MediaDraft
    let size: CGFloat
    let remove: () -> Void

    var body: some View {
        Color.clear
            .frame(width: size, height: size)
            .overlay {
                if let image = Image(previewData: item.preview) {
                    image.resizable().scaledToFill()
                } else {
                    Rectangle().fill(.fill.tertiary)
                        .overlay { Image(systemName: item.kind.symbol).foregroundStyle(.secondary) }
                }
            }
            .overlay {
                if item.kind == .video {
                    Image(systemName: "play.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.5))
                }
            }
            .clipShape(.rect(cornerRadius: 8))
            .overlay(alignment: .topTrailing) {
                Button(action: remove) {
                    Label("Remove", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                }
                .buttonStyle(.borderless)
                .padding(3)
            }
            .accessibilityElement(children: .contain)
    }
}

extension MediaProblem {
    var message: LocalizedStringResource {
        switch self {
        case .tooMany(let limit): "Only \(limit) can be added."
        case .tooBig(let name, let limit): "\(name) is bigger than \(limit.formatted(.byteCount(style: .file)))."
        }
    }
}
