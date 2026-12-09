import Combine
import SwiftUI

struct FloatingHeart: Identifiable {
    let id = UUID()
    let position: CGPoint
    let angle: Double
    let scale: CGFloat
}

struct VideoCardView: View {
    @EnvironmentObject private var store: TikTokStore

    let video: TikTokVideo
    let isActive: Bool
    var bottomInset: CGFloat = 92

    @StateObject private var playerController: LoopingPlayerController
    @State private var isManuallyPaused: Bool = false
    @State private var isSpeedBoosted2x: Bool = false
    @State private var isCaptionExpanded: Bool = false
    @State private var isScrubbing: Bool = false
    @State private var scrubFraction: Double = 0
    @State private var fallbackProgress: Double = 0
    @State private var floatingHearts: [FloatingHeart] = []
    @State private var likeBounce: Bool = false
    @State private var bookmarkBounce: Bool = false
    @State private var discRotation: Double = 0
    @State private var followJustTapped: Bool = false

    private let progressTimer = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    init(video: TikTokVideo, isActive: Bool, bottomInset: CGFloat = 92) {
        self.video = video
        self.isActive = isActive
        self.bottomInset = bottomInset
        _playerController = StateObject(
            wrappedValue: LoopingPlayerController(url: video.videoURL, fallbackDuration: video.duration)
        )
    }

    private var shouldPlay: Bool {
        isActive && !isManuallyPaused && !store.isCreatePresented && !store.isSearchPresented
    }

    private var effectivePlaybackRate: Double {
        isSpeedBoosted2x ? 2.0 : store.playbackSpeed
    }

    private var displayedProgress: Double {
        if isScrubbing { return scrubFraction }
        if playerController.isReadyToPlay {
            return min(max(playerController.currentTime / max(playerController.duration, 1), 0), 1)
        }
        return fallbackProgress
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // 1. Live Motion Backdrop + Streaming AVPlayer
                CinematicFallbackCanvas(
                    palette: video.backdropPalette,
                    symbol: video.visualMotifSymbol,
                    tagline: video.visualTagline,
                    isPlaying: shouldPlay
                )

                AVPlayerSurfaceView(player: playerController.player)
                    .opacity(playerController.isReadyToPlay ? 1 : 0)
                    .animation(.easeIn(duration: 0.25), value: playerController.isReadyToPlay)

                // 2. Subtle Top & Bottom Cinematic Readability Scrims (exact TikTok gradient balance)
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color.black.opacity(0.45), Color.black.opacity(0.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 130)

                    Spacer()

                    LinearGradient(
                        colors: [Color.black.opacity(0.0), Color.black.opacity(0.55), Color.black.opacity(0.76)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 290)
                }
                .allowsHitTesting(false)

                // 3. Gesture Capture Layer (Single Tap Pause, Double Tap Heart, Long Press Options)
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { location in
                        spawnHeart(at: location)
                        store.toggleLike(videoID: video.id, forceLike: true)
                    }
                    .onTapGesture(count: 1) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            isManuallyPaused.toggle()
                        }
                        Haptics.light()
                    }
                    .onLongPressGesture(minimumDuration: 0.42) {
                        Haptics.medium()
                        store.activeShareVideoID = video.id
                    }

                // 4. Right-Edge 2x Speed Press-and-Hold Strip (exact TikTok 2x speed gesture)
                HStack {
                    Spacer()
                    Color.clear
                        .frame(width: 44)
                        .contentShape(Rectangle())
                        .onLongPressGesture(minimumDuration: 0.28, pressing: { pressing in
                            withAnimation(.easeInOut(duration: 0.15)) {
                                isSpeedBoosted2x = pressing
                            }
                            if pressing { Haptics.light() }
                        }, perform: {})
                }
                .padding(.top, 110)
                .padding(.bottom, 340)

                // 5. Center Pause Icon
                if isManuallyPaused {
                    Image(systemName: "play.fill")
                        .font(.system(size: 64, weight: .bold))
                        .foregroundStyle(.white.opacity(0.68))
                        .shadow(color: .black.opacity(0.35), radius: 14)
                        .transition(.scale(scale: 0.72).combined(with: .opacity))
                        .allowsHitTesting(false)
                }

                // 6. Floating Double-Tap Hearts
                ForEach(floatingHearts) { heart in
                    FloatingHeartBurstView(heart: heart)
                }
                .allowsHitTesting(false)

                // 7. 2x Speed Pill Indicator
                if isSpeedBoosted2x {
                    VStack {
                        HStack(spacing: 5) {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 11, weight: .bold))
                            Text("Speed: 2x")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .environment(\.colorScheme, .dark)
                        .padding(.top, geo.safeAreaInsets.top + 56)
                        Spacer()
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    .allowsHitTesting(false)
                }

                // 8. Main Overlay UI (Hidden in Clear Display Mode)
                if !store.isClearDisplayMode {
                    VStack(spacing: 0) {
                        Spacer()

                        HStack(alignment: .bottom, spacing: 12) {
                            bottomLeftMetadata
                                .frame(maxWidth: .infinity, alignment: .leading)

                            rightActionRail
                        }
                        .padding(.leading, 14)
                        .padding(.trailing, 10)
                        .padding(.bottom, 12)

                        // Interactive Scrubber Bar right above the Liquid Glass Tab Bar
                        videoScrubberBar
                            .padding(.horizontal, 16)
                            .padding(.bottom, bottomInset)
                    }
                    .transition(.opacity)
                } else {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                    store.isClearDisplayMode = false
                                }
                            } label: {
                                Label("Clear display off", systemImage: "eye")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .environment(\.colorScheme, .dark)
                            }
                        }
                        .padding(.trailing, 16)
                        .padding(.bottom, bottomInset + 10)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .onAppear {
            syncPlayback()
            startDiscAnimationIfNeeded()
        }
        .onDisappear {
            playerController.updatePlayback(isPlaying: false, rate: 1.0)
        }
        .onChange(of: shouldPlay) { _, _ in
            syncPlayback()
        }
        .onChange(of: effectivePlaybackRate) { _, _ in
            syncPlayback()
        }
        .onReceive(progressTimer) { _ in
            guard shouldPlay, !isScrubbing else { return }
            if !playerController.isReadyToPlay {
                let step = (0.1 * effectivePlaybackRate) / max(video.duration, 1)
                fallbackProgress = (fallbackProgress + step).truncatingRemainder(dividingBy: 1.0)
            }
            discRotation = (discRotation + 2.2 * effectivePlaybackRate).truncatingRemainder(dividingBy: 360)
        }
    }

    // MARK: - Bottom Left Metadata (1:1 TikTok Layout)

    private var bottomLeftMetadata: some View {
        VStack(alignment: .leading, spacing: 7) {
            // Optional Location / CapCut Anchor Chip
            if let location = video.locationTag {
                HStack(spacing: 4) {
                    Image(systemName: "mappin.and.ellipse")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(TikTokTheme.accentCyan)
                    Text(location)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.94))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.36), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else if let template = video.capCutTemplate {
                HStack(spacing: 4) {
                    Image(systemName: "scissors")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                    Text(template)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.94))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.36), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            // Creator Username + Verified Badge
            HStack(spacing: 5) {
                Text(video.creator.username)
                    .font(.system(size: 16.5, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 1)

                if video.creator.isVerified {
                    VerifiedBadge(size: 13.5)
                }

                if video.isReposted {
                    Text("• Reposted")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.16), in: Capsule())
                }
            }

            // Caption + Hashtags with Expandable Toggle
            VStack(alignment: .leading, spacing: 2) {
                let fullCaption = video.caption + " " + video.hashtags.joined(separator: " ")
                Text(formattedCaption(caption: video.caption, hashtags: video.hashtags))
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(isCaptionExpanded ? 8 : 2)
                    .shadow(color: .black.opacity(0.38), radius: 2, y: 1)

                if fullCaption.count > 78 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isCaptionExpanded.toggle()
                        }
                    } label: {
                        Text(isCaptionExpanded ? "less" : "more")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Sound Marquee Row
            HStack(spacing: 6) {
                Image(systemName: "music.note")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(.white)

                MarqueeText(
                    text: video.soundTitle,
                    font: .system(size: 13.5, weight: .medium)
                )
                .foregroundStyle(.white.opacity(0.94))
                .frame(maxWidth: 210)
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Right-Side Action Rail (1:1 TikTok Proportions)

    private var rightActionRail: some View {
        VStack(spacing: 18) {
            // Creator Avatar + Red Follow "+" Badge
            ZStack(alignment: .bottom) {
                CreatorAvatarView(
                    symbol: video.creator.avatarSymbol,
                    colors: video.creator.avatarColors,
                    size: 48,
                    borderWidth: 1.8,
                    borderColor: .white,
                    showLiveRing: video.creator.isLive
                )

                if !video.creator.isFollowing || followJustTapped {
                    Button {
                        followJustTapped = true
                        store.toggleFollow(creatorUsername: video.creator.username)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                            withAnimation(.easeOut(duration: 0.22)) {
                                followJustTapped = false
                            }
                        }
                    } label: {
                        Circle()
                            .fill(video.creator.isFollowing ? Color.white : TikTokTheme.accentRed)
                            .frame(width: 21, height: 21)
                            .overlay(
                                Image(systemName: video.creator.isFollowing ? "checkmark" : "plus")
                                    .font(.system(size: 10.5, weight: .black))
                                    .foregroundStyle(video.creator.isFollowing ? TikTokTheme.accentRed : .white)
                            )
                            .shadow(color: .black.opacity(0.3), radius: 3)
                    }
                    .offset(y: 9)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.bottom, 6)

            // Heart Like
            actionButton(
                systemName: "heart.fill",
                count: video.likeCount.tiktokFormatted,
                tint: video.isLiked ? TikTokTheme.accentRed : .white,
                scale: likeBounce ? 1.28 : 1.0
            ) {
                store.toggleLike(videoID: video.id)
                withAnimation(.spring(response: 0.25, dampingFraction: 0.45)) {
                    likeBounce = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) {
                        likeBounce = false
                    }
                }
            }

            // Comment
            actionButton(
                systemName: "ellipsis.bubble.fill",
                count: video.commentCount.tiktokFormatted,
                tint: .white
            ) {
                Haptics.light()
                store.activeCommentVideoID = video.id
            }

            // Bookmark / Favorite
            actionButton(
                systemName: "bookmark.fill",
                count: video.bookmarkCount.tiktokFormatted,
                tint: video.isBookmarked ? TikTokTheme.bookmarkGold : .white,
                scale: bookmarkBounce ? 1.24 : 1.0
            ) {
                store.toggleBookmark(videoID: video.id)
                withAnimation(.spring(response: 0.25, dampingFraction: 0.5)) {
                    bookmarkBounce = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                        bookmarkBounce = false
                    }
                }
            }

            // Share
            actionButton(
                systemName: "arrowshape.turn.up.right.fill",
                count: video.shareCount.tiktokFormatted,
                tint: .white
            ) {
                Haptics.light()
                store.activeShareVideoID = video.id
            }

            // Spinning Vinyl Sound Disc
            spinningMusicDisc
                .padding(.top, 2)
        }
        .frame(width: 54)
    }

    private func actionButton(
        systemName: String,
        count: String,
        tint: Color,
        scale: CGFloat = 1.0,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemName)
                    .font(.system(size: 31, weight: .semibold))
                    .foregroundStyle(tint)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                    .scaleEffect(scale)

                Text(count)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
            }
        }
        .buttonStyle(.plain)
    }

    private var spinningMusicDisc: some View {
        ZStack {
            // Outer dark vinyl ring
            Circle()
                .fill(
                    AngularGradient(
                        colors: [
                            Color(white: 0.12),
                            Color(white: 0.28),
                            Color(white: 0.10),
                            Color(white: 0.26),
                            Color(white: 0.12)
                        ],
                        center: .center
                    )
                )
                .frame(width: 46, height: 46)
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                )

            // Center album art
            Circle()
                .fill(
                    LinearGradient(
                        colors: video.creator.avatarColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 24, height: 24)
                .overlay(
                    Image(systemName: video.creator.avatarSymbol)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                )
        }
        .rotationEffect(.degrees(discRotation))
        .shadow(color: .black.opacity(0.4), radius: 4)
        .onTapGesture {
            Haptics.light()
            store.showToast("Sound: \(video.soundTitle)")
        }
    }

    // MARK: - Interactive Bottom Scrubber

    private var videoScrubberBar: some View {
        VStack(spacing: 4) {
            if isScrubbing {
                HStack(spacing: 4) {
                    Text(formatTime(scrubFraction * playerController.duration))
                        .foregroundStyle(.white)
                    Text("/")
                        .foregroundStyle(.white.opacity(0.55))
                    Text(formatTime(playerController.duration))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .padding(.bottom, 4)
                .transition(.opacity)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(isScrubbing ? 0.34 : 0.22))
                        .frame(height: isScrubbing ? 5 : 2.2)

                    Capsule()
                        .fill(Color.white.opacity(isScrubbing ? 0.98 : 0.78))
                        .frame(width: max(geo.size.width * displayedProgress, 0), height: isScrubbing ? 5 : 2.2)

                    if isScrubbing {
                        Circle()
                            .fill(.white)
                            .frame(width: 12, height: 12)
                            .shadow(color: .black.opacity(0.4), radius: 3)
                            .offset(x: max(geo.size.width * displayedProgress - 6, 0))
                    }
                }
                .frame(maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !isScrubbing {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    isScrubbing = true
                                }
                                Haptics.light()
                            }
                            let frac = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                            scrubFraction = frac
                        }
                        .onEnded { value in
                            let frac = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                            playerController.seek(to: frac)
                            fallbackProgress = frac
                            withAnimation(.easeOut(duration: 0.18)) {
                                isScrubbing = false
                            }
                        }
                )
            }
            .frame(height: 16)
        }
    }

    // MARK: - Helpers

    private func syncPlayback() {
        playerController.updatePlayback(isPlaying: shouldPlay, rate: effectivePlaybackRate)
    }

    private func startDiscAnimationIfNeeded() {
        discRotation = Double.random(in: 0..<360)
    }

    private func spawnHeart(at point: CGPoint) {
        let heart = FloatingHeart(
            position: point,
            angle: Double.random(in: -22...22),
            scale: CGFloat.random(in: 0.92...1.22)
        )
        floatingHearts.append(heart)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
            floatingHearts.removeAll { $0.id == heart.id }
        }
    }

    private func formattedCaption(caption: String, hashtags: [String]) -> AttributedString {
        var result = AttributedString(caption)
        if !hashtags.isEmpty {
            var tags = AttributedString(" " + hashtags.joined(separator: " "))
            tags.font = .system(size: 14, weight: .bold)
            result.append(tags)
        }
        return result
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(Int(seconds.rounded()), 0)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

private struct FloatingHeartBurstView: View {
    let heart: FloatingHeart
    @State private var animate = false

    var body: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: 86, weight: .bold))
            .foregroundStyle(
                LinearGradient(
                    colors: [TikTokTheme.accentRed, Color(red: 1.0, green: 0.36, blue: 0.56)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .shadow(color: TikTokTheme.accentRed.opacity(0.45), radius: 14)
            .rotationEffect(.degrees(heart.angle))
            .scaleEffect(animate ? heart.scale * 1.38 : 0.45)
            .opacity(animate ? 0.0 : 0.96)
            .offset(y: animate ? -72 : 0)
            .position(heart.position)
            .onAppear {
                withAnimation(.easeOut(duration: 0.78)) {
                    animate = true
                }
            }
    }
}
