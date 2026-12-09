import SwiftUI

struct MainTabContainer: View {
    @EnvironmentObject private var store: TikTokStore

    var body: some View {
        ZStack(alignment: .bottom) {
            // Active Tab Content (kept alive so video feed scroll position persists across tabs)
            ZStack {
                HomeFeedView()
                    .opacity(store.selectedTab == .home ? 1 : 0)
                    .allowsHitTesting(store.selectedTab == .home)

                FriendsFeedView()
                    .opacity(store.selectedTab == .friends ? 1 : 0)
                    .allowsHitTesting(store.selectedTab == .friends)

                if store.selectedTab == .inbox {
                    InboxView()
                        .transition(.opacity)
                }

                if store.selectedTab == .profile {
                    ProfileView()
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Floating iOS 26 Liquid Glass Bottom Navigation Bar
            if !(store.isClearDisplayMode && store.selectedTab.usesDarkChrome) {
                LiquidGlassTabBar(
                    selectedTab: $store.selectedTab,
                    unreadCount: store.unreadInboxCount,
                    isDarkChrome: store.selectedTab.usesDarkChrome,
                    onCreateTapped: {
                        store.isCreatePresented = true
                    }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Floating Toast Pill
            if let toast = store.toastMessage {
                VStack {
                    Text(toast)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.82), in: Capsule())
                        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                        .padding(.top, 56)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
                .zIndex(99)
            }
        }
        .preferredColorScheme(store.selectedTab.usesDarkChrome ? .dark : nil)
        .fullScreenCover(isPresented: $store.isCreatePresented) {
            CreateCameraView()
                .environmentObject(store)
        }
        .fullScreenCover(isPresented: $store.isSearchPresented) {
            SearchView()
                .environmentObject(store)
        }
        .fullScreenCover(isPresented: $store.isLiveHubPresented) {
            LiveHubSheetView()
                .environmentObject(store)
        }
        .sheet(item: Binding(
            get: { store.activeCommentVideoID.map(IdentifiedUUID.init) },
            set: { store.activeCommentVideoID = $0?.id }
        )) { item in
            CommentsSheetView(videoID: item.id)
                .environmentObject(store)
                .presentationDetents([.fraction(0.68), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(16)
        }
        .sheet(item: Binding(
            get: { store.activeShareVideoID.map(IdentifiedUUID.init) },
            set: { store.activeShareVideoID = $0?.id }
        )) { item in
            ShareSheetView(videoID: item.id)
                .environmentObject(store)
                .presentationDetents([.height(370)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(16)
        }
    }
}

private struct IdentifiedUUID: Identifiable {
    let id: UUID
}
