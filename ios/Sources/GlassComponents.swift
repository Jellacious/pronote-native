import SwiftUI
import UIKit

/// Fond ambiant discret inspiré de Papillon pour faire ressortir les cartes en verre.
struct AmbientBackground: View {
    @AppStorage("glassBackgroundEnabled") private var glassEnabled: Bool = true

    var body: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground)
            if glassEnabled {
                RadialGradient(
                    colors: [Color.accentColor.opacity(0.12), Color.clear],
                    center: .topLeading,
                    startRadius: 20,
                    endRadius: 520
                )
                RadialGradient(
                    colors: [Color.indigo.opacity(0.08), Color.clear],
                    center: .bottomTrailing,
                    startRadius: 20,
                    endRadius: 480
                )
            }
        }
        .ignoresSafeArea()
    }
}

/// Carte Liquid Glass (iOS 26+) avec fallback sobre et performant sur iOS 17–18.
struct GlassCard<Content: View>: View {
    let cornerRadius: CGFloat
    let padding: CGFloat
    let content: Content

    init(cornerRadius: CGFloat = 16, padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        if #available(iOS 26.0, *) {
            content
                .padding(padding)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            content
                .padding(padding)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground).opacity(0.92),
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.22), .white.opacity(0.04)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
        }
    }
}

/// Badge d'icône coloré style Papillon / Réglages iOS.
struct SectionIconBadge: View {
    let systemImage: String
    let color: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(
                LinearGradient(
                    colors: [color, color.opacity(0.75)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
    }
}
