import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension View {
    /// Lets a person copy `text` from this view with a long press or a secondary click, as in
    /// Apple's own Settings, and share it when it is meant to travel. A sensitive value stays on
    /// this device, leaves the clipboard soon and is never shared.
    func copyable(_ text: String, sharing: Bool = false, sensitive: Bool = false) -> some View {
        contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { Pasteboard.copy(text, sensitive: sensitive) }
            if sharing, !sensitive {
                ShareLink(item: text)
            }
        }
        .accessibilityAction(named: Text("Copy")) { Pasteboard.copy(text, sensitive: sensitive) }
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
