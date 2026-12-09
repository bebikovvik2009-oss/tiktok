import SwiftUI

struct CreatorAvatarView: View {
    let symbol: String
    let colors: [Color]
    var size: CGFloat = 46
    var borderWidth: CGFloat = 1.5
    var borderColor: Color = .white
    var showLiveRing: Bool = false

    var body: some View {
        ZStack {
            if showLiveRing {
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [TikTokTheme.accentRed, Color.pink, Color.orange],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 2.5
                    )
                    .frame(width: size + 7, height: size + 7)
            }

            Circle()
                .fill(
                    LinearGradient(
                        colors: colors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.94))
                )
                .overlay(
                    Circle()
                        .strokeBorder(borderColor, lineWidth: borderWidth)
                )
        }
    }
}

struct VerifiedBadge: View {
    var size: CGFloat = 13

    var body: some View {
        Image(systemName: "checkmark.seal.fill")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(TikTokTheme.verifiedBlue)
    }
}

struct MarqueeText: View {
    let text: String
    let font: Font

    @State private var animate = false

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 36) {
                Text(text)
                    .font(font)
                    .fixedSize()
                Text(text)
                    .font(font)
                    .fixedSize()
            }
            .offset(x: animate ? -max(geo.size.width * 0.85, 160) : 0)
            .onAppear {
                withAnimation(.linear(duration: 9.0).repeatForever(autoreverses: false)) {
                    animate = true
                }
            }
        }
        .frame(height: 18)
        .clipped()
    }
}
