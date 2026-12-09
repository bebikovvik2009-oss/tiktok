import SwiftUI

enum ProfileContentTab: Int, CaseIterable, Identifiable {
    case posts = 0
    case privatePosts = 1
    case reposts = 2
    case bookmarks = 3
    case liked = 4

    var id: Int { rawValue }

    var icon: String {
        switch self {
        case .posts: return "square.grid.3x3"
        case .privatePosts: return "lock"
        case .reposts: return "arrow.2.squarepath"
        case .bookmarks: return "bookmark"
        case .liked: return "heart"
        }
    }
}

struct ProfileView: View {
    @EnvironmentObject private var store: TikTokStore
    @State private var selectedProfileTab: ProfileContentTab = .posts
    @State private var isEditProfilePresented: Bool = false
    @State private var selectedPreviewVideo: TikTokVideo?
    @Namespace private var profileTabNamespace

    private let columns = [
        GridItem(.flexible(), spacing: 1.5),
        GridItem(.flexible(), spacing: 1.5),
        GridItem(.flexible(), spacing: 1.5)
    ]

    private var displayedVideos: [TikTokVideo] {
        switch selectedProfileTab {
        case .posts:
            return store.videos
        case .privatePosts:
            return []
        case .reposts:
            return store.videos.filter(\.isReposted)
        case .bookmarks:
            return store.videos.filter(\.isBookmarked)
        case .liked:
            return store.videos.filter(\.isLiked)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    // Avatar + @username
                    VStack(spacing: 10) {
                        ZStack(alignment: .bottomTrailing) {
                            CreatorAvatarView(
                                symbol: store.currentUser.avatarSymbol,
                                colors: store.currentUser.avatarColors,
                                size: 96,
                                borderWidth: 1,
                                borderColor: Color.primary.opacity(0.08)
                            )

                            Button {
                                store.isCreatePresented = true
                            } label: {
                                Circle()
                                    .fill(TikTokTheme.accentCyan)
                                    .frame(width: 26, height: 26)
                                    .overlay(
                                        Image(systemName: "plus")
                                            .font(.system(size: 13, weight: .black))
                                            .foregroundStyle(.black)
                                    )
                                    .overlay(Circle().stroke(Color(UIColor.systemBackground), lineWidth: 2.5))
                            }
                            .buttonStyle(.plain)
                        }

                        Text("@\(store.currentUser.username)")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .padding(.top, 14)

                    // Following | Followers | Likes Metrics
                    HStack(spacing: 30) {
                        metricColumn(value: store.currentUser.followingCount.tiktokFormatted, label: "Following")
                        metricColumn(value: store.currentUser.followerCount.tiktokFormatted, label: "Followers")
                        metricColumn(value: store.currentUser.likeCount.tiktokFormatted, label: "Likes")
                    }
                    .padding(.top, 16)

                    // Edit Profile | Share Profile | Add Friends
                    HStack(spacing: 6) {
                        Button {
                            isEditProfilePresented = true
                        } label: {
                            Text("Edit profile")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(height: 40)
                                .padding(.horizontal, 22)
                                .background(Color(UIColor.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            UIPasteboard.general.string = "https://www.tiktok.com/@\(store.currentUser.username)"
                            store.showToast("Profile link copied")
                        } label: {
                            Text("Share profile")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(height: 40)
                                .padding(.horizontal, 20)
                                .background(Color(UIColor.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            store.showToast("Suggested accounts loaded")
                        } label: {
                            Image(systemName: "person.badge.plus")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 40, height: 40)
                                .background(Color(UIColor.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 16)

                    // Bio + Link
                    VStack(spacing: 6) {
                        Text(store.currentUser.bio)
                            .font(.system(size: 14))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.primary)

                        if !store.currentUser.link.isEmpty {
                            HStack(spacing: 4) {
                                Image(systemName: "link")
                                    .font(.system(size: 12, weight: .semibold))
                                Text(store.currentUser.link)
                                    .font(.system(size: 13.5, weight: .semibold))
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 14)

                    // Sticky-Style 5-Icon Content Tab Bar
                    HStack(spacing: 0) {
                        ForEach(ProfileContentTab.allCases) { tab in
                            let selected = (selectedProfileTab == tab)
                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                                    selectedProfileTab = tab
                                }
                                Haptics.selection()
                            } label: {
                                VStack(spacing: 8) {
                                    Image(systemName: tab.icon)
                                        .font(.system(size: 19, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? .primary : .secondary)
                                        .padding(.top, 12)

                                    if selected {
                                        Rectangle()
                                            .fill(Color.primary)
                                            .frame(width: 40, height: 2)
                                            .matchedGeometryEffect(id: "ProfileTabBar", in: profileTabNamespace)
                                    } else {
                                        Color.clear.frame(width: 40, height: 2)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 12)

                    Divider()

                    // 3-Column 3:4 Video Grid
                    if displayedVideos.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: selectedProfileTab.icon)
                                .font(.system(size: 32, weight: .light))
                                .foregroundStyle(.secondary)
                            Text(emptyStateTitle)
                                .font(.system(size: 15, weight: .semibold))
                            Text(emptyStateSubtitle)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 56)
                        .padding(.horizontal, 36)
                    } else {
                        LazyVGrid(columns: columns, spacing: 1.5) {
                            ForEach(displayedVideos) { video in
                                Button {
                                    selectedPreviewVideo = video
                                } label: {
                                    ZStack {
                                        LinearGradient(
                                            colors: video.backdropPalette,
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                        .aspectRatio(3 / 4, contentMode: .fill)
                                        .clipped()

                                        Image(systemName: video.visualMotifSymbol)
                                            .font(.system(size: 28, weight: .light))
                                            .foregroundStyle(.white.opacity(0.35))

                                        VStack {
                                            HStack {
                                                if selectedProfileTab == .posts && video.isPinnedOnProfile {
                                                    Text("Pinned")
                                                        .font(.system(size: 10, weight: .bold))
                                                        .foregroundStyle(.white)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2.5)
                                                        .background(TikTokTheme.accentRed, in: RoundedRectangle(cornerRadius: 4))
                                                }
                                                Spacer()
                                            }
                                            Spacer()
                                            HStack(spacing: 4) {
                                                Image(systemName: "play")
                                                    .font(.system(size: 10, weight: .bold))
                                                Text(video.viewCount.tiktokFormatted)
                                                    .font(.system(size: 11.5, weight: .bold))
                                                Spacer()
                                            }
                                            .foregroundStyle(.white)
                                            .shadow(color: .black.opacity(0.5), radius: 2)
                                        }
                                        .padding(6)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Bottom clearance for Liquid Glass floating bar
                    Color.clear.frame(height: 110)
                }
            }
            .background(Color(UIColor.systemBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        store.showToast("Add friends")
                    } label: {
                        Image(systemName: "person.badge.plus")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(.primary)
                    }
                }
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 4) {
                        Text(store.currentUser.displayName)
                            .font(.system(size: 17, weight: .bold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        store.showToast("Profile views: 1.8K in last 30 days")
                    } label: {
                        Image(systemName: "eye")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(.primary)
                    }

                    Button {
                        store.showToast("Settings & privacy")
                    } label: {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                }
            }
            .sheet(isPresented: $isEditProfilePresented) {
                EditProfileSheet()
            }
            .fullScreenCover(item: $selectedPreviewVideo) { video in
                ZStack(alignment: .topLeading) {
                    VideoCardView(video: video, isActive: true, bottomInset: 28)
                        .ignoresSafeArea()

                    Button {
                        selectedPreviewVideo = nil
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.35), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 14)
                    .padding(.top, 10)
                }
            }
        }
    }

    private func metricColumn(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.primary)
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
    }

    private var emptyStateTitle: String {
        switch selectedProfileTab {
        case .privatePosts: return "Your private videos"
        case .reposts: return "No reposts yet"
        case .bookmarks: return "No favorite videos yet"
        case .liked: return "No liked videos yet"
        case .posts: return "Share your first video"
        }
    }

    private var emptyStateSubtitle: String {
        switch selectedProfileTab {
        case .privatePosts: return "Videos you set to \"Only me\" will appear here."
        case .reposts: return "Videos you repost from For You will appear here."
        case .bookmarks: return "Tap the bookmark icon on any video to save it here."
        case .liked: return "Double-tap any video to add it to your Likes."
        case .posts: return "Tap + in the Liquid Glass bar to record."
        }
    }
}

struct EditProfileSheet: View {
    @EnvironmentObject private var store: TikTokStore
    @Environment(\.dismiss) private var dismiss

    @State private var displayName: String = ""
    @State private var username: String = ""
    @State private var bio: String = ""
    @State private var link: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("About you") {
                    TextField("Name", text: $displayName)
                    TextField("Username", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Bio", text: $bio, axis: .vertical)
                        .lineLimit(3...5)
                }

                Section("Website") {
                    TextField("Link", text: $link)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .navigationTitle("Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        store.currentUser.displayName = displayName
                        store.currentUser.username = username
                        store.currentUser.bio = bio
                        store.currentUser.link = link
                        Haptics.success()
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
            .onAppear {
                displayName = store.currentUser.displayName
                username = store.currentUser.username
                bio = store.currentUser.bio
                link = store.currentUser.link
            }
        }
    }
}
