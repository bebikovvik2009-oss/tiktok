import SwiftUI

struct ShareSheetView: View {
    @EnvironmentObject private var store: TikTokStore
    @Environment(\.dismiss) private var dismiss

    let videoID: UUID
    @State private var sentRecipients: Set<UUID> = []

    private var video: TikTokVideo? {
        store.video(for: videoID)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Send to")
                .font(.system(size: 15, weight: .bold))
                .padding(.top, 14)
                .padding(.bottom, 14)

            // Row 1: Direct Friends Row
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(store.inboxThreads) { thread in
                        let sent = sentRecipients.contains(thread.id)
                        Button {
                            sentRecipients.insert(thread.id)
                            store.sendMessage(to: thread.id, text: "Shared a TikTok from @\(video?.creator.username ?? "creator")")
                            store.showToast("Sent to \(thread.participant.displayName)")
                        } label: {
                            VStack(spacing: 6) {
                                ZStack(alignment: .bottomTrailing) {
                                    CreatorAvatarView(
                                        symbol: thread.participant.avatarSymbol,
                                        colors: thread.participant.avatarColors,
                                        size: 52,
                                        borderWidth: 0
                                    )
                                    if sent {
                                        Circle()
                                            .fill(TikTokTheme.accentCyan)
                                            .frame(width: 20, height: 20)
                                            .overlay(
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 10, weight: .bold))
                                                    .foregroundStyle(.black)
                                            )
                                    }
                                }
                                Text(thread.participant.username)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .frame(width: 62)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
            }
            .padding(.bottom, 16)

            Divider()

            // Row 2: Repost & External Share Destinations
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    shareActionCircle(
                        title: (video?.isReposted ?? false) ? "Unrepost" : "Repost",
                        icon: "arrow.2.squarepath",
                        bg: TikTokTheme.repostYellow,
                        fg: .white
                    ) {
                        store.toggleRepost(videoID: videoID)
                        dismiss()
                    }

                    shareActionCircle(title: "Copy link", icon: "link", bg: Color.blue, fg: .white) {
                        UIPasteboard.general.string = "https://www.tiktok.com/@\(video?.creator.username ?? "tiktok")/video/\(videoID.uuidString.prefix(8))"
                        store.showToast("Link copied")
                        dismiss()
                    }

                    shareActionCircle(title: "Messages", icon: "message.fill", bg: Color.green, fg: .white) {
                        store.showToast("Opening Messages...")
                        dismiss()
                    }

                    shareActionCircle(title: "Telegram", icon: "paperplane.fill", bg: Color.cyan, fg: .white) {
                        store.showToast("Sharing to Telegram...")
                        dismiss()
                    }

                    shareActionCircle(title: "Instagram", icon: "camera.fill", bg: Color.pink, fg: .white) {
                        store.showToast("Sharing to Stories...")
                        dismiss()
                    }

                    shareActionCircle(title: "More", icon: "ellipsis", bg: Color(UIColor.systemGray4), fg: .primary) {
                        store.showToast("System share sheet ready")
                        dismiss()
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }

            Divider()

            // Row 3: TikTok Utility Controls (Clear Display, Speed, Save, Report)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    utilityActionCircle(title: "Save video", icon: "arrow.down.to.line") {
                        Haptics.success()
                        store.showToast("Video saved to Photos")
                        dismiss()
                    }

                    utilityActionCircle(
                        title: store.isClearDisplayMode ? "Show UI" : "Clear display",
                        icon: store.isClearDisplayMode ? "eye" : "eye.slash"
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            store.isClearDisplayMode.toggle()
                        }
                        dismiss()
                    }

                    utilityActionCircle(title: "Speed \(speedLabel)", icon: "gauge.with.dots.needle.67percent") {
                        cyclePlaybackSpeed()
                    }

                    utilityActionCircle(title: "Not interested", icon: "heart.slash") {
                        store.showToast("We'll show fewer videos like this")
                        dismiss()
                    }

                    utilityActionCircle(title: "Duet", icon: "rectangle.split.2x1") {
                        dismiss()
                        store.isCreatePresented = true
                    }

                    utilityActionCircle(title: "Report", icon: "flag") {
                        store.showToast("Thanks for your report")
                        dismiss()
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }

            Divider()

            Button {
                dismiss()
            } label: {
                Text("Cancel")
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
            }
            .buttonStyle(.plain)
        }
        .background(Color(UIColor.systemBackground))
    }

    private var speedLabel: String {
        store.playbackSpeed == 1.0 ? "1x" : String(format: "%.1fx", store.playbackSpeed)
    }

    private func cyclePlaybackSpeed() {
        let speeds: [Double] = [0.5, 1.0, 1.5, 2.0]
        if let idx = speeds.firstIndex(of: store.playbackSpeed) {
            store.playbackSpeed = speeds[(idx + 1) % speeds.count]
        } else {
            store.playbackSpeed = 1.0
        }
        Haptics.selection()
        store.showToast("Playback speed: \(speedLabel)")
    }

    private func shareActionCircle(title: String, icon: String, bg: Color, fg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Circle()
                    .fill(bg)
                    .frame(width: 50, height: 50)
                    .overlay(
                        Image(systemName: icon)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(fg)
                    )
                Text(title)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(width: 64)
        }
        .buttonStyle(.plain)
    }

    private func utilityActionCircle(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Circle()
                    .fill(Color(UIColor.secondarySystemBackground))
                    .frame(width: 50, height: 50)
                    .overlay(
                        Image(systemName: icon)
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(.primary)
                    )
                Text(title)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(width: 68)
        }
        .buttonStyle(.plain)
    }
}
