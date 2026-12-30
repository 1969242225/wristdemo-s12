import SwiftUI

enum StarTheme {
    static let accent = Color(red: 0.62, green: 0.67, blue: 1)
    static let ink = Color(red: 0.03, green: 0.04, blue: 0.09)
    static let panel = Color(red: 0.08, green: 0.10, blue: 0.16)
    static let message = Color(red: 0.11, green: 0.15, blue: 0.28)
    static let line = Color(red: 0.29, green: 0.33, blue: 0.50)
    static let muted = Color(red: 0.70, green: 0.73, blue: 0.84)
}

struct OrbitMark: View {
    var voice = false
    var active = false

    var body: some View {
        GeometryReader { g in
            let size = min(g.size.width, g.size.height)
            let dot = max(2, size * 0.07)
            ZStack {
                Circle().strokeBorder(StarTheme.line, lineWidth: max(1, size * 0.018))
                Circle().strokeBorder(StarTheme.accent, lineWidth: max(1.4, size * 0.038))
                    .padding(size * 0.12)
                if voice {
                    Image(systemName: "waveform")
                        .font(.system(size: size * 0.43, weight: .semibold))
                        .foregroundStyle(StarTheme.accent)
                        .symbolEffect(.variableColor, isActive: active)
                } else {
                    Circle().fill(StarTheme.accent).frame(width: size * 0.19, height: size * 0.19)
                }
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(StarTheme.accent)
                        .frame(width: dot, height: dot)
                        .offset(x: size * 0.46)
                        .rotationEffect(.degrees(Double(i * 120 + 30)))
                }
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}
