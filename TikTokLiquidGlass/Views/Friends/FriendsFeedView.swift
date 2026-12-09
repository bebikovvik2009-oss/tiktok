import SwiftUI

struct FriendsFeedView: View {
    @EnvironmentObject private var store: TikTokStore
    @State private var activeVideoID: UUID?

    private var videos: [TikTokVideo] {
        store.friendsVideos
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(videos) { video in
                        VideoCardView(
                            video: video,
                            isActive: store.selectedTab == .friends && (activeVideoID ?? videos.first?.id) == video.id,
                            bottomInset: 98
                        )
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(video.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $activeVideoID)
            .ignoresSafeArea()
            .onAppear {
                if activeVideoID == nil {
                    activeVideoID = videos.first?.id
                }
            }

            if !store.isClearDisplayMode {
                HStack {
                    Button {
                        Haptics.light()
                        store.showToast("Find contacts & mutual friends")
                    } label: {
                        Image(systemName: "person.badge.plus")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.45), radius: 3)
                            .frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    VStack(spacing: 4) {
                        Text("Friends")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.45), radius: 3)
                        Capsule()
                            .fill(.white)
                            .frame(width: 28, height: 2.8)
                    }

                    Spacer()

                    Button {
                        Haptics.light()
                        store.isSearchPresented = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.45), radius: 3)
                            .frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)
            }
        }
    }
}
