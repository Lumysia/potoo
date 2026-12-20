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
    @Environment(AppModel.self) private var app
    @Environment(\.sheetOrigins) private var origins

    init(model: MomentsModel) {
        _model = State(initialValue: model)
    }

    private var feed: MomentFeed { model.burrow.moments.feed }

    var body: some View {
        @Bindable var app = app
        let shown = model.shown
        return List {
            ForEach(shown) { moment in
                MomentCard(moment: moment, model: model, open: { opened = moment.id }, compose: { composing = $0 }, view: { viewing = $0 }, delete: { deleting = $0 })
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
        .readingColumn()
        #if os(iOS)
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
                    app.isComposingMoment = true
                } label: {
                    Label("New Moment", systemImage: "square.and.pencil")
                }
            }
            .sheetOrigin(.newMoment, in: origins)
        }
        .sheet(isPresented: $app.isComposingMoment) {
            MomentComposer(model: model, mode: .post)
                .sheetSize()
                .growsFrom(.newMoment, in: origins)
        }
        .sheet(item: $composing) { mode in
            MomentComposer(model: model, mode: mode)
                .sheetSize()
        }
        .mediaViewer(item: $viewing, store: model.media)
        .momentDeletion($deleting, by: model)
        .navigationDestination(item: $opened) { MomentPage(id: $0, model: model) }
        .failureAlert(model.failure, covered: composing != nil || opened != nil || app.isComposingMoment) { model.failure = nil }
    }
}
