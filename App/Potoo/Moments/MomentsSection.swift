import PotooAppModel
import SwiftUI
import BurrowCore

struct MomentsSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationStack {
            Group {
                if let burrow = app.identity.burrow {
                    MomentsView(model: app.moments(on: burrow))
                } else {
                    ContentUnavailableView {
                        Label("No Moments Yet", systemImage: "text.bubble")
                    } description: {
                        Text("Moments need an online identity.")
                    } actions: {
                        Button("Set Up Online Identity") { app.identity.begin(resuming: .section(.moments)) }
                            .buttonStyle(.borderedProminent)
                    }
                    .navigationTitle("Moments")
                    .meButton()
                }
            }
        }
    }
}

private struct MomentsView: View {
    @State private var model: MomentsModel
    @State private var composing: MomentComposer.Mode?
    @State private var viewing: MediaViewing?
    @State private var deleting: Moment?
    @State private var opened: Moment.ID?
    @Environment(\.sheetOrigins) private var origins

    /// A moment's column is no wider than this, centred, so its text and photos stay a
    /// comfortable size in a Mac window, on an iPad and on an opened iPhone Duo.
    private static let readableWidth: CGFloat = 640

    init(model: MomentsModel) {
        _model = State(initialValue: model)
    }

    private var feed: MomentFeed { model.burrow.moments.feed }

    var body: some View {
        let shown = model.shown
        List {
            ForEach(shown) { moment in
                MomentCard(moment: moment, model: model, open: { opened = moment.id }, compose: { composing = $0 }, view: { viewing = $0 }, delete: { deleting = $0 })
                    .frame(maxWidth: Self.readableWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden, edges: moment.id == shown.last?.id ? .all : .top)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if model.isMine(moment.author) {
                            Button("Delete Moment", systemImage: "trash") { deleting = moment }
                                .tint(.red)
                        }
                    }
            }
            if feed.hasOlder {
                Group {
                    if model.loadingFailed {
                        AsyncButton("Try Again") { await model.loadOlder() }
                    } else {
                        ProgressView()
                            .task(id: model.page) { await model.loadOlder() }
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        #if os(macOS)
        .contentMargins(.horizontal, 16, for: .scrollContent)
        #else
        .toolbar(opened == nil ? .visible : .hidden, for: .tabBar)
        #endif
        .overlay {
            if !feed.hasOlder, shown.isEmpty, !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ContentUnavailableView.search(text: model.searchText)
            } else if !feed.hasOlder, shown.isEmpty {
                ContentUnavailableView("No Moments Yet", systemImage: "text.bubble", description: Text("What you and your friends post appears here."))
            }
        }
        .navigationTitle("Moments")
        .sectionSearch(text: $model.searchText)
        .toolbarWithMeButton {
            ToolbarItem {
                Button {
                    composing = .post
                } label: {
                    Label("New Moment", systemImage: "square.and.pencil")
                }
            }
            .sheetOrigin(.newMoment, in: origins)
        }
        .sheet(item: $composing) { mode in
            MomentComposer(model: model, mode: mode)
                .sheetSize()
                .growsFrom(mode.origin, in: origins)
        }
        .mediaViewer(item: $viewing, store: model.media)
        .momentDeletion($deleting, by: model)
        .navigationDestination(item: $opened) { MomentPage(id: $0, model: model) }
        .failureAlert(model.failure, covered: composing != nil || opened != nil) { model.failure = nil }
    }
}

private extension MomentComposer.Mode {
    /// A new moment starts at the toolbar's button; a comment or reply starts in the feed.
    var origin: SheetOrigin? {
        if case .post = self { .newMoment } else { nil }
    }
}
