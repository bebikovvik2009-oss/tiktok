import SwiftUI

struct HomeFeedView: View {
    @EnvironmentObject private var store: TikTokStore
    @State private var activeVideoID: UUID?
    @Namespace private var topTabNamespace

    private var currentVideos: [TikTokVideo] {
        store.feedVideos(for: store.selectedFeedCategory)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            // Vertical 1:1 TikTok Snap-Paging Video Feed
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(currentVideos) { video in
                        VideoCardView(
                            video: video,
                            isActive: store.selectedTab == .home && (activeVideoID ?? currentVideos.first?.id) == video.id,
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
                    activeVideoID = currentVideos.first?.id
                }
            }
            .onChange(of: store.selectedFeedCategory) { _, _ in
                activeVideoID = currentVideos.first?.id
            }

            // Top TikTok Navigation Header (LIVE | Explore • Following • For You | Search)
            if !store.isClearDisplayMode {
                topNavigationBar
                    .transition(.opacity)
            }
        }
    }

    private var topNavigationBar: some View {
        HStack(spacing: 0) {
            // Left: LIVE TV Badge
            Button {
                Haptics.light()
                store.isLiveHubPresented = true
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.92), lineWidth: 1.7)
                        .frame(width: 28, height: 22)
                    Text("LIVE")
                        .font(.system(size: 7.5, weight: .black))
                        .foregroundStyle(.white)
                }
                .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)

            Spacer()

            // Center: Explore | Following | For You
            HStack(spacing: 18) {
                ForEach(HomeFeedCategory.allCases) { category in
                    let isSelected = (store.selectedFeedCategory == category)
                    Button {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                            store.selectedFeedCategory = category
                        }
                        Haptics.selection()
                    } label: {
                        VStack(spacing: 5) {
                            Text(category.rawValue)
                                .font(.system(size: 16.5, weight: isSelected ? .bold : .semibold))
                                .foregroundStyle(isSelected ? .white : .white.opacity(0.68))
                                .shadow(color: .black.opacity(0.45), radius: 3, y: 1)

                            if isSelected {
                                Capsule()
                                    .fill(Color.white)
                                    .frame(width: 28, height: 2.8)
                                    .matchedGeometryEffect(id: "TopTabUnderline", in: topTabNamespace)
                                    .shadow(color: .black.opacity(0.35), radius: 2)
                            } else {
                                Color.clear.frame(width: 28, height: 2.8)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()

            // Right: Search Magnifying Glass
            Button {
                Haptics.light()
                store.isSearchPresented = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }
}
