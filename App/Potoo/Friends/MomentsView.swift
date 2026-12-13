import PotooAppModel
import SwiftUI
import BurrowCore

struct MomentsSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationStack {
            if let burrow = app.identity.burrow {
                MomentsView(model: app.moments(on: burrow))
            } else {
                ContentUnavailableView {
                    Label("No Moments Yet", systemImage: "text.bubble")
                } description: {
                    Text("Moments are posts you share with friends. They need an online identity.")
                } actions: {
                    if app.identity.isAvailable {
                        Button("Set Up Online Identity") { app.identity.begin(resuming: .section(.moments)) }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Text("Online play with friends arrives in a later version of Potoo.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("Moments")
            }
        }
    }
}

private struct MomentsView: View {
    @State private var model: MomentsModel
    @State private var isPosting = false

    init(model: MomentsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        List {
            ForEach(model.moments) { moment in
                MomentRow(moment: moment, model: model)
            }
            if model.burrow.moments.feed.hasOlder, !model.moments.isEmpty {
                Button("Show Earlier Moments") { Task { await model.loadOlder() } }
                    .frame(maxWidth: .infinity)
            }
        }
        .overlay {
            if model.moments.isEmpty {
                ContentUnavailableView("No Moments Yet", systemImage: "text.bubble", description: Text("What you and your friends post appears here."))
            }
        }
        .navigationTitle("Moments")
        .toolbar {
            ToolbarItem {
                Button {
                    isPosting = true
                } label: {
                    Label("New Moment", systemImage: "square.and.pencil")
                }
            }
        }
        .sheet(isPresented: $isPosting) { NewMomentView(model: model) }
        .alert("Couldn’t Finish", isPresented: Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })) {
            Button("OK") {}
        } message: {
            Text("Check your connection and try again.")
        }
    }
}

private struct MomentRow: View {
    let moment: Moment
    let model: MomentsModel
    @State private var comment = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.name(of: moment).text)
                    .font(.headline)
                Spacer()
                Text(moment.postedAt, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(moment.text)
            HStack {
                Button {
                    Task { await model.toggleLike(moment) }
                } label: {
                    Label {
                        Text(moment.likes.count, format: .number)
                    } icon: {
                        Image(systemName: model.isLiked(moment) ? "heart.fill" : "heart")
                    }
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(model.isLiked(moment) ? Text("Unlike") : Text("Like"))
                Spacer()
            }
            ForEach(moment.comments) { comment in
                Text("\(model.burrow.friends.directory.name(of: comment.author).text): \(comment.text)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            TextField("Add a Comment", text: $comment)
                .font(.subheadline)
                .onSubmit {
                    let text = comment
                    comment = ""
                    Task { await model.comment(text, on: moment) }
                }
        }
        .padding(.vertical, 4)
    }
}

private struct NewMomentView: View {
    let model: MomentsModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What’s Happening?", text: $text, axis: .vertical)
                        .lineLimit(4...12)
                } footer: {
                    Text("All your friends see this for 30 days. Likes and comments, and who left them, are visible to everyone who can see the post.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("New Moment")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Post") { Task { if await model.post(text) { dismiss() } } }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

extension PersonName {
    var text: String {
        switch self {
        case .me: String(localized: "You")
        case .friend(let name), .known(let name): name
        case .stranger(let shortCode): shortCode
        }
    }
}
