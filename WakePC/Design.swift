import SwiftUI

// MARK: - Liquid Glass (iOS 26) avec repli pour iOS 17-18

extension View {
    /// Panneau en verre (Liquid Glass sur iOS 26, matériau flou avant).
    @ViewBuilder
    func glassPanel(cornerRadius: CGFloat = 24, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(
                Glass.regular.tint(tint).interactive(interactive),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
        } else {
            self
                .background {
                    ZStack {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(.ultraThinMaterial)
                        if let tint {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(tint)
                        }
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                }
        }
    }

    /// Cercle en verre.
    @ViewBuilder
    func glassCircle(tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(Glass.regular.tint(tint).interactive(interactive), in: Circle())
        } else {
            self
                .background {
                    ZStack {
                        Circle().fill(.ultraThinMaterial)
                        if let tint { Circle().fill(tint) }
                    }
                }
                .overlay { Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1) }
        }
    }

    /// Style de bouton en verre.
    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent)
            } else {
                self.buttonStyle(.bordered)
            }
        }
    }
}

/// Regroupe des éléments en verre pour qu'ils fusionnent (GlassEffectContainer sur iOS 26).
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

// MARK: - Fond animé selon l'état du PC

struct Backdrop: View {
    let state: PCViewModel.PCState

    @State private var from: [Color]
    @State private var to: [Color]
    @State private var changedAt = Date()

    init(state: PCViewModel.PCState) {
        self.state = state
        let palette = Backdrop.palette(for: state)
        _from = State(initialValue: palette)
        _to = State(initialValue: palette)
    }

    var body: some View {
        Group {
            if #available(iOS 18, *) {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let progress = min(max(context.date.timeIntervalSince(changedAt) / 1.2, 0), 1)
                    MeshGradient(
                        width: 3,
                        height: 3,
                        points: Backdrop.points(at: t),
                        colors: Backdrop.blend(from, to, progress)
                    )
                }
            } else {
                LinearGradient(colors: [to[0], to[4], to[8]], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .animation(.easeInOut(duration: 1.0), value: state)
            }
        }
        .overlay(Color.black.opacity(0.25))
        .onChange(of: state) { _, newState in
            let now = Date()
            let progress = min(max(now.timeIntervalSince(changedAt) / 1.2, 0), 1)
            from = Backdrop.blend(from, to, progress)
            to = Backdrop.palette(for: newState)
            changedAt = now
        }
    }

    private static func blend(_ a: [Color], _ b: [Color], _ progress: Double) -> [Color] {
        guard progress < 1 else { return b }
        guard progress > 0 else { return a }
        if #available(iOS 18, *) {
            return zip(a, b).map { $0.mix(with: $1, by: progress) }
        }
        return b
    }

    /// Points de la grille 3×3, les points intérieurs bougent doucement.
    private static func points(at t: TimeInterval) -> [SIMD2<Float>] {
        func wave(_ speed: Double, _ phase: Double, _ amp: Double) -> Float {
            Float(sin(t * speed + phase) * amp)
        }
        func p(_ x: Float, _ y: Float) -> SIMD2<Float> { SIMD2<Float>(x, y) }
        let topX: Float = 0.5 + wave(0.31, 0, 0.12)
        let leftY: Float = 0.5 + wave(0.27, 1.3, 0.10)
        let midX: Float = 0.5 + wave(0.23, 2.1, 0.14)
        let midY: Float = 0.5 + wave(0.29, 0.4, 0.12)
        let rightY: Float = 0.5 + wave(0.33, 2.7, 0.10)
        let bottomX: Float = 0.5 + wave(0.25, 1.9, 0.12)
        return [
            p(0, 0), p(topX, 0), p(1, 0),
            p(0, leftY), p(midX, midY), p(1, rightY),
            p(0, 1), p(bottomX, 1), p(1, 1),
        ]
    }

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color {
        Color(red: r / 255, green: g / 255, blue: b / 255)
    }

    static func palette(for state: PCViewModel.PCState) -> [Color] {
        switch state {
        case .online:
            return [
                rgb(6, 30, 28), rgb(8, 70, 58), rgb(5, 24, 30),
                rgb(10, 52, 60), rgb(16, 110, 88), rgb(6, 40, 52),
                rgb(4, 18, 22), rgb(9, 60, 64), rgb(3, 14, 20),
            ]
        case .waking:
            return [
                rgb(40, 20, 6), rgb(120, 62, 10), rgb(34, 16, 8),
                rgb(70, 34, 10), rgb(170, 92, 18), rgb(60, 26, 12),
                rgb(24, 12, 6), rgb(90, 44, 12), rgb(18, 10, 6),
            ]
        case .stopping:
            return [
                rgb(36, 10, 8), rgb(110, 38, 20), rgb(30, 10, 12),
                rgb(64, 20, 14), rgb(150, 54, 28), rgb(52, 14, 18),
                rgb(20, 8, 8), rgb(80, 28, 18), rgb(16, 6, 8),
            ]
        case .offline, .unknown:
            return [
                rgb(8, 10, 30), rgb(28, 24, 76), rgb(12, 10, 34),
                rgb(18, 20, 58), rgb(52, 34, 110), rgb(16, 12, 46),
                rgb(6, 8, 22), rgb(30, 22, 70), rgb(5, 6, 18),
            ]
        }
    }
}
