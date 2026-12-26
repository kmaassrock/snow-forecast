import SwiftUI

/// Undo or View on a toast.
struct ToastAction: Identifiable {
    let title: String
    let run: @MainActor () -> Void
    var id: String { title }
}

/// Confirms something the user just did; never an error (02 §5).
struct SnowToast: View {
    let text: String
    var actions: [ToastAction] = []
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: SnowTheme.Space.m) {
            Text(text).font(SnowTheme.F.body.weight(.medium)).foregroundStyle(SnowTheme.C.ink)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(text.spoken)
            ForEach(actions) { a in
                Button(a.title) { dismiss(); a.run() }
                    .font(SnowTheme.F.body.weight(.bold)).foregroundStyle(SnowTheme.C.accent).buttonStyle(.plain)
                    .frame(minWidth: SnowTheme.minTarget, minHeight: SnowTheme.minTarget).contentShape(Rectangle())
            }
        }
        .padding(.horizontal, SnowTheme.Space.l).frame(minHeight: 52)
        .background(SnowTheme.C.surface, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.card, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: SnowTheme.Radius.card, style: .continuous).strokeBorder(SnowTheme.C.hairline, lineWidth: 1).allowsHitTesting(false) }
        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
        .padding(.horizontal, SnowTheme.Space.l)
        .accessibilityElement(children: .contain)
    }
}

extension View {
    /// Shows `message` near the bottom for 5 seconds, longer with VoiceOver. `serial` changes with every toast, so a repeat restarts the clock.
    func snowToast(_ message: Binding<String?>, serial: Int, actions: [ToastAction] = [], bottomPadding: CGFloat = SnowTheme.Space.l) -> some View {
        modifier(ToastPresenter(message: message, serial: serial, actions: actions, bottomPadding: bottomPadding))
    }
}

private struct ToastPresenter: ViewModifier {
    @Binding var message: String?
    let serial: Int, actions: [ToastAction], bottomPadding: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message {
                    SnowToast(text: message, actions: actions) { self.message = nil }
                        .padding(.bottom, bottomPadding)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.25), value: message)
            .task(id: serial) {
                guard let shown = message else { return }
                AccessibilityNotification.Announcement(shown.spoken).post()
                try? await Task.sleep(for: .seconds(voiceOver ? 12 : 5))
                if !Task.isCancelled { message = nil }
            }
    }
}
