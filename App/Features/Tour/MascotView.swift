import SwiftUI

enum MascotMood { case waving, pointing, happy, celebrating }

/// The app's own character: a small green alarm clock with a sprout, because habits grow. Drawn with the theme's
/// greens, so it follows dark mode and the shop's themes. Drawn facing left; flip it to face right.
struct MascotView: View {
    let mood: MascotMood
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sway = false
    @State private var blink = false

    private static let size = CGSize(width: 120, height: 136)

    var body: some View {
        GeometryReader { proxy in
            figure
                .frame(width: Self.size.width, height: Self.size.height)
                .rotationEffect(.degrees(sway ? 2.5 : -2.5), anchor: .bottom)
                .offset(y: mood == .celebrating && sway ? -5 : 0)
                .scaleEffect(min(proxy.size.width / Self.size.width, proxy.size.height / Self.size.height), anchor: .topLeading)
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
        .task {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: mood == .celebrating ? 0.45 : 1.3).repeatForever(autoreverses: true)) { sway = true }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2.8))
                withAnimation(.easeInOut(duration: 0.08)) { blink = true }
                try? await Task.sleep(for: .milliseconds(130))
                withAnimation(.easeInOut(duration: 0.08)) { blink = false }
            }
        }
    }

    private var body1: Color { Theme.primary }
    private var dark: Color { Color(red: 0.03, green: 0.24, blue: 0.16) }
    private var face: Color { Color(red: 0.97, green: 1.0, blue: 0.95) }

    private var figure: some View {
        ZStack {
            // Feet.
            ForEach([-20.0, 20.0], id: \.self) { x in
                Capsule().fill(dark).frame(width: 22, height: 11).position(x: 60 + x, y: 129)
            }
            // The arm on the far side.
            arm(isNear: false)
            // Bells and the sprout between them.
            ForEach([-1.0, 1.0], id: \.self) { side in
                Bell().fill(Theme.barMuted)
                    .overlay(Bell().stroke(dark.opacity(0.35), lineWidth: 1.5))
                    .frame(width: 34, height: 20)
                    .rotationEffect(.degrees(side * 32))
                    .position(x: 60 + side * 27, y: 34)
            }
            Path { p in
                p.move(to: CGPoint(x: 60, y: 34))
                p.addQuadCurve(to: CGPoint(x: 60, y: 15), control: CGPoint(x: 57, y: 24))
            }
            .stroke(dark, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            Leaf().fill(body1).overlay(Leaf().stroke(dark.opacity(0.4), lineWidth: 1))
                .frame(width: 20, height: 13).rotationEffect(.degrees(-24), anchor: .trailing).position(x: 50, y: 13)
            Leaf().fill(body1).overlay(Leaf().stroke(dark.opacity(0.4), lineWidth: 1))
                .frame(width: 20, height: 13).scaleEffect(x: -1).rotationEffect(.degrees(24), anchor: .leading).position(x: 70, y: 11)
            // Body and dial.
            Circle().fill(body1.gradient).frame(width: 92, height: 92).position(x: 60, y: 80)
            Circle().stroke(dark.opacity(0.3), lineWidth: 2).frame(width: 91, height: 91).position(x: 60, y: 80)
            Circle().fill(face).frame(width: 70, height: 70).position(x: 60, y: 80)
            ForEach(0..<4) { i in
                Capsule().fill(body1.opacity(0.7)).frame(width: 3, height: 6).offset(y: -30)
                    .rotationEffect(.degrees(Double(i) * 90)).position(x: 60, y: 80)
            }
            expression
            arm(isNear: true)
        }
    }

    @ViewBuilder
    private var expression: some View {
        // Looks a little to the left, where it points.
        ForEach([44.0, 70.0], id: \.self) { x in
            if mood == .celebrating {
                Smile().stroke(dark, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .scaleEffect(y: -1).frame(width: 12, height: 6).position(x: x, y: 75)
            } else {
                Ellipse().fill(dark)
                    .overlay(Circle().fill(.white).frame(width: 4, height: 4).offset(x: -1.5, y: -3))
                    .frame(width: 10, height: 14)
                    .scaleEffect(y: blink ? 0.1 : 1)
                    .position(x: x, y: 75)
            }
        }
        ForEach([36.0, 80.0], id: \.self) { x in
            Ellipse().fill(Color.pink.opacity(0.4)).frame(width: 9, height: 6).position(x: x, y: 87)
        }
        Smile().stroke(dark, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            .frame(width: mood == .pointing ? 12 : 18, height: mood == .pointing ? 5 : 8)
            .position(x: 57, y: 90)
    }

    /// The near arm waves, points left or goes up; the far one rests or goes up.
    private func arm(isNear: Bool) -> some View {
        let start = CGPoint(x: isNear ? 20 : 100, y: 88)
        let end: CGPoint
        switch (mood, isNear) {
        case (.waving, true): end = CGPoint(x: sway ? 4 : 10, y: 58)
        case (.pointing, true): end = CGPoint(x: sway ? 0 : 5, y: 80)
        case (.celebrating, true): end = CGPoint(x: 8, y: 56)
        case (.happy, true): end = CGPoint(x: 9, y: 102)
        case (.celebrating, false): end = CGPoint(x: 112, y: 56)
        default: end = CGPoint(x: 111, y: 103)
        }
        return ZStack {
            Path { p in p.move(to: start); p.addLine(to: end) }
                .stroke(dark, style: StrokeStyle(lineWidth: 6, lineCap: .round))
            Circle().fill(body1).overlay(Circle().stroke(dark, lineWidth: 2)).frame(width: 13, height: 13).position(end)
        }
    }
}

private struct Bell: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY),
            control1: CGPoint(x: rect.minX, y: rect.minY - rect.height * 0.33),
            control2: CGPoint(x: rect.maxX, y: rect.minY - rect.height * 0.33)
        )
        p.closeSubpath()
        return p
    }
}

private struct Leaf: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.minY))
        return p
    }
}

private struct Smile: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.maxY * 2 - rect.minY))
        return p
    }
}
