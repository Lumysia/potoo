import PotooAppModel
import SwiftUI

extension View {
    func pageBar() -> some View {
        roomPill()
    }

    func roomPill(_ isWanted: Bool = true) -> some View {
        modifier(RoomPill(isWanted: isWanted))
    }
}

private struct RoomPill: ViewModifier {
    let isWanted: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.isInTab) private var isInTab
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var height
    #endif

    private static let widest: CGFloat = 420
    #if os(macOS)
    private static let carriesCall = false
    #else
    private static let carriesCall = true
    #endif

    private var isShown: Bool {
        #if os(iOS)
        isWanted && isInTab && height == .compact
        #else
        isWanted && isInTab
        #endif
    }

    func body(content: Content) -> some View {
        content.toolbar {
            #if os(macOS)
            if isShown, let calls = app.calls, calls.call != nil {
                ToolbarItem(placement: .roomPill) { ToolbarCall(calls: calls) }
            }
            #else
            if isShown, app.play.now == nil, let calls = app.calls, calls.call != nil {
                ToolbarItem(placement: .roomPill) {
                    CallBar(calls: calls, face: 26, isInBar: true) { app.present(.call) }
                        .frame(maxWidth: Self.widest)
                }
            }
            #endif
            if isShown, let now = app.play.now {
                ToolbarItem(placement: .roomPill) {
                    NowBar(now: now, badge: 28, showsDetail: true, carriesCall: Self.carriesCall, isInBar: true)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: Self.widest)
                        .controllerFocus(isInBar: true, shape: .capsule) { open(now) }
                }
                if now.room != nil, let chat = app.play.chat {
                    ToolbarItem(placement: .roomPill) {
                        Button("Room Chat", systemImage: "bubble.left") { open(now) }
                            .badge(chat.unread)
                            .controllerFocus(isInBar: true, shape: .circle) { open(now) }
                            .accessibilityHint(Text("Shows the room"))
                    }
                }
            }
        }
    }

    private func open(_ now: NowPlaying) {
        NowBar.open(now, in: app)
    }
}

#if os(macOS)
/// The call in the window's toolbar. Everyone in it is one click away, in a popover.
private struct ToolbarCall: View {
    let calls: CallModel
    @State private var isShown = false

    var body: some View {
        CallBar(calls: calls, face: 24, isInBar: true) { isShown.toggle() }
            .padding(.horizontal, 6)
            .frame(maxWidth: 300)
            .presentsPopover(isPresented: $isShown, arrowEdge: .bottom) {
                CallPage(calls: calls, isPopover: true)
                    .popoverSize()
            }
    }
}
#endif

private extension ToolbarItemPlacement {
    static var roomPill: ToolbarItemPlacement {
        #if os(macOS)
        .primaryAction
        #else
        .principal
        #endif
    }
}
