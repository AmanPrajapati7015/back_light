import SwiftUI

/// Hue around the circle (clockwise from the right), saturation from the center out.
struct ColorWheel: View {
    @Binding var hue: Double
    @Binding var saturation: Double
    var brightness: Double

    private static let hueStops = stride(from: 0.0, through: 1.0, by: 1.0 / 12).map {
        Color(hue: $0, saturation: 1, brightness: 1)
    }

    var body: some View {
        GeometryReader { geo in
            let radius = min(geo.size.width, geo.size.height) / 2
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let angle = hue * 2 * .pi
            let knob = CGPoint(x: center.x + cos(angle) * saturation * radius,
                               y: center.y + sin(angle) * saturation * radius)

            ZStack {
                Circle().fill(AngularGradient(colors: Self.hueStops, center: .center))
                Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)],
                                             center: .center, startRadius: 0, endRadius: radius))
                Circle().fill(.black.opacity(0.6 * (1 - brightness)))

                Circle()
                    .fill(Color(hue: hue, saturation: saturation, brightness: brightness))
                    .frame(width: 18, height: 18)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                    .shadow(color: .black.opacity(0.35), radius: 2)
                    .position(knob)
            }
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let dx = drag.location.x - center.x
                let dy = drag.location.y - center.y
                var h = atan2(dy, dx) / (2 * .pi)
                if h < 0 { h += 1 }
                hue = h
                saturation = min(1, hypot(dx, dy) / radius)
            })
        }
    }
}
