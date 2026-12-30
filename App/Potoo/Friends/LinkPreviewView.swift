import BurrowCore
import LinkPresentation
import SwiftUI

@MainActor
final class LinkPreviewCache {
    static let shared = LinkPreviewCache()

    private var metadata: [URL: LPLinkMetadata] = [:]
    private var loading: [URL: Task<Void, Never>] = [:]

    func load(_ url: URL, on burrow: Burrow) async -> LPLinkMetadata? {
        if let known = metadata[url] { return known }
        guard await !burrow.network.settings().options.relayOnly else { return nil }
        let task = loading[url] ?? Task {
            let provider = LPMetadataProvider()
            provider.timeout = 8
            metadata[url] = try? await provider.startFetchingMetadata(for: url)
            loading[url] = nil
        }
        loading[url] = task
        await task.value
        return metadata[url]
    }
}

struct LinkPreviewView<Fallback: View>: View {
    let url: URL
    let burrow: Burrow
    @ViewBuilder let fallback: () -> Fallback
    @State private var metadata: LPLinkMetadata?

    var body: some View {
        Group {
            if let metadata {
                LinkCard(metadata: metadata)
                    .frame(maxWidth: 280)
            } else {
                fallback()
            }
        }
        .task(id: url) { metadata = await LinkPreviewCache.shared.load(url, on: burrow) }
    }
}

#if canImport(UIKit)
private struct LinkCard: UIViewRepresentable {
    let metadata: LPLinkMetadata

    func makeUIView(context: Context) -> LPLinkView { LPLinkView(metadata: metadata) }

    func updateUIView(_ view: LPLinkView, context: Context) { view.metadata = metadata }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: LPLinkView, context: Context) -> CGSize? {
        view.sizeThatFits(CGSize(width: min(proposal.width ?? 280, 280), height: .greatestFiniteMagnitude))
    }
}
#else
private struct LinkCard: NSViewRepresentable {
    let metadata: LPLinkMetadata

    func makeNSView(context: Context) -> LPLinkView { LPLinkView(metadata: metadata) }

    func updateNSView(_ view: LPLinkView, context: Context) { view.metadata = metadata }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: LPLinkView, context: Context) -> CGSize? {
        CGSize(width: min(proposal.width ?? 280, 280), height: view.fittingSize.height)
    }
}
#endif
