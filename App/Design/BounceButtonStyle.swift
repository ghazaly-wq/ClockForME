import SwiftUI

/// The bounce every button plays when it is pressed.
///
/// Holding keeps the button pressed in. A quick tap plays the whole bounce anyway, with the same strength as a long press:
/// shrink clearly, grow past normal, shrink again but less, grow again but less, then settle back to normal.
/// With Reduce Motion on, nothing moves; the button only dims while it is pressed.
///
/// - `.bounce`: keeps the label exactly as drawn (replaces `.plain` and `.borderless`).
/// - `.bouncePill` / `.bouncePillProminent`: the app's own take on `.bordered` / `.borderedProminent`,
///   drawn with `Theme` colors.
private enum BounceSteps {
    /// How far the button shrinks while pressed (clearly visible).
    static let pressed: CGFloat = 0.78
    static let pressDuration = 0.09
    /// After the release: (scale, seconds). Each swing is smaller than the one before it.
    static let release: [(scale: CGFloat, seconds: Double)] = [
        (1.12, 0.12),   // grow past normal
        (0.92, 0.11),   // shrink again, but less than the first time
        (1.05, 0.10),   // grow again, but less than the first time
        (1.00, 0.10)    // settle
    ]
}

/// Remembers whether the finger is still down, so the bounce can wait for the release without being a SwiftUI state change.
private final class PressState {
    var isDown = false
}

private struct BounceLabel<Content: View>: View {
    let isPressed: Bool
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1
    @State private var press = PressState()
    @State private var sequence: Task<Void, Never>?

    var body: some View {
        content
            .scaleEffect(reduceMotion ? 1 : scale)
            .opacity(reduceMotion && isPressed ? 0.6 : 1)
            .onChange(of: isPressed) { _, pressed in
                guard !reduceMotion else { return }
                press.isDown = pressed
                if pressed {
                    start()
                } else if sequence == nil {
                    // A very fast tap can come and go inside one frame: still play the bounce.
                    start()
                }
            }
            .onDisappear { sequence?.cancel(); scale = 1 }
    }

    private func start() {
        sequence?.cancel()
        let state = press
        sequence = Task { @MainActor in
            // 1. Shrink right away.
            await move(to: BounceSteps.pressed, seconds: BounceSteps.pressDuration, ease: false)
            // 2. Stay shrunk while the finger is still down (a quick tap has already let go, so this is skipped).
            while state.isDown && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(25))
            }
            // 3. Bounce back.
            for step in BounceSteps.release where !Task.isCancelled {
                await move(to: step.scale, seconds: step.seconds, ease: true)
            }
            if Task.isCancelled { return }
            scale = 1
            sequence = nil
        }
    }

    private func move(to target: CGFloat, seconds: Double, ease inOut: Bool) async {
        guard !Task.isCancelled else { return }
        withAnimation(inOut ? .easeInOut(duration: seconds) : .easeOut(duration: seconds)) {
            scale = target
        }
        // Wait for this step to finish before starting the next one.
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }
}

struct BounceButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        BounceLabel(isPressed: configuration.isPressed) { configuration.label }
    }
}

struct BouncePillButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        BounceLabel(isPressed: configuration.isPressed) {
            configuration.label
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .frame(minHeight: 44)
                .foregroundStyle(prominent ? Color.white : Theme.primaryStrong)
                .background(
                    Capsule().fill(prominent ? Theme.primaryStrong : Theme.primaryStrong.opacity(0.15))
                )
                .opacity(isEnabled ? 1 : 0.45)
        }
    }
}

extension ButtonStyle where Self == BounceButtonStyle {
    static var bounce: BounceButtonStyle { BounceButtonStyle() }
}

extension ButtonStyle where Self == BouncePillButtonStyle {
    static var bouncePill: BouncePillButtonStyle { BouncePillButtonStyle(prominent: false) }
    static var bouncePillProminent: BouncePillButtonStyle { BouncePillButtonStyle(prominent: true) }
}
