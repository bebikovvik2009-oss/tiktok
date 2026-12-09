import SwiftUI

struct LiveHubSheetView: View {
    @EnvironmentObject private var store: TikTokStore
    @Environment(\.dismiss) private var dismiss

    @State private var viewerCount: Int = 14_280
    @State private var chatText: String = ""
    @State private var liveMessages: [(user: String, text: String)] = [
        ("sora_visuals", "This night lighting is crazy 🔥"),
        ("dev_nikita", "Greetings from Tokyo!!"),
        ("mika.daily", "Love the new Liquid Glass UI 😍"),
        ("leo.ui", "Drop the LUT preset please 🙏")
    ]

    var body: some View {
        ZStack {
            CinematicFallbackCanvas(
                palette: [
                    Color(red: 0.08, green: 0.02, blue: 0.16),
                    TikTokTheme.accentRed.opacity(0.8),
                    TikTokTheme.accentCyan.opacity(0.65)
                ],
                symbol: "dot.radiowaves.left.and.right",
                tagline: "LIVE BROADCAST",
                isPlaying: true
            )

            VStack(spacing: 0) {
                // Top LIVE Host Bar
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        CreatorAvatarView(
                            symbol: "camera.aperture",
                            colors: [.pink, .purple],
                            size: 34,
                            borderWidth: 1.5,
                            borderColor: TikTokTheme.accentRed
                        )

                        VStack(alignment: .leading, spacing: 1) {
                            Text("kaito.frames")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                            Text("28.4K likes")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.white.opacity(0.75))
                        }

                        Text("Follow")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(TikTokTheme.accentRed, in: Capsule())
                    }
                    .padding(4)
                    .padding(.trailing, 4)
                    .background(Color.black.opacity(0.38), in: Capsule())

                    Spacer()

                    HStack(spacing: 4) {
                        Image(systemName: "person.fill")
                            .font(.system(size: 10.5))
                        Text(viewerCount.tiktokFormatted)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.38), in: Capsule())

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Color.black.opacity(0.38), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)

                Spacer()

                // Live Chat Overlay
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(liveMessages.suffix(5).enumerated()), id: \.offset) { _, msg in
                        HStack(alignment: .top, spacing: 6) {
                            Text(msg.user)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(TikTokTheme.accentCyan)
                            Text(msg.text)
                                .font(.system(size: 13))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.36), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.bottom, 12)

                // Live Input + Gift + Like
                HStack(spacing: 10) {
                    TextField("Add comment...", text: $chatText)
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.42), in: Capsule())
                        .submitLabel(.send)
                        .onSubmit {
                            let trimmed = chatText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            liveMessages.append((store.currentUser.username, trimmed))
                            chatText = ""
                        }

                    Button {
                        Haptics.medium()
                        liveMessages.append((store.currentUser.username, "sent a Rose 🌹"))
                    } label: {
                        Image(systemName: "gift.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.pink)
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.42), in: Circle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        Haptics.light()
                        viewerCount += 1
                    } label: {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(TikTokTheme.accentRed)
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.42), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 20)
            }
        }
    }
}
