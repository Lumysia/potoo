import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI

extension AppModel {
    func isMe(_ peer: PeerDevice) -> Bool { peer.person == identity.burrow?.identity.me }

    /// The name of someone in a call, who may be known only from their seat in the room.
    func callName(of peer: PeerDevice) -> String {
        if isMe(peer) { return String(localized: "You") }
        let person = PersonRef(peer.person)
        return PersonNameText.name(of: person, fallback: play.now?.room?.others.first { $0.person == person }?.name, in: self)
    }

    func callTitle(_ place: CallPlace) -> String {
        switch place {
        case .chat(let scope):
            return identity.burrow?.conversations.list.title(of: scope).text ?? String(localized: "Voice call")
        case .room(let id):
            guard let room = play.now?.room, room.id == id else { return String(localized: "Room") }
            if room.isHost { return String(localized: "Your Room") }
            let host = PersonNameText.name(of: room.host, fallback: room.others.first { $0.person == room.host }?.name, in: self)
            return String(localized: "\(host)’s Room")
        }
    }

    /// Everyone in the call, the player last.
    func callPeople(_ calls: CallModel) -> [VoicePerson] {
        let people = calls.company.people
        return people.filter { !isMe($0.peer) } + people.filter { isMe($0.peer) }
    }
}

extension View {
    /// The green ring around the face of someone who talks, and the mark of someone who is muted.
    func voiceMarks(size: CGFloat, isTalking: Bool, isMuted: Bool) -> some View {
        modifier(VoiceMarks(size: size, isTalking: isTalking, isMuted: isMuted))
    }

    func callFailure(_ calls: CallModel?, inFront: Bool) -> some View {
        failureAlert(Binding(get: { inFront ? calls?.failure : nil }, set: { if inFront { calls?.failure = $0 } }))
    }
}

private struct VoiceMarks: ViewModifier {
    let size: CGFloat
    let isTalking: Bool
    let isMuted: Bool

    func body(content: Content) -> some View {
        content
            .overlay {
                Circle()
                    .inset(by: -size * 0.06)
                    .stroke(Theme.online, lineWidth: max(2, size * 0.05))
                    .opacity(isTalking ? 1 : 0)
                    .animation(.smooth(duration: 0.2), value: isTalking)
            }
            .overlay(alignment: .bottomTrailing) {
                if isMuted {
                    Image(systemName: "mic.slash.fill")
                        .font(.system(size: size * 0.2, weight: .semibold))
                        .frame(width: size * 0.36, height: size * 0.36)
                        .background(.background, in: .circle)
                        .offset(x: size * 0.04, y: size * 0.04)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.smooth(duration: 0.2), value: isMuted)
    }
}

struct CallFace: View {
    let person: VoicePerson
    let calls: CallModel
    let size: CGFloat

    var body: some View {
        PersonIconView(person: PersonRef(person.peer.person), size: size)
            .frame(width: size, height: size)
            .voiceMarks(size: size, isTalking: calls.isTalking(person.peer), isMuted: person.isMuted || person.isSilenced)
    }
}

struct CallFaces: View {
    let calls: CallModel
    let size: CGFloat
    var limit = 3
    @Environment(AppModel.self) private var app

    var body: some View {
        let people = app.callPeople(calls)
        HStack(spacing: size * 0.14) {
            if people.isEmpty, let scope = calls.call?.scope {
                ChatAvatarView(scope: scope, size: size)
            } else {
                ForEach(people.prefix(limit), id: \.peer) { CallFace(person: $0, calls: calls, size: size) }
            }
        }
        .padding(.horizontal, size * 0.08)
        .accessibilityHidden(true)
    }
}

/// How long the call has run, or that nobody is reached.
struct CallTime: View {
    let calls: CallModel

    var body: some View {
        if calls.call?.phase == .connected, let since = calls.company.since {
            Text(since, style: .timer)
                .monospacedDigit()
        } else {
            Text("Connecting…")
        }
    }
}

struct MuteButton: View {
    let calls: CallModel
    let side: CGFloat
    var isInBar = false

    var body: some View {
        Toggle(isOn: Binding(get: { calls.isMuted }, set: { isMuted in Task { await calls.setMuted(isMuted) } })) {
            Label("Mute Microphone", systemImage: calls.isMuted ? "mic.slash.fill" : "mic.fill")
                .contentTransition(.symbolEffect(.replace))
        }
        .toggleStyle(GlassCircleToggleStyle(side: side))
        .controllerFocus(isInBar: isInBar, shape: .circle) { Task { await calls.setMuted(!calls.isMuted) } }
        .help(Text("Mute Microphone"))
    }
}

struct LeaveCallButton: View {
    let calls: CallModel
    let side: CGFloat
    var isInBar = false

    var body: some View {
        AsyncButton { await calls.leave() } label: {
            Label("Hang Up", systemImage: "xmark")
        }
        .glassCircle(side: side, look: .prominent)
        .tint(Theme.destructive)
        .controllerFocus(isInBar: isInBar, shape: .circle)
        .help(Text("Hang Up"))
    }
}

struct CallControls: View {
    let calls: CallModel
    var side: CGFloat = 36
    var isInBar = false
    var spacing: CGFloat = 8

    var body: some View {
        HStack(spacing: spacing) {
            MuteButton(calls: calls, side: side, isInBar: isInBar)
            LeaveCallButton(calls: calls, side: side, isInBar: isInBar)
        }
    }
}

/// The running call in one row. Its left part leads to everyone in it.
struct CallBar: View {
    let calls: CallModel
    var face: CGFloat = 36
    var showsDetail = true
    var isInBar = false
    let open: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        if let call = calls.call {
            HStack(spacing: 10) {
                Button(action: open) {
                    HStack(spacing: 10) {
                        CallFaces(calls: calls, size: face)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: app.callTitle(call.place))
                                .font(.subheadline.weight(.semibold))
                            if showsDetail {
                                HStack(spacing: 6) {
                                    CallTime(calls: calls)
                                    if let game = calls.sharing.offered.first {
                                        Label { Text(verbatim: game.name) } icon: { Image(systemName: "rectangle.on.rectangle") }
                                            .labelIconToTitleSpacing(3)
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.wholeArea)
                .controllerFocus(isInBar: isInBar, shape: .capsule, action: open)
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text("Shows who is in the call"))
                CallControls(calls: calls, side: showsDetail ? 36 : 30, isInBar: isInBar)
            }
        }
    }
}

/// What a running game's row says of a call beside it.
struct CallInGameRow: View {
    let calls: CallModel
    let side: CGFloat
    let showsFaces: Bool
    var isInBar = false
    let open: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if showsFaces {
                Button(action: open) { CallFaces(calls: calls, size: side * 0.72, limit: 2) }
                    .buttonStyle(.wholeArea)
                    .controllerFocus(isInBar: isInBar, shape: .capsule, action: open)
                    .accessibilityLabel(Text("Voice call"))
                    .accessibilityHint(Text("Shows who is in the call"))
            }
            CallControls(calls: calls, side: side, isInBar: isInBar)
        }
    }
}
