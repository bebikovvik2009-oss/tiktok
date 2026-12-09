import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var store: TikTokStore
    @Environment(\.dismiss) private var dismiss

    @State private var query: String = ""
    @FocusState private var isSearchFocused: Bool

    private var matchingVideos: [TikTokVideo] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        return store.videos.filter { video in
            video.caption.lowercased().contains(q)
                || video.creator.username.lowercased().contains(q)
                || video.hashtags.joined(separator: " ").lowercased().contains(q)
                || (video.locationTag?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Authentic TikTok Search Top Bar
                HStack(spacing: 10) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.secondary)

                        TextField("Search videos, creators, sounds", text: $query)
                            .font(.system(size: 15))
                            .focused($isSearchFocused)
                            .submitLabel(.search)
                            .onSubmit {
                                commitSearch(query)
                            }

                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8.5)
                    .background(Color(UIColor.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    Button("Search") {
                        commitSearch(query)
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TikTokTheme.accentRed)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider()

                ScrollView {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        idleDiscoveryContent
                    } else {
                        searchResultsContent
                    }
                }
            }
            .background(Color(UIColor.systemBackground))
            .onAppear {
                isSearchFocused = true
            }
        }
    }

    private var idleDiscoveryContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !store.recentSearches.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(store.recentSearches, id: \.self) { term in
                        HStack {
                            Button {
                                query = term
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "clock")
                                        .font(.system(size: 14))
                                        .foregroundStyle(.secondary)
                                    Text(term)
                                        .font(.system(size: 14.5))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)

                            Button {
                                store.recentSearches.removeAll { $0 == term }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 3)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
            }

            Divider()

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("You may like")
                        .font(.system(size: 15.5, weight: .bold))
                    Spacer()
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                ForEach(Array(store.trendingSearches.enumerated()), id: \.offset) { idx, item in
                    Button {
                        query = item.title
                        commitSearch(item.title)
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(idx < 3 ? TikTokTheme.accentRed : Color.secondary.opacity(0.45))
                                .frame(width: 6, height: 6)

                            Text(item.title)
                                .font(.system(size: 14.5, weight: idx < 3 ? .semibold : .regular))
                                .foregroundStyle(.primary)

                            if let badge = item.badge {
                                Text(badge)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(badge == "Hot" ? TikTokTheme.accentRed : Color.orange, in: RoundedRectangle(cornerRadius: 4))
                            }

                            Spacer()

                            Text(item.count)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var searchResultsContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if matchingVideos.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text("No exact results for \"\(query)\"")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Try searching \"tokyo\", \"liquid glass\", \"coffee\", or \"synthwave\"")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 70)
                .padding(.horizontal, 28)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 10) {
                    ForEach(matchingVideos) { video in
                        Button {
                            store.selectedTab = .home
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack(alignment: .bottomLeading) {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: video.backdropPalette,
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .aspectRatio(9 / 14, contentMode: .fit)
                                        .overlay(
                                            Image(systemName: video.visualMotifSymbol)
                                                .font(.system(size: 34, weight: .light))
                                                .foregroundStyle(.white.opacity(0.45))
                                        )

                                    HStack(spacing: 4) {
                                        Image(systemName: "play")
                                            .font(.system(size: 10, weight: .bold))
                                        Text(video.viewCount.tiktokFormatted)
                                            .font(.system(size: 11, weight: .semibold))
                                    }
                                    .foregroundStyle(.white)
                                    .padding(8)
                                }

                                Text(video.caption)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)

                                HStack(spacing: 5) {
                                    CreatorAvatarView(
                                        symbol: video.creator.avatarSymbol,
                                        colors: video.creator.avatarColors,
                                        size: 18,
                                        borderWidth: 0
                                    )
                                    Text(video.creator.username)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "heart")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                    Text(video.likeCount.tiktokFormatted)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
            }
        }
    }

    private func commitSearch(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.recentSearches.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        store.recentSearches.insert(trimmed, at: 0)
        if store.recentSearches.count > 8 {
            store.recentSearches.removeLast()
        }
    }
}
