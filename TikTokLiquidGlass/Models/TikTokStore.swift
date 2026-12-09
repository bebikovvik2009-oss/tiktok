import Foundation
import SwiftUI

@MainActor
final class TikTokStore: ObservableObject {
    @Published var selectedTab: AppTab = .home
    @Published var selectedFeedCategory: HomeFeedCategory = .forYou
    @Published var videos: [TikTokVideo]
    @Published var currentUser: UserProfile
    @Published var inboxThreads: [InboxThread]
    @Published var activities: [ActivityNotification]

    @Published var isCreatePresented: Bool = false
    @Published var isSearchPresented: Bool = false
    @Published var isLiveHubPresented: Bool = false
    @Published var activeCommentVideoID: UUID?
    @Published var activeShareVideoID: UUID?
    @Published var isClearDisplayMode: Bool = false
    @Published var playbackSpeed: Double = 1.0
    @Published var toastMessage: String?

    @Published var recentSearches: [String] = [
        "liquid glass ios 26",
        "tokyo night cinematography",
        "swiftui animations",
        "espresso latte art",
        "formula 1 highlights"
    ]

    let trendingSearches: [(title: String, badge: String?, count: String)] = [
        ("iOS 26 Liquid Glass UI", "Hot", "18.4M"),
        ("Tokyo rain 4K POV", "New", "9.2M"),
        ("Matcha cloud recipe", "Hot", "6.7M"),
        ("Minimalist desk setup 2026", nil, "4.1M"),
        ("Midnight drift Shibuya", "Hot", "14.8M"),
        ("Acoustic guitar loop", nil, "3.3M"),
        ("Street food Seoul night market", "New", "11.5M"),
        ("Cat reacts to laser pointer", nil, "22.1M")
    ]

    init() {
        self.currentUser = UserProfile(
            displayName: "Alex Rivera",
            username: "alexrivera",
            bio: "iOS & SwiftUI craft ✨\nBuilding smooth mobile interfaces\n📍 San Francisco / Tokyo",
            link: "github.com/alexrivera",
            followingCount: 184,
            followerCount: 48_900,
            likeCount: 1_240_000,
            avatarSymbol: "sparkles",
            avatarColors: [Color(red: 0.14, green: 0.78, blue: 0.94), Color(red: 0.48, green: 0.25, blue: 0.96)]
        )

        let creators: [Creator] = [
            Creator(
                username: "kaito.frames",
                displayName: "Kaito Frames",
                isVerified: true,
                avatarSymbol: "camera.aperture",
                avatarColors: [Color(red: 0.98, green: 0.22, blue: 0.45), Color(red: 0.30, green: 0.12, blue: 0.65)],
                bio: "Anamorphic night visuals • Shot on iPhone",
                isFollowing: false,
                isFriend: false,
                isLive: true,
                followerCount: 1_840_000,
                totalLikes: 48_200_000
            ),
            Creator(
                username: "maya.brew",
                displayName: "Maya Coffee Lab",
                isVerified: true,
                avatarSymbol: "cup.and.saucer.fill",
                avatarColors: [Color(red: 0.88, green: 0.56, blue: 0.22), Color(red: 0.42, green: 0.22, blue: 0.12)],
                bio: "Slow morning espresso rituals ☕️",
                isFollowing: true,
                isFriend: true,
                followerCount: 642_000,
                totalLikes: 19_400_000
            ),
            Creator(
                username: "design.by.leo",
                displayName: "Leo Interfaces",
                isVerified: true,
                avatarSymbol: "wand.and.stars",
                avatarColors: [Color(red: 0.12, green: 0.85, blue: 0.82), Color(red: 0.12, green: 0.34, blue: 0.92)],
                bio: "iOS 26 Liquid Glass & motion craft",
                isFollowing: true,
                isFriend: true,
                followerCount: 915_000,
                totalLikes: 26_100_000
            ),
            Creator(
                username: "seoul.bites",
                displayName: "Seoul Night Bites",
                isVerified: false,
                avatarSymbol: "flame.fill",
                avatarColors: [Color(red: 1.0, green: 0.38, blue: 0.18), Color(red: 0.78, green: 0.10, blue: 0.28)],
                bio: "Finding the best 2AM street food 🍜",
                isFollowing: false,
                isFriend: false,
                followerCount: 389_000,
                totalLikes: 8_900_000
            ),
            Creator(
                username: "nina.synth",
                displayName: "Nina Synthwave",
                isVerified: true,
                avatarSymbol: "waveform",
                avatarColors: [Color(red: 0.65, green: 0.20, blue: 0.95), Color(red: 0.95, green: 0.25, blue: 0.68)],
                bio: "Analog synths + midnight beats 🎹",
                isFollowing: true,
                isFriend: true,
                isLive: true,
                followerCount: 1_120_000,
                totalLikes: 31_700_000
            ),
            Creator(
                username: "alpine.pov",
                displayName: "Alpine POV",
                isVerified: false,
                avatarSymbol: "mountain.2.fill",
                avatarColors: [Color(red: 0.14, green: 0.58, blue: 0.85), Color(red: 0.08, green: 0.22, blue: 0.44)],
                bio: "Dolomites & Swiss Alps sunrise runs 🏔️",
                isFollowing: false,
                isFriend: false,
                followerCount: 520_000,
                totalLikes: 12_300_000
            )
        ]

        let sampleComments1: [VideoComment] = [
            VideoComment(
                authorUsername: "sora_visuals",
                authorAvatarColors: [.cyan, .blue],
                authorSymbol: "sparkles",
                text: "The reflection off the wet asphalt in Shinjuku is literally unreal 😭🔥",
                timeAgo: "2h",
                likeCount: 18_420,
                isCreatorLiked: true,
                isPinned: true,
                replies: [
                    VideoComment(
                        authorUsername: "kaito.frames",
                        authorAvatarColors: [.pink, .purple],
                        authorSymbol: "camera.aperture",
                        text: "Shot at 24fps with ProRes Log! Full LUT dropping tonight 🎬",
                        timeAgo: "1h",
                        likeCount: 4_120
                    )
                ]
            ),
            VideoComment(
                authorUsername: "mika.daily",
                authorAvatarColors: [.orange, .red],
                authorSymbol: "heart.fill",
                text: "How is this shot on a phone?? My camera could never",
                timeAgo: "4h",
                likeCount: 3_210
            ),
            VideoComment(
                authorUsername: "dev_nikita",
                authorAvatarColors: [.indigo, .mint],
                authorSymbol: "laptopcomputer",
                text: "Wait that Liquid Glass tab bar at the bottom looks SO clean on dark neon footage 👀",
                timeAgo: "5h",
                likeCount: 9_840,
                isCreatorLiked: true
            ),
            VideoComment(
                authorUsername: "elena.v",
                authorAvatarColors: [.purple, .pink],
                authorSymbol: "star.fill",
                text: "Bookmarked immediately for my Tokyo trip next month",
                timeAgo: "7h",
                likeCount: 842
            )
        ]

        let sampleComments2: [VideoComment] = [
            VideoComment(
                authorUsername: "barista.dan",
                authorAvatarColors: [.brown, .orange],
                authorSymbol: "cup.and.saucer.fill",
                text: "That microfoam texture is textbook perfection 10/10",
                timeAgo: "1h",
                likeCount: 6_310,
                isCreatorLiked: true,
                isPinned: true
            ),
            VideoComment(
                authorUsername: "chloe.m",
                authorAvatarColors: [.mint, .teal],
                authorSymbol: "leaf.fill",
                text: "What oat milk brand are you using? Mine never pours rosettes like that 😩",
                timeAgo: "3h",
                likeCount: 1_205
            )
        ]

        let sampleComments3: [VideoComment] = [
            VideoComment(
                authorUsername: "swift.wizard",
                authorAvatarColors: [.blue, .cyan],
                authorSymbol: "swift",
                text: "The way the glass pill refracts the bright colors underneath when you drag across tabs is insane",
                timeAgo: "38m",
                likeCount: 11_900,
                isCreatorLiked: true,
                isPinned: true
            ),
            VideoComment(
                authorUsername: "ui.kate",
                authorAvatarColors: [.pink, .orange],
                authorSymbol: "paintbrush.fill",
                text: "TikTok genuinely needs to ship this exact Liquid Glass bottom bar ASAP",
                timeAgo: "2h",
                likeCount: 5_430
            )
        ]

        self.videos = [
            TikTokVideo(
                creator: creators[0],
                videoURL: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerBlazes.mp4"),
                caption: "Walking through Shinjuku at 1:47 AM right after the rain stops. No tripod, just handheld cinematic mode and neon reflections.",
                hashtags: ["#tokyo", "#cinematography", "#shinjuku", "#nightwalk", "#fyp"],
                soundTitle: "Original sound - Kaito Frames • Midnight Neon Ambient",
                locationTag: "Shinjuku, Tokyo",
                capCutTemplate: "CapCut • Try this template",
                duration: 15.0,
                viewCount: 4_820_000,
                likeCount: 428_500,
                commentCount: 3_842,
                bookmarkCount: 91_400,
                shareCount: 24_600,
                isPinnedOnProfile: true,
                category: .forYou,
                backdropPalette: [
                    Color(red: 0.05, green: 0.04, blue: 0.14),
                    Color(red: 0.72, green: 0.08, blue: 0.36),
                    Color(red: 0.06, green: 0.62, blue: 0.78)
                ],
                visualMotifSymbol: "sparkles.tv.fill",
                visualTagline: "SHINJUKU • 01:47 AM",
                comments: sampleComments1
            ),
            TikTokVideo(
                creator: creators[2],
                videoURL: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerEscapes.mp4"),
                caption: "Redesigned TikTok's bottom bar with native iOS 26 Liquid Glass refraction. Try sliding your thumb across the tabs below!",
                hashtags: ["#ios26", "#liquidglass", "#swiftui", "#uidesign", "#tiktok"],
                soundTitle: "Original sound - Leo Interfaces • Glass Chime Loop",
                locationTag: "Cupertino, CA",
                capCutTemplate: nil,
                duration: 15.0,
                viewCount: 3_190_000,
                likeCount: 312_900,
                commentCount: 2_190,
                bookmarkCount: 68_200,
                shareCount: 41_800,
                isPinnedOnProfile: true,
                category: .forYou,
                backdropPalette: [
                    Color(red: 0.04, green: 0.10, blue: 0.24),
                    Color(red: 0.12, green: 0.46, blue: 0.88),
                    Color(red: 0.15, green: 0.88, blue: 0.82)
                ],
                visualMotifSymbol: "drop.halffull",
                visualTagline: "LIQUID GLASS • iOS 26",
                comments: sampleComments3
            ),
            TikTokVideo(
                creator: creators[1],
                videoURL: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerFun.mp4"),
                caption: "Double ristretto + silky iced matcha cloud at 7AM before the city wakes up. Sound ON for the ice pour ASMR.",
                hashtags: ["#coffee", "#matcha", "#barista", "#morningroutine", "#asmr"],
                soundTitle: "Slow Morning Jazz (Lo-Fi Edit) - Cafe Beats",
                locationTag: "Kyoto Coffee Roasters",
                capCutTemplate: nil,
                duration: 28.0,
                viewCount: 1_940_000,
                likeCount: 184_200,
                commentCount: 1_405,
                bookmarkCount: 52_100,
                shareCount: 12_900,
                isBookmarked: true,
                isPinnedOnProfile: true,
                category: .following,
                backdropPalette: [
                    Color(red: 0.16, green: 0.10, blue: 0.06),
                    Color(red: 0.52, green: 0.30, blue: 0.14),
                    Color(red: 0.22, green: 0.44, blue: 0.26)
                ],
                visualMotifSymbol: "cup.and.saucer.fill",
                visualTagline: "MORNING ESPRESSO LAB",
                comments: sampleComments2
            ),
            TikTokVideo(
                creator: creators[4],
                videoURL: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerJoyrides.mp4"),
                caption: "Building a nostalgic midnight synthwave track from scratch in 30 seconds using one analog bassline and tape delay.",
                hashtags: ["#synthwave", "#musicproducer", "#ableton", "#midnightvibes"],
                soundTitle: "Neon Horizon (Unreleased) - Nina Synthwave",
                locationTag: "Berlin Studio",
                capCutTemplate: "CapCut • Beat Sync",
                duration: 30.0,
                viewCount: 2_610_000,
                likeCount: 267_400,
                commentCount: 1_980,
                bookmarkCount: 74_300,
                shareCount: 19_200,
                isLiked: true,
                category: .following,
                backdropPalette: [
                    Color(red: 0.14, green: 0.03, blue: 0.24),
                    Color(red: 0.62, green: 0.12, blue: 0.68),
                    Color(red: 0.96, green: 0.26, blue: 0.48)
                ],
                visualMotifSymbol: "waveform.circle.fill",
                visualTagline: "ANALOG SYNTH SESSION",
                comments: sampleComments1
            ),
            TikTokVideo(
                creator: creators[3],
                videoURL: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerMeltdowns.mp4"),
                caption: "Crispy honey-garlic tteokbokki skewers sizzling at Myeongdong night market for $3. Would you wait 20 minutes in line for this?",
                hashtags: ["#streetfood", "#seoul", "#koreanfood", "#foodie", "#explore"],
                soundTitle: "Original sound - Seoul Night Bites",
                locationTag: "Myeongdong, Seoul",
                capCutTemplate: nil,
                duration: 21.0,
                viewCount: 1_280_000,
                likeCount: 129_800,
                commentCount: 980,
                bookmarkCount: 44_900,
                shareCount: 8_700,
                category: .explore,
                backdropPalette: [
                    Color(red: 0.24, green: 0.05, blue: 0.04),
                    Color(red: 0.84, green: 0.26, blue: 0.10),
                    Color(red: 0.96, green: 0.62, blue: 0.16)
                ],
                visualMotifSymbol: "flame.fill",
                visualTagline: "SEOUL NIGHT MARKET",
                comments: sampleComments2
            ),
            TikTokVideo(
                creator: creators[5],
                videoURL: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerEscapes.mp4"),
                caption: "First light hitting the Dolomites ridge at 2,400m. Zero filters, just freezing air and golden clouds rolling below us.",
                hashtags: ["#dolomites", "#travel", "#hiking", "#nature", "#4k"],
                soundTitle: "Golden Hour Cinematic Strings - Alpine Score",
                locationTag: "Seceda, Dolomites",
                capCutTemplate: nil,
                duration: 18.0,
                viewCount: 3_750_000,
                likeCount: 512_000,
                commentCount: 4_120,
                bookmarkCount: 118_000,
                shareCount: 33_400,
                category: .explore,
                backdropPalette: [
                    Color(red: 0.05, green: 0.14, blue: 0.26),
                    Color(red: 0.18, green: 0.44, blue: 0.66),
                    Color(red: 0.94, green: 0.62, blue: 0.32)
                ],
                visualMotifSymbol: "mountain.2.fill",
                visualTagline: "DOLOMITES • 2,400M",
                comments: sampleComments3
            )
        ]

        self.inboxThreads = [
            InboxThread(
                participant: creators[2],
                lastMessage: "Sent you the Liquid Glass prototype video 🔥",
                timestamp: "2m",
                unreadCount: 2,
                isOnline: true,
                noteText: "Shipping iOS 26 UI ✨",
                messages: [
                    DirectMessage(text: "Hey! Did you test the new Liquid Glass tab bar?", isFromMe: false, timestamp: "11:40"),
                    DirectMessage(text: "Yes! The sliding refraction lens feels super smooth.", isFromMe: true, timestamp: "11:42"),
                    DirectMessage(text: "Sent you the Liquid Glass prototype video 🔥", isFromMe: false, timestamp: "11:44")
                ]
            ),
            InboxThread(
                participant: creators[1],
                lastMessage: "That iced matcha recipe went viral overnight!",
                timestamp: "18m",
                unreadCount: 1,
                isOnline: true,
                noteText: "Need espresso ☕️",
                messages: [
                    DirectMessage(text: "That iced matcha recipe went viral overnight!", isFromMe: false, timestamp: "11:20")
                ]
            ),
            InboxThread(
                participant: creators[4],
                lastMessage: "Let's collab on a reel sound this weekend 🎹",
                timestamp: "1h",
                unreadCount: 0,
                isOnline: true,
                noteText: "In the studio 🎧",
                messages: [
                    DirectMessage(text: "Let's collab on a reel sound this weekend 🎹", isFromMe: false, timestamp: "10:15")
                ]
            ),
            InboxThread(
                participant: creators[0],
                lastMessage: "Shared a video with you",
                timestamp: "3h",
                unreadCount: 0,
                isOnline: false,
                noteText: "Tokyo 🌧️",
                messages: [
                    DirectMessage(text: "Check out this rainy street shot from last night", isFromMe: false, timestamp: "08:30")
                ]
            ),
            InboxThread(
                participant: creators[5],
                lastMessage: "See you at sunrise! 🏔️",
                timestamp: "1d",
                unreadCount: 0,
                isOnline: false,
                noteText: nil,
                messages: [
                    DirectMessage(text: "See you at sunrise! 🏔️", isFromMe: false, timestamp: "Yesterday")
                ]
            )
        ]

        self.activities = [
            ActivityNotification(
                actor: "design.by.leo",
                actionText: "liked your video and 42 others",
                timeAgo: "4m",
                accentColors: [.cyan, .blue],
                iconName: "heart.fill",
                isUnread: true
            ),
            ActivityNotification(
                actor: "maya.brew",
                actionText: "commented: \"The glass tab bar is insane 🔥\"",
                timeAgo: "21m",
                accentColors: [.orange, .pink],
                iconName: "bubble.right.fill",
                isUnread: true
            ),
            ActivityNotification(
                actor: "kaito.frames",
                actionText: "started following you",
                timeAgo: "2h",
                accentColors: [.pink, .purple],
                iconName: "person.badge.plus",
                isUnread: false
            ),
            ActivityNotification(
                actor: "nina.synth",
                actionText: "reposted your video",
                timeAgo: "5h",
                accentColors: [.yellow, .orange],
                iconName: "arrow.2.squarepath",
                isUnread: false
            )
        ]
    }

    var unreadInboxCount: Int {
        inboxThreads.reduce(0) { $0 + $1.unreadCount } + activities.filter(\.isUnread).count
    }

    func feedVideos(for category: HomeFeedCategory) -> [TikTokVideo] {
        switch category {
        case .forYou:
            return videos
        case .following:
            let following = videos.filter { $0.creator.isFollowing || $0.category == .following }
            return following.isEmpty ? videos : following
        case .explore:
            return videos.reversed()
        }
    }

    var friendsVideos: [TikTokVideo] {
        let friends = videos.filter { $0.creator.isFriend }
        return friends.isEmpty ? Array(videos.prefix(3)) : friends
    }

    func video(for id: UUID) -> TikTokVideo? {
        videos.first { $0.id == id }
    }

    func toggleLike(videoID: UUID, forceLike: Bool = false) {
        guard let idx = videos.firstIndex(where: { $0.id == videoID }) else { return }
        if forceLike && videos[idx].isLiked { return }
        videos[idx].isLiked.toggle()
        videos[idx].likeCount += videos[idx].isLiked ? 1 : -1
        Haptics.light()
    }

    func toggleBookmark(videoID: UUID) {
        guard let idx = videos.firstIndex(where: { $0.id == videoID }) else { return }
        videos[idx].isBookmarked.toggle()
        videos[idx].bookmarkCount += videos[idx].isBookmarked ? 1 : -1
        Haptics.light()
        showToast(videos[idx].isBookmarked ? "Added to Favorites" : "Removed from Favorites")
    }

    func toggleRepost(videoID: UUID) {
        guard let idx = videos.firstIndex(where: { $0.id == videoID }) else { return }
        videos[idx].isReposted.toggle()
        videos[idx].shareCount += videos[idx].isReposted ? 1 : -1
        Haptics.medium()
        showToast(videos[idx].isReposted ? "You reposted" : "Repost removed")
    }

    func toggleFollow(creatorUsername: String) {
        for idx in videos.indices where videos[idx].creator.username == creatorUsername {
            videos[idx].creator.isFollowing.toggle()
        }
        Haptics.medium()
    }

    func addComment(to videoID: UUID, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = videos.firstIndex(where: { $0.id == videoID }) else { return }
        let comment = VideoComment(
            authorUsername: currentUser.username,
            authorAvatarColors: currentUser.avatarColors,
            authorSymbol: currentUser.avatarSymbol,
            text: trimmed,
            timeAgo: "Just now",
            likeCount: 0
        )
        videos[idx].comments.insert(comment, at: 0)
        videos[idx].commentCount += 1
        Haptics.light()
    }

    func toggleCommentLike(videoID: UUID, commentID: UUID) {
        guard let vIdx = videos.firstIndex(where: { $0.id == videoID }),
              let cIdx = videos[vIdx].comments.firstIndex(where: { $0.id == commentID }) else { return }
        videos[vIdx].comments[cIdx].isLiked.toggle()
        videos[vIdx].comments[cIdx].likeCount += videos[vIdx].comments[cIdx].isLiked ? 1 : -1
        Haptics.light()
    }

    func sendMessage(to threadID: UUID, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = inboxThreads.firstIndex(where: { $0.id == threadID }) else { return }
        inboxThreads[idx].messages.append(DirectMessage(text: trimmed, isFromMe: true, timestamp: "Now"))
        inboxThreads[idx].lastMessage = trimmed
        inboxThreads[idx].timestamp = "Now"
        inboxThreads[idx].unreadCount = 0
        Haptics.light()
    }

    func markThreadRead(_ threadID: UUID) {
        guard let idx = inboxThreads.firstIndex(where: { $0.id == threadID }) else { return }
        inboxThreads[idx].unreadCount = 0
    }

    func publishDraftVideo(caption: String, sound: String) {
        let myCreator = Creator(
            username: currentUser.username,
            displayName: currentUser.displayName,
            isVerified: true,
            avatarSymbol: currentUser.avatarSymbol,
            avatarColors: currentUser.avatarColors,
            bio: currentUser.bio,
            isFollowing: true,
            isFriend: true
        )
        let newVideo = TikTokVideo(
            creator: myCreator,
            caption: caption.isEmpty ? "Just filmed with TikTok Liquid Glass ✨" : caption,
            hashtags: ["#tiktok", "#liquidglass", "#fyp"],
            soundTitle: sound,
            locationTag: "Just now",
            duration: 15.0,
            viewCount: 1,
            likeCount: 1,
            commentCount: 0,
            bookmarkCount: 0,
            shareCount: 0,
            isLiked: true,
            category: .forYou,
            backdropPalette: [
                Color(red: 0.08, green: 0.08, blue: 0.18),
                TikTokTheme.accentCyan.opacity(0.65),
                TikTokTheme.accentRed.opacity(0.75)
            ],
            visualMotifSymbol: "video.fill",
            visualTagline: "NEW POST"
        )
        videos.insert(newVideo, at: 0)
        selectedTab = .home
        selectedFeedCategory = .forYou
        Haptics.success()
        showToast("Video posted to For You")
    }

    func showToast(_ message: String) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
            toastMessage = message
        }
        Task {
            try? await Task.sleep(for: .seconds(2.1))
            if toastMessage == message {
                withAnimation(.easeOut(duration: 0.22)) {
                    toastMessage = nil
                }
            }
        }
    }
}
