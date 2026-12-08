import SwiftUI

/// One segment per main task. The shop style changes the shape; done segments are always
/// filled and open ones outlined or faded, so state never depends on color alone.
struct SegmentBar: View {
    let segments: [Bool]
    var styleID: String = "live.default"
    var height: CGFloat = 10

    var body: some View {
        // Fixed-size symbols (stars, dots) must shrink when there are many tasks, otherwise the
        // row grows wider than the Live Activity and pushes all of its content off the card.
        GeometryReader { proxy in
            let count = CGFloat(max(segments.count, 1))
            let spacing = min(4, proxy.size.width / (count * 4))
            let slot = max(0, (proxy.size.width - spacing * (count - 1)) / count)
            HStack(spacing: spacing) {
                if segments.isEmpty {
                    Capsule().fill(Theme.primary.opacity(0.2)).frame(height: height)
                } else {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, done in
                        segment(done, slot: slot)
                            .frame(width: slot)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .frame(height: rowHeight)
        .accessibilityHidden(true)
    }

    private var rowHeight: CGFloat {
        guard !segments.isEmpty else { return height }
        switch styleID {
        case "live.blocks": return height + 4
        case "live.dots", "live.stars": return height + 8
        case "live.thin": return max(3, height / 2.5)
        default: return height
        }
    }

    @ViewBuilder
    private func segment(_ done: Bool, slot: CGFloat) -> some View {
        switch styleID {
        case "live.blocks":
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(done ? Theme.primary : Theme.primary.opacity(0.2))
                .frame(height: height + 4)
        case "live.dots":
            let diameter = min(height + 8, slot)
            Circle()
                .fill(done ? Theme.primary : Theme.primary.opacity(0.2))
                .overlay {
                    if done {
                        Image(systemName: "checkmark")
                            .font(.system(size: diameter * 0.4, weight: .black))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: diameter, height: diameter)
        case "live.thin":
            Capsule()
                .fill(done ? Theme.primary : Theme.primary.opacity(0.25))
                .frame(height: max(3, height / 2.5))
        case "live.stars":
            Image(systemName: done ? "star.fill" : "star")
                .font(.system(size: min(height + 6, slot * 0.8), weight: .bold))
                .foregroundStyle(done ? Theme.primary : Theme.primary.opacity(0.45))
        default:
            Capsule()
                .fill(done ? Theme.primary : Theme.primary.opacity(0.2))
                .frame(height: height)
        }
    }
}

/// Circular progress with optional centered content.
struct ProgressRing<Center: View>: View {
    let fraction: Double
    let lineWidth: CGFloat
    let center: Center

    init(fraction: Double, lineWidth: CGFloat = 6, @ViewBuilder center: () -> Center) {
        self.fraction = fraction
        self.lineWidth = lineWidth
        self.center = center()
    }

    var body: some View {
        ZStack {
            Circle().stroke(Theme.primary.opacity(0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(Theme.primary, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            center
        }
    }
}
