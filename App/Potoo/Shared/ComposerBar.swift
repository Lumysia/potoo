import PotooAppModel
import SwiftUI

/// The bar every conversation-like screen writes in: a chat, a room's chat and a post's comments. The send button
/// lies over the glass container, since the container draws its glass over anything inside it
/// that isn't a glass view's own content. Only this bar reads the draft, so typing never redraws
/// what is above it.
struct ComposerBar<Attach: View>: View {
    let prompt: LocalizedStringKey
    @Binding var text: String
    let picker: MediaPicker?
    let banner: ComposerBanner?
    let isFocused: FocusState<Bool>.Binding
    let canSend: Bool
    let submit: () -> Void
    @ViewBuilder let attach: () -> Attach
    @Namespace private var glass
    @ScaledMetric(relativeTo: .body) private var scaledHeight: CGFloat = 40

    private var height: CGFloat { min(scaledHeight, 56) }
    private var isImporting: Bool { picker?.isImporting ?? false }
    private var hasMedia: Bool { picker.map { !$0.selection.isEmpty || $0.isImporting } ?? false }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                if let banner {
                    banner.glassEffectID("banner", in: glass)
                }
                if let picker, hasMedia {
                    HStack {
                        PickedMediaStrip(picker: picker, size: 56)
                        if picker.isImporting { ProgressView().controlSize(.small) }
                    }
                }
                ForEach(picker?.problems ?? [], id: \.self) { problem in
                    Label {
                        Text(problem.message)
                            .foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(Theme.warning)
                    }
                    .font(.footnote)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    if picker != nil {
                        attach()
                            .font(.title3.weight(.semibold))
                            .glassCircle(side: height)
                    }
                    field
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            SendButton(side: height - 8, isVisible: canSend && !isImporting, action: submit)
                .padding(4)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .animation(.smooth(duration: 0.3), value: banner == nil)
        .animation(.smooth(duration: 0.3), value: hasMedia)
    }

    private var field: some View {
        TextField(prompt, text: $text, axis: .vertical)
            .focused(isFocused)
            .controllerField(isFocused)
            .lineLimit(1...5)
            .textFieldStyle(.plain)
            .padding(.leading, 14)
            .padding(.trailing, height + 4)
            .padding(.vertical, 9)
            .frame(minHeight: height)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
            .glassEffectID("field", in: glass)
            .onSubmit(submit)
    }
}

extension ComposerBar where Attach == EmptyView {
    init(prompt: LocalizedStringKey, text: Binding<String>, banner: ComposerBanner?, isFocused: FocusState<Bool>.Binding, canSend: Bool, submit: @escaping () -> Void) {
        self.init(prompt: prompt, text: text, picker: nil, banner: banner, isFocused: isFocused, canSend: canSend, submit: submit) { EmptyView() }
    }
}

struct ComposerBanner: View {
    let title: Text
    let detail: String?
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                title
                if let detail, !detail.isEmpty {
                    Text(verbatim: detail).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .font(.caption)
            Spacer()
            Button("Cancel", systemImage: "xmark.circle.fill", action: cancel)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .controllerFocus(shape: .circle, action: cancel)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}

private struct SendButton: View {
    let side: CGFloat
    let isVisible: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Label("Send", systemImage: "arrow.up")
                .font(.system(size: side * 17 / 32, weight: .bold))
        }
        .glassCircle(side: side, look: .prominent)
        .keyboardShortcut(.return, modifiers: .command)
        .controllerFocus(shape: .circle, action: action)
        .disabled(!isVisible)
        .allowsHitTesting(isVisible)
        .accessibilityHidden(!isVisible)
        .scaleEffect(isVisible || reduceMotion ? 1 : 0.55)
        .opacity(isVisible ? 1 : 0)
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .snappy(duration: 0.22), value: isVisible)
    }
}
