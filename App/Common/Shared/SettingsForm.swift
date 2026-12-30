import SwiftUI

struct SettingsForm<Content: View>: View {
    var isSearching = false
    @ViewBuilder let content: Content
    @Environment(\.formIntro) private var intro

    var body: some View {
        Form {
            if let intro { FormIntroSection(intro: intro) }
            content.cardRowBackground()
        }
            .formStyle(.grouped)
            .cardRowsBackdrop()
            .reportsContentHeight(while: !isSearching)
            .pageLinks()
    }
}

/// What a page is for, said above its first section where a person meets it for the first time.
struct FormIntro {
    let symbol: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey?
}

extension EnvironmentValues {
    @Entry var formIntro: FormIntro?
}

private struct FormIntroSection: View {
    let intro: FormIntro

    var body: some View {
        Section {
            VStack(spacing: 12) {
                Image(systemName: intro.symbol)
                    .font(.system(size: 52))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(intro.title)
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                if let text = intro.text {
                    Text(text)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)
    }
}

extension View {
    func followsGlass() -> some View {
        modifier(FollowsGlass())
    }
}

private struct FollowsGlass: ViewModifier {
    @Environment(\.isOnGlass) private var isOnGlass

    func body(content: Content) -> some View {
        #if os(iOS)
        if isOnGlass {
            content
                .navigationBarTitleDisplayMode(.inline)
                .containerBackground(.clear, for: .navigation)
                .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension EnvironmentValues {
    @Entry var isOnGlass = false
}

extension View {
    func cardRowBackground() -> some View {
        modifier(CardRowBackground())
    }

    func cardRowsBackdrop() -> some View {
        modifier(CardRowsBackdrop())
    }
}

private struct CardRowBackground: ViewModifier {
    @Environment(\.isOnGlass) private var isOnGlass

    func body(content: Content) -> some View {
        if isOnGlass {
            content.listRowBackground(Rectangle().fill(Theme.glassRow))
        } else {
            content
        }
    }
}

private struct CardRowsBackdrop: ViewModifier {
    @Environment(\.isOnGlass) private var isOnGlass

    func body(content: Content) -> some View {
        #if os(iOS)
        content.scrollContentBackground(isOnGlass ? .hidden : .automatic)
        #else
        content
        #endif
    }
}
