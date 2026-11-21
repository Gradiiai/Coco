import SwiftUI

/// The theme's light animated layer over the open notch (Settings → Appearance → Theme):
/// drifting leaves (Nature), flickering diyas and sparkles (Diwali), snow (Christmas),
/// confetti (New Year). Drawn in code, never hit-tested, and paused whenever the notch is
/// closed so a hidden island stays at 0 % CPU.
struct ThemeLayer: View {
    let active: Bool
    @AppStorage(Theme.key) private var stored: String = Theme.classic.rawValue

    private var theme: Theme { Theme.resolved(Theme(rawValue: stored) ?? .classic) }

    var body: some View {
        if theme == .classic {
            Color.clear
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Canvas { ctx, size in
                    switch theme {
                    case .nature:    Self.drawNature(&ctx, size, t)
                    case .diwali:    Self.drawDiwali(&ctx, size, t)
                    case .christmas: Self.drawSnow(&ctx, size, t)
                    case .newYear:   Self.drawConfetti(&ctx, size, t)
                    case .classic, .auto: break
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

    /// A stable pseudo-random number in 0..<1 for particle `i`, salt `k`.
    private static func rnd(_ i: Int, _ k: Int) -> Double {
        let x = sin(Double(i) * 12.9898 + Double(k) * 78.233) * 43758.5453
        return x - x.rounded(.down)
    }

    private static func drawNature(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
            Gradient(colors: [.clear, Color(hex: "#14532D").opacity(0.28)]),
            startPoint: CGPoint(x: 0, y: size.height * 0.4), endPoint: CGPoint(x: 0, y: size.height)))
        let greens = [Color(hex: "#4ADE80"), Color(hex: "#86EFAC"), Color(hex: "#A3E635"), Color(hex: "#FACC15")]
        for i in 0..<10 {
            let speed = 10 + rnd(i, 1) * 14
            let y = (rnd(i, 2) * size.height + t * speed).truncatingRemainder(dividingBy: size.height + 20) - 10
            let x = rnd(i, 3) * size.width + sin(t * 0.8 + Double(i)) * 14
            var leaf = ctx
            leaf.translateBy(x: x, y: y)
            leaf.rotate(by: .radians(t * 0.9 + Double(i)))
            leaf.opacity = 0.45
            leaf.fill(Path(ellipseIn: CGRect(x: -5, y: -2.2, width: 10, height: 4.4)), with: .color(greens[i % greens.count]))
        }
    }

    private static func drawDiwali(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
            Gradient(colors: [.clear, Color(hex: "#9A3412").opacity(0.30)]),
            startPoint: CGPoint(x: 0, y: size.height * 0.45), endPoint: CGPoint(x: 0, y: size.height)))
        // A row of diyas along the bottom edge, each flame flickering on its own.
        let count = max(4, Int(size.width / 90))
        for i in 0..<count {
            let x = (Double(i) + 0.5) * size.width / Double(count)
            let y = size.height - 9
            ctx.fill(Path(ellipseIn: CGRect(x: x - 7, y: y - 2, width: 14, height: 6)), with: .color(Color(hex: "#B45309").opacity(0.8)))
            let flicker = 0.8 + 0.2 * sin(t * 9 + Double(i) * 2.1) + 0.1 * sin(t * 23 + Double(i))
            let fh = 7 * flicker
            var glow = ctx
            glow.opacity = 0.35 * flicker
            glow.fill(Path(ellipseIn: CGRect(x: x - 12, y: y - fh - 10, width: 24, height: 22)), with: .radialGradient(
                Gradient(colors: [Color(hex: "#FDE68A"), .clear]), center: CGPoint(x: x, y: y - fh / 2),
                startRadius: 0, endRadius: 12))
            ctx.fill(Path(ellipseIn: CGRect(x: x - 2.2, y: y - fh, width: 4.4, height: fh)), with: .color(Color(hex: "#FBBF24")))
        }
        // Gold sparkles twinkling across the card.
        for i in 0..<14 {
            let tw = max(0, sin(t * (1.2 + rnd(i, 4)) + rnd(i, 5) * 6.28))
            guard tw > 0.05 else { continue }
            let x = rnd(i, 6) * size.width, y = rnd(i, 7) * size.height * 0.8
            let r = 1.2 + tw * 1.4
            var s = ctx
            s.opacity = 0.55 * tw
            s.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(Color(hex: "#FCD34D")))
        }
    }

    private static func drawSnow(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        for i in 0..<28 {
            let speed = 12 + rnd(i, 1) * 20
            let y = (rnd(i, 2) * size.height + t * speed).truncatingRemainder(dividingBy: size.height + 10) - 5
            let x = rnd(i, 3) * size.width + sin(t * 0.7 + Double(i)) * 8
            let r = 0.9 + rnd(i, 4) * 1.6
            var flake = ctx
            flake.opacity = 0.35 + rnd(i, 5) * 0.35
            flake.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(.white))
        }
    }

    private static func drawConfetti(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let colors = [Color(hex: "#F472B6"), Color(hex: "#60A5FA"), Color(hex: "#FACC15"), Color(hex: "#4ADE80"), Color(hex: "#C084FC")]
        for i in 0..<22 {
            let speed = 16 + rnd(i, 1) * 22
            let y = (rnd(i, 2) * size.height + t * speed).truncatingRemainder(dividingBy: size.height + 12) - 6
            let x = rnd(i, 3) * size.width + sin(t * 1.4 + Double(i)) * 10
            var piece = ctx
            piece.translateBy(x: x, y: y)
            piece.rotate(by: .radians(t * (2 + rnd(i, 4) * 3) + Double(i)))
            piece.scaleBy(x: cos(t * 3 + Double(i)), y: 1)   // a flat piece turning over
            piece.opacity = 0.6
            piece.fill(Path(CGRect(x: -2.5, y: -1.2, width: 5, height: 2.4)), with: .color(colors[i % colors.count]))
        }
    }
}
