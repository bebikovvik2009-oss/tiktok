import SwiftUI

struct CommentsSheetView: View {
    @EnvironmentObject private var store: TikTokStore
    @Environment(\.dismiss) private var dismiss

    let videoID: UUID
    @State private var commentText: String = ""
    @State private var expandedCommentIDs: Set<UUID> = []
    @FocusState private var isInputFocused: Bool

    private let quickEmojis = ["😂", "😍", "🔥", "😭", "❤️", "😮", "👏"]

    private var video: TikTokVideo? {
        store.video(for: videoID)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            ZStack {
                Text("\(video?.commentCount.tiktokFormatted ?? "0") comments")
                    .font(.system(size: 14.5, weight: .bold))

                HStack {
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            // Comments List
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if let comments = video?.comments, !comments.isEmpty {
                        ForEach(comments) { comment in
                            commentRow(comment)
                        }
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.system(size: 30))
                                .foregroundStyle(.secondary)
                            Text("Be the first to comment")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }

            Divider()

            // Quick Emoji Strip + Composer
            VStack(spacing: 8) {
                HStack(spacing: 0) {
                    ForEach(quickEmojis, id: \.self) { emoji in
                        Button {
                            commentText.append(emoji)
                            Haptics.light()
                        } label: {
                            Text(emoji)
                                .font(.system(size: 22))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)

                HStack(spacing: 10) {
                    CreatorAvatarView(
                        symbol: store.currentUser.avatarSymbol,
                        colors: store.currentUser.avatarColors,
                        size: 34,
                        borderWidth: 0
                    )

                    HStack(spacing: 8) {
                        TextField("Add comment...", text: $commentText)
                            .font(.system(size: 14.5))
                            .focused($isInputFocused)
                            .submitLabel(.send)
                            .onSubmit(submitComment)

                        Button {
                            commentText.append("@")
                        } label: {
                            Image(systemName: "at")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)

                        if !commentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button(action: submitComment) {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.system(size: 24))
                                    .foregroundStyle(TikTokTheme.accentRed)
                            }
                            .buttonStyle(.plain)
                            .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(UIColor.secondarySystemBackground), in: Capsule())
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }
            .background(Color(UIColor.systemBackground))
        }
        .background(Color(UIColor.systemBackground))
    }

    private func commentRow(_ comment: VideoComment) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 11) {
                CreatorAvatarView(
                    symbol: comment.authorSymbol,
                    colors: comment.authorAvatarColors,
                    size: 34,
                    borderWidth: 0
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(comment.authorUsername)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)

                        if comment.isPinned {
                            Text("Pinned")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color(UIColor.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 4))
                        }
                    }

                    Text(comment.text)
                        .font(.system(size: 14.5))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 14) {
                        Text(comment.timeAgo)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)

                        Button("Reply") {
                            commentText = "@\(comment.authorUsername) "
                            isInputFocused = true
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .buttonStyle(.plain)

                        if comment.isCreatorLiked {
                            Text("Liked by creator")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(UIColor.secondarySystemBackground), in: Capsule())
                        }
                    }
                    .padding(.top, 1)

                    if !comment.replies.isEmpty {
                        let isExpanded = expandedCommentIDs.contains(comment.id)
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if isExpanded {
                                    expandedCommentIDs.remove(comment.id)
                                } else {
                                    expandedCommentIDs.insert(comment.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(isExpanded ? "Hide replies" : "View \(comment.replies.count) \(comment.replies.count == 1 ? "reply" : "replies")")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                        }
                        .buttonStyle(.plain)

                        if isExpanded {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(comment.replies) { reply in
                                    HStack(alignment: .top, spacing: 8) {
                                        CreatorAvatarView(
                                            symbol: reply.authorSymbol,
                                            colors: reply.authorAvatarColors,
                                            size: 24,
                                            borderWidth: 0
                                        )
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(reply.authorUsername)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(.secondary)
                                            Text(reply.text)
                                                .font(.system(size: 13.5))
                                            Text(reply.timeAgo)
                                                .font(.system(size: 11))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                    }
                                }
                            }
                            .padding(.top, 4)
                        }
                    }
                }

                Spacer(minLength: 8)

                // Like heart on right
                Button {
                    store.toggleCommentLike(videoID: videoID, commentID: comment.id)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: comment.isLiked ? "heart.fill" : "heart")
                            .font(.system(size: 16))
                            .foregroundStyle(comment.isLiked ? TikTokTheme.accentRed : .secondary)
                        Text(comment.likeCount.tiktokFormatted)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
    }

    private func submitComment() {
        store.addComment(to: videoID, text: commentText)
        commentText = ""
    }
}
