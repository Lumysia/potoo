import LinkPresentation
import SwiftUI

/// Link metadata fetched once per address while the app runs; a failed address isn't tried again.
@MainActor
final class LinkPreviewCache {
    static let shared = LinkPreviewCache()

    private var metadata: [URL: LPLinkMetadata] = [:]
    private var failed: Set<URL> = []
    private var loading: Set<URL> = []

    func load(_ url: URL) async -> LPLinkMetadata? {
        if let known = metadata[url] { return known }
        if failed.contains(url) { return nil }
        if loading.contains(url) {
            while loading.contains(url) { try? await Task.sleep(for: .milliseconds(200)) }
            return metadata[url]
        }
        loading.insert(url)
        defer { loading.remove(url) }
        let provider = LPMetadataProvider()
        provider.timeout = 8
        guard let result = try? await provider.startFetchingMetadata(for: url) else {
            failed.insert(url)
            return nil
        }
        metadata[url] = result
        return result
    }
}

/// The system's link card for an address once its metadata is in, `fallback` until then and when
/// there is none.
struct LinkPreviewView<Fallback: View>: View {
    let url: URL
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
        .task(id: url) { metadata = await LinkPreviewCache.shared.load(url) }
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
