import SwiftUI

/// The bounce every button plays when it is tapped.
///
/// Holding keeps the button pressed in. Every tap that counts, however quick, plays the whole bounce: shrink clearly,
/// grow past normal, shrink again but less, grow again but less, then settle back to normal.
/// With Reduce Motion on, nothing moves; the button only dims while it is pressed.
///
/// - `.bounce`: keeps the label exactly as drawn (replaces `.plain` and `.borderless`).
/// - `.bouncePill` / `.bouncePillProminent`: the app's own take on `.bordered` / `.borderedProminent`,
///   drawn with `Theme` colors.
///
/// SwiftUI plays the bounce by itself from start to end. An earlier version moved the button step by step from a
/// task, so when the app was busy the next step was late and the button stayed small. Here a busy moment only skips
/// frames: the animation knows where it should be at any time, and its last value is always the normal size.
private enum BounceLook {
    /// While the finger is down.
    static let pressed: CGFloat = 0.84
    static let pressDuration = 0.08
    /// After the tap: (scale, seconds). Each swing is smaller than the one before it.
    static let shrink: (scale: CGFloat, seconds: Double) = (0.88, 0.08)
    static let grow: (scale: CGFloat, seconds: Double) = (1.12, 0.12)
    static let shrinkLess: (scale: CGFloat, seconds: Double) = (0.93, 0.11)
    static let growLess: (scale: CGFloat, seconds: Double) = (1.04, 0.10)
    static let settle: (scale: CGFloat, seconds: Double) = (1.00, 0.10)
}

/// A real button that counts its taps. The count, not the press, starts the bounce: a quick tap can come and go
/// between two screen updates, but it always counts.
private struct BounceButton<Look: View>: View {
    let configuration: PrimitiveButtonStyleConfiguration
    @ViewBuilder let look: (PrimitiveButtonStyleConfiguration.Label) -> Look
    @State private var taps = 0

    var body: some View {
        Button(role: configuration.role) {
            taps &+= 1
            configuration.trigger()
        } label: {
            look(configuration.label)
        }
        .buttonStyle(BounceMotionStyle(taps: taps))
    }
}

private struct BounceMotionStyle: ButtonStyle {
    let taps: Int

    func makeBody(configuration: Configuration) -> some View {
        BounceMotion(isPressed: configuration.isPressed, taps: taps, label: configuration.label)
    }
}

private struct BounceMotion<Label: View>: View {
    let isPressed: Bool
    let taps: Int
    let label: Label
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Frame {
        var scale: CGFloat = 1
    }

    var body: some View {
        if reduceMotion {
            label.opacity(isPressed ? 0.6 : 1)
        } else {
            label
                .scaleEffect(isPressed ? BounceLook.pressed : 1)
                .animation(.easeOut(duration: BounceLook.pressDuration), value: isPressed)
                .keyframeAnimator(initialValue: Frame(), trigger: taps) { view, frame in
                    view.scaleEffect(frame.scale)
                } keyframes: { _ in
                    KeyframeTrack(\.scale) {
                        CubicKeyframe(BounceLook.shrink.scale, duration: BounceLook.shrink.seconds)
                        CubicKeyframe(BounceLook.grow.scale, duration: BounceLook.grow.seconds)
                        CubicKeyframe(BounceLook.shrinkLess.scale, duration: BounceLook.shrinkLess.seconds)
                        CubicKeyframe(BounceLook.growLess.scale, duration: BounceLook.growLess.seconds)
                        CubicKeyframe(BounceLook.settle.scale, duration: BounceLook.settle.seconds)
                    }
                }
        }
    }
}

struct BounceButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        BounceButton(configuration: configuration) { $0 }
    }
}

struct BouncePillButtonStyle: PrimitiveButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        BounceButton(configuration: configuration) { label in
            BouncePill(prominent: prominent, label: label)
        }
    }
}

private struct BouncePill<Label: View>: View {
    let prominent: Bool
    let label: Label
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        label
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

extension PrimitiveButtonStyle where Self == BounceButtonStyle {
    static var bounce: BounceButtonStyle { BounceButtonStyle() }
}

extension PrimitiveButtonStyle where Self == BouncePillButtonStyle {
    static var bouncePill: BouncePillButtonStyle { BouncePillButtonStyle(prominent: false) }
    static var bouncePillProminent: BouncePillButtonStyle { BouncePillButtonStyle(prominent: true) }
}
