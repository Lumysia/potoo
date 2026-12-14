import PotooAppModel
import PotooInterface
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
                    Text("Moments need an online identity.")
                } actions: {
                    Button("Set Up Online Identity") { app.identity.begin(resuming: .section(.moments)) }
                        .buttonStyle(.borderedProminent)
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
                AsyncButton("Show Earlier Moments") { await model.loadOlder() }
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
        .sheet(isPresented: $isPosting) { NewMomentView(model: model).sheetSize() }
        .failureAlert(model.failure, covered: isPosting) { model.failure = nil }
    }
}

private struct MomentRow: View {
    let moment: Moment
    let model: MomentsModel
    @State private var comment = ""
    @Environment(AppModel.self) private var app
    @Environment(PlayersModel.self) private var players

    private var author: Person? { model.burrow.friends.directory.person(moment.author) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            avatar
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
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var avatar: some View {
        if let author {
            Button {
                app.open(.friend(PotooInterface.PersonID(author.id.description)))
            } label: {
                PersonAvatarView(person: author, size: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(author.displayName), Profile"))
        } else if let mine = players.active, moment.author == model.burrow.identity.me {
            PlayerAvatarView(avatar: mine.avatar, size: 40)
                .clipShape(.circle)
        } else {
            PlayerAvatarView(avatar: PlayerAvatar.derived(of: moment.author), size: 40)
                .clipShape(.circle)
        }
    }
}

private struct NewMomentView: View {
    let model: MomentsModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            SettingsForm {
                Section {
                    TextField("What’s Happening?", text: $text, axis: .vertical)
                        .lineLimit(4...12)
                } footer: {
                    Text("Your friends see this, with its likes and comments, for 30 days.")
                }
            }
            .navigationTitle("New Moment")
            .failureAlert(model.failure) { model.failure = nil }
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    AsyncButton("Post") { if await model.post(text) { dismiss() } }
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
