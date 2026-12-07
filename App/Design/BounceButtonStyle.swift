import SwiftUI

/// A light "bounce" for every button: it shrinks clearly (to 82%) while pressed and springs back when released.
/// With Reduce Motion on, nothing moves; the button only dims while pressed.
///
/// - `.bounce`: keeps the label exactly as drawn (replaces `.plain` and `.borderless`).
/// - `.bouncePill` / `.bouncePillProminent`: the app's own take on `.bordered` / `.borderedProminent`,
///   drawn with `Theme` colors.
struct BounceButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion || !configuration.isPressed ? 1 : 0.82)
            .opacity(reduceMotion && configuration.isPressed ? 0.6 : 1)
            .animation(
                reduceMotion ? .easeOut(duration: 0.1) : .spring(response: 0.38, dampingFraction: 0.38),
                value: configuration.isPressed
            )
    }
}

struct BouncePillButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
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
            .scaleEffect(reduceMotion || !configuration.isPressed ? 1 : 0.82)
            .opacity(reduceMotion && configuration.isPressed ? 0.6 : 1)
            .animation(
                reduceMotion ? .easeOut(duration: 0.1) : .spring(response: 0.38, dampingFraction: 0.38),
                value: configuration.isPressed
            )
    }
}

extension ButtonStyle where Self == BounceButtonStyle {
    static var bounce: BounceButtonStyle { BounceButtonStyle() }
}

extension ButtonStyle where Self == BouncePillButtonStyle {
    static var bouncePill: BouncePillButtonStyle { BouncePillButtonStyle(prominent: false) }
    static var bouncePillProminent: BouncePillButtonStyle { BouncePillButtonStyle(prominent: true) }
}
