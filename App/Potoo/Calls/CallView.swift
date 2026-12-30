import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI
#if os(iOS)
import AVKit
#endif

struct CallPage: View {
    let calls: CallModel
    /// A popover closes with a click beside it and needs no button for that.
    var isPopover = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CallView(calls: calls)
                .toolbar {
                    #if os(iOS)
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                            .controllerFocus(isInBar: true, shape: .circle) { dismiss() }
                    }
                    #else
                    if !isPopover {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                        }
                    }
                    #endif
                }
                .controllerBack()
        }
    }
}

/// Everyone in the call and the games they share.
struct CallView: View {
    let calls: CallModel
    var isInGameMenu = false
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #else
    @Environment(PlayersModel.self) private var players
    #endif

    private static let face: CGFloat = 76
    private static let control: CGFloat = 60

    var body: some View {
        SettingsForm {
            Section {
                VStack(spacing: 20) {
                    CallTime(calls: calls)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    faces
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if !calls.sharing.offered.isEmpty || calls.sharing.own != nil || calls.canShare {
                Section("Games") { games }
            }
        }
        .safeAreaBar(edge: .bottom) {
            GlassEffectContainer {
                HStack(spacing: 28) {
                    #if os(iOS)
                    RouteButton()
                        .frame(width: Self.control, height: Self.control)
                        .glassEffect(.regular.interactive(), in: .circle)
                    #endif
                    CallControls(calls: calls, side: Self.control, spacing: 28)
                }
                .font(.title2)
            }
            .padding(.vertical, 12)
        }
        .navigationTitle(Text(verbatim: calls.call.map { app.callTitle($0.place) } ?? ""))
        .toolbarTitleDisplayMode(.inline)
        .onChange(of: calls.call == nil) { _, isOver in
            if isOver { dismiss() }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: Binding(get: { calls.watching != nil && isInGameMenu == (app.play.overlay != nil) }, set: { if !$0 { calls.watching = nil } })) {
            if let game = calls.watching {
                SharedGameView(calls: calls, game: game)
                    .appModels(app, players: players)
            }
        }
        #endif
    }

    private var faces: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3), spacing: 20) {
            ForEach(app.callPeople(calls), id: \.peer) { person in
                VStack(spacing: 8) {
                    CallFace(person: person, calls: calls, size: Self.face)
                    Text(verbatim: app.callName(of: person.peer))
                        .font(.subheadline)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(state(of: person))
            }
        }
    }

    private func state(of person: VoicePerson) -> Text {
        if person.isMuted || person.isSilenced { return Text("Microphone Off") }
        return calls.isTalking(person.peer) ? Text("Talking") : Text(verbatim: "")
    }

    @ViewBuilder
    private var games: some View {
        ForEach(calls.sharing.offered, id: \.from) { game in
            Button { watch(game) } label: {
                HStack(spacing: 12) {
                    GameBadge(title: game.title, size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: game.name)
                        Group {
                            if game.needsDirectPath {
                                Text("Can’t be watched while you’re connected through a relay.")
                            } else {
                                Text(verbatim: app.callName(of: game.from))
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.rectangle")
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.wholeArea)
            .controllerFocus { watch(game) }
            .disabled(game.needsDirectPath)
            .accessibilityElement(children: .combine)
        }
        if let own = calls.sharing.own {
            if calls.canBePlayedAlong {
                ForEach(own.viewers, id: \.self) { viewer in
                    Toggle("Let \(app.callName(of: viewer)) play along", isOn: Binding(get: { own.players.contains(viewer) }, set: { plays in Task { await calls.letPlay(viewer, plays) } }))
                        .controllerFocus { Task { await calls.letPlay(viewer, !own.players.contains(viewer)) } }
                }
            }
            AsyncButton("Stop Sharing", systemImage: "rectangle.on.rectangle.slash") { await calls.stopSharing() }
                .controllerFocus()
        } else if calls.canShare {
            AsyncButton("Share Game", systemImage: "rectangle.on.rectangle") { await calls.share() }
                .controllerFocus()
        }
    }

    private func watch(_ game: SharedGame) {
        calls.watching = game
        #if os(macOS)
        openWindow(id: SharedGameWindow.id)
        dismiss()
        #endif
    }
}

#if os(iOS)
/// The system's own button for where the sound comes out.
private struct RouteButton: View {
    @State private var opener = RouteOpener()

    var body: some View {
        RoutePicker(opener: opener)
            .controllerFocus(shape: .circle, action: opener.open)
    }
}

/// Presses the button inside the system's view, which has no call of its own to open its list.
private final class RouteOpener {
    weak var picker: AVRoutePickerView?

    func open() {
        picker?.subviews.lazy.compactMap { $0 as? UIControl }.first?.sendActions(for: .touchUpInside)
    }
}

private struct RoutePicker: UIViewRepresentable {
    let opener: RouteOpener

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .label
        picker.activeTintColor = .label
        picker.prioritizesVideoDevices = false
        opener.picker = picker
        return picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {}
}
#endif

/// Calls a friend or a group, and shows the call once this device is in it.
struct CallButton: View {
    let calls: CallModel
    let scope: Scope
    @Environment(AppModel.self) private var app

    var body: some View {
        Button("Voice call", systemImage: "phone", action: press)
            .labelStyle(.iconOnly)
            .controllerFocus(isInBar: true, shape: .circle, action: press)
            .help(Text("Voice call"))
    }

    private func press() {
        if calls.call?.scope == scope { app.present(.call) } else { Task { await calls.join(.chat(scope)) } }
    }
}

/// Says that someone is in this chat's call, or carries the running call where no other bar does.
struct ChatCallBar: View {
    let calls: CallModel
    let scope: Scope
    /// Whether this chat covers the bar that shows a running call elsewhere.
    let carriesCall: Bool
    @State private var people: [VoicePerson] = []
    @Environment(AppModel.self) private var app

    private var others: [PeerDevice] { people.map(\.peer).filter { !app.isMe($0) } }

    var body: some View {
        VStack(spacing: 0) {
            if carriesCall, calls.call != nil {
                CallBar(calls: calls) { app.present(.call) }
                    .callBarShape()
            } else if calls.call?.scope != scope, let first = others.first {
                HStack(spacing: 10) {
                    HStack(spacing: 10) {
                        PersonIconView(person: PersonRef(first.person), size: 32)
                            .accessibilityHidden(true)
                        title(first)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                    AsyncButton("Join") { await calls.join(.chat(scope)) }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.success)
                        .fontWeight(.semibold)
                        .controllerFocus(shape: .capsule)
                }
                .callBarShape()
            }
        }
        .animation(.smooth(duration: 0.25), value: others)
        .animation(.smooth(duration: 0.25), value: calls.call?.place)
        .task(id: scope) {
            guard let burrow = app.identity.burrow else { return }
            for await people in burrow.calls.people(in: scope) { self.people = people }
        }
    }

    private func title(_ first: PeerDevice) -> Text {
        let count = Set(others.map(\.person)).count
        return count > 1 ? Text("\(count) people are in a call") : Text("\(app.callName(of: first)) is in a call")
    }
}

#if os(iOS)
extension View {
    /// Carries the running call on a page that hides the tab bar, and with it the bar above that.
    func carriesCall() -> some View { modifier(CallCarrier()) }
}

private struct CallCarrier: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.verticalSizeClass) private var height

    func body(content: Content) -> some View {
        content.safeAreaBar(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                if height != .compact, let calls = app.calls, calls.call != nil {
                    CallBar(calls: calls) { app.present(.call) }
                        .callBarShape()
                }
            }
            .animation(.smooth(duration: 0.25), value: app.calls?.call?.place)
        }
    }
}
#endif

extension AppModel {
    /// The ringing call Potoo's window shows, one at a time.
    var callInBar: RingingCall? {
        notices.callsRinging.first.flatMap { $0.scope == calls?.call?.scope ? nil : $0 }
    }
}

/// A call that rings in Potoo's own window, where the system has no screen for it.
struct IncomingCallBar: View {
    let calls: CallModel
    /// A press meant for the page must not answer a call that appears that moment.
    @State private var takesController = false
    @Environment(AppModel.self) private var app

    private static let caution = Duration.seconds(1)

    var body: some View {
        ZStack(alignment: .top) {
            if let call = app.callInBar {
                if takesController, app.presented == nil {
                    bar(call)
                        .controllerCommands(isFallback: true) { command in
                            guard command == .back else { return false }
                            Task { await decline(call) }
                            return true
                        }
                        .controllerFocusGroup()
                        .environment(\.inputLayer, InputLayer.window + 1)
                } else {
                    bar(call)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .background { IncomingCallMark().accessibilityHidden(true) }
        .animation(.smooth(duration: 0.3), value: app.callInBar)
        .task(id: app.callInBar) {
            takesController = false
            guard app.callInBar != nil, (try? await Task.sleep(for: Self.caution)) != nil else { return }
            takesController = true
        }
    }

    private func decline(_ call: RingingCall) async {
        calls.failure = await app.notices.decline(call)
    }

    private func bar(_ call: RingingCall) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                ChatAvatarView(scope: call.scope, size: 46)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: app.callTitle(.chat(call.scope)))
                        .font(.headline)
                    Text("Voice call")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            AsyncButton { await decline(call) } label: { Label("Decline", systemImage: "xmark") }
                .glassCircle(side: 44, look: .prominent)
                .tint(Theme.destructive)
                .controllerFocus(shape: .circle)
                .help(Text("Decline"))
            AsyncButton { await calls.join(.chat(call.scope), isMuted: false) } label: { Label("Answer", systemImage: "phone.fill") }
                .glassCircle(side: 44, look: .prominent)
                .tint(Theme.success)
                .controllerFocus(shape: .circle)
                .help(Text("Answer"))
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 32))
        .frame(maxWidth: 440)
        .padding(12)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// Tells whether the window that shows a ringing call can be seen.
struct IncomingCallMark {
    #if os(macOS)
    private static weak var view: NSView?
    #else
    private static weak var view: UIView?
    #endif

    static var isInFront: Bool {
        guard let window = view?.window else { return false }
        #if os(macOS)
        return window.isVisible && window.occlusionState.contains(.visible) && window.attachedSheet == nil
        #else
        return window.rootViewController?.presentedViewController == nil
        #endif
    }
}

#if os(macOS)
extension IncomingCallMark: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        Self.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
#else
extension IncomingCallMark: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        Self.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
#endif

private extension View {
    func callBarShape() -> some View {
        padding(.leading, 14)
            .padding(.trailing, 8)
            .padding(.vertical, 7)
            .glassEffect(.regular, in: .rect(cornerRadius: 26))
            .frame(maxWidth: RoomLayout.readableWidth)
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}
