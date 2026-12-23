import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension View {
    func copyable(_ text: String, sharing: Bool = false, sensitive: Bool = false) -> some View {
        modifier(Copyable(text: text, sharing: sharing && !sensitive, sensitive: sensitive))
    }
}

private struct Copyable: ViewModifier {
    let text: String
    let sharing: Bool
    let sensitive: Bool
    @Environment(\.showChoices) private var showChoices

    func body(content: Content) -> some View {
        let copy = Choice(id: "copy", title: Text("Copy"), systemImage: "doc.on.doc") { Pasteboard.copy(text, sensitive: sensitive) }
        let list = ChoiceList(id: "copy", title: Text(verbatim: text), choices: [copy])
        content
            .controllerFocus { command in
                guard command == .activate else { return false }
                showChoices(list)
                return true
            }
            .environment(\.controllerMenu, list)
            .contextMenu {
                ChoiceButton(choice: copy)
                if sharing {
                    ShareLink(item: text)
                }
            }
            .accessibilityAction(named: Text("Copy"), copy.perform)
    }
}

enum Pasteboard {
    static let sensitiveLifetime: Duration = .seconds(60)

    static func copy(_ text: String, sensitive: Bool) {
        #if os(macOS)
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        if sensitive {
            board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            let change = board.changeCount
            Task { @MainActor in
                try? await Task.sleep(for: sensitiveLifetime)
                if board.changeCount == change { board.clearContents() }
            }
        }
        #else
        if sensitive {
            UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]], options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(TimeInterval(sensitiveLifetime.components.seconds))])
        } else {
            UIPasteboard.general.string = text
        }
        #endif
    }
}
