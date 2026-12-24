import SwiftUI

extension View {
    func sectionSearch(text: Binding<String>) -> some View {
        #if os(iOS)
        searchable(text: text, placement: .navigationBarDrawer(displayMode: .automatic))
        #else
        toolbar {
            ToolbarItem(placement: .primaryAction) {
                SectionSearchField(text: text)
                    .frame(minWidth: 110, idealWidth: 200, maxWidth: 240)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        #endif
    }

    func sidebarSearch(text: Binding<String>) -> some View {
        #if os(iOS)
        searchable(text: text, placement: .navigationBarDrawer(displayMode: .automatic))
        #else
        safeAreaBar(edge: .top) {
            SectionSearchField(text: text)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        #endif
    }

    #if os(macOS)
    func sectionSearch<Actions: View>(text: Binding<String>, @ViewBuilder actions: () -> Actions) -> some View {
        safeAreaBar(edge: .top) {
            HStack(spacing: 8) {
                SectionSearchField(text: text)
                    .frame(maxWidth: 320)
                Spacer(minLength: 0)
                actions()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }
    #endif
}

#if os(macOS)
struct SectionSearchField: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = SearchField()
        field.placeholderString = String(localized: "Search")
        field.sendsSearchStringImmediately = true
        field.target = context.coordinator
        field.action = #selector(Coordinator.search(_:))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    @MainActor final class Coordinator {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        @objc func search(_ sender: NSSearchField) { text.wrappedValue = sender.stringValue }
    }

    private final class SearchField: NSSearchField {
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               event.charactersIgnoringModifiers == "f", !isHiddenOrHasHiddenAncestor {
                selectText(nil)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }
}
#endif
