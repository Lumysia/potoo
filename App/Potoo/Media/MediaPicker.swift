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
        let items = picked
        await add { await MediaImport.drafts(from: items) }
        picked = []
    }

    /// Adds files chosen in the system's file browser, of any kind.
    func importFiles(_ files: [URL]) async {
        await add { await MediaImport.drafts(fromFiles: files) }
    }

    private func add(_ pick: () async -> PickedMedia) async {
        isImporting = true
        let picked = await pick()
        take(picked.drafts)
        if picked.unreadable > 0 { problems.append(.unreadable(count: picked.unreadable)) }
        isImporting = false
    }

    /// Brings back what couldn't be sent, before anything picked since.
    func putBack(_ unsent: MediaSelection) {
        let later = selection.items
        selection = unsent
        take(later)
    }

    private func take(_ drafts: [MediaDraft]) {
        problems = selection.add(drafts)
        MediaImport.discard(drafts.filter { draft in !selection.items.contains { $0.id == draft.id } })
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
    let picker: MediaPicker
    @ViewBuilder let label: Label
    @State private var isPicking = false

    var body: some View {
        Button { isPicking = true } label: { label }
            .disabled(!picker.canAdd)
            .picksMedia(into: picker, isPresented: $isPicking)
    }
}

extension MediaPicker {
    var canAdd: Bool { selection.remaining > 0 && !isImporting }
}

extension View {
    /// The system's photo picker for photos and videos, shown while `isPresented` is true;
    /// what is picked goes into `picker`.
    func picksMedia(into picker: MediaPicker, isPresented: Binding<Bool>) -> some View {
        modifier(PicksMedia(picker: picker, isPresented: isPresented))
    }

    /// The system's file browser for files of any kind, shown while `isPresented` is true; what
    /// is chosen goes into `picker`.
    func picksFiles(into picker: MediaPicker, isPresented: Binding<Bool>) -> some View {
        fileImporter(isPresented: isPresented, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let files) = result, !files.isEmpty else { return }
            Task { await picker.importFiles(files) }
        }
    }
}

private struct PicksMedia: ViewModifier {
    @Bindable var picker: MediaPicker
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $isPresented, selection: $picker.picked, maxSelectionCount: max(1, picker.selection.remaining), matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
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
                        .foregroundStyle(Theme.onFill, Theme.scrim.opacity(0.5))
                }
            }
            .clipShape(.rect(cornerRadius: 8))
            .overlay(alignment: .topTrailing) {
                Button(action: remove) {
                    Label("Remove", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Theme.onFill, Theme.scrim.opacity(0.6))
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
        case .unreadable(let count): "\(count) items couldn’t be read."
        case .tooMany(let limit): "Only \(limit) can be added."
        case .tooBig(let name, let limit): "\(name) is bigger than \(limit.formatted(.byteCount(style: .file)))."
        }
    }
}
