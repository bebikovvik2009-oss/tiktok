import Foundation
import SwiftUI

struct Creator: Identifiable, Hashable {
    let id: UUID
    let username: String
    let displayName: String
    let isVerified: Bool
    let avatarSymbol: String
    let avatarColors: [Color]
    let bio: String
    var isFollowing: Bool
    let isFriend: Bool
    let isLive: Bool
    let followerCount: Int
    let followingCount: Int
    let totalLikes: Int

    init(
        id: UUID = UUID(),
        username: String,
        displayName: String,
        isVerified: Bool = false,
        avatarSymbol: String,
        avatarColors: [Color],
        bio: String = "",
        isFollowing: Bool = false,
        isFriend: Bool = false,
        isLive: Bool = false,
        followerCount: Int = 128_400,
        followingCount: Int = 214,
        totalLikes: Int = 4_200_000
    ) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.isVerified = isVerified
        self.avatarSymbol = avatarSymbol
        self.avatarColors = avatarColors
        self.bio = bio
        self.isFollowing = isFollowing
        self.isFriend = isFriend
        self.isLive = isLive
        self.followerCount = followerCount
        self.followingCount = followingCount
        self.totalLikes = totalLikes
    }
}

struct VideoComment: Identifiable, Hashable {
    let id: UUID
    let authorUsername: String
    let authorAvatarColors: [Color]
    let authorSymbol: String
    let text: String
    let timeAgo: String
    var likeCount: Int
    var isLiked: Bool
    let isCreatorLiked: Bool
    let isPinned: Bool
    var replies: [VideoComment]

    init(
        id: UUID = UUID(),
        authorUsername: String,
        authorAvatarColors: [Color],
        authorSymbol: String = "person.fill",
        text: String,
        timeAgo: String,
        likeCount: Int,
        isLiked: Bool = false,
        isCreatorLiked: Bool = false,
        isPinned: Bool = false,
        replies: [VideoComment] = []
    ) {
        self.id = id
        self.authorUsername = authorUsername
        self.authorAvatarColors = authorAvatarColors
        self.authorSymbol = authorSymbol
        self.text = text
        self.timeAgo = timeAgo
        self.likeCount = likeCount
        self.isLiked = isLiked
        self.isCreatorLiked = isCreatorLiked
        self.isPinned = isPinned
        self.replies = replies
    }
}

struct TikTokVideo: Identifiable, Hashable {
    let id: UUID
    var creator: Creator
    let videoURL: URL?
    let caption: String
    let hashtags: [String]
    let soundTitle: String
    let locationTag: String?
    let capCutTemplate: String?
    let duration: Double
    let viewCount: Int
    var likeCount: Int
    var commentCount: Int
    var bookmarkCount: Int
    var shareCount: Int
    var isLiked: Bool
    var isBookmarked: Bool
    var isReposted: Bool
    let isPinnedOnProfile: Bool
    let category: HomeFeedCategory
    let backdropPalette: [Color]
    let visualMotifSymbol: String
    let visualTagline: String
    var comments: [VideoComment]

    init(
        id: UUID = UUID(),
        creator: Creator,
        videoURL: URL? = nil,
        caption: String,
        hashtags: [String],
        soundTitle: String,
        locationTag: String? = nil,
        capCutTemplate: String? = nil,
        duration: Double = 24.0,
        viewCount: Int = 1_400_000,
        likeCount: Int,
        commentCount: Int,
        bookmarkCount: Int,
        shareCount: Int,
        isLiked: Bool = false,
        isBookmarked: Bool = false,
        isReposted: Bool = false,
        isPinnedOnProfile: Bool = false,
        category: HomeFeedCategory = .forYou,
        backdropPalette: [Color],
        visualMotifSymbol: String,
        visualTagline: String,
        comments: [VideoComment] = []
    ) {
        self.id = id
        self.creator = creator
        self.videoURL = videoURL
        self.caption = caption
        self.hashtags = hashtags
        self.soundTitle = soundTitle
        self.locationTag = locationTag
        self.capCutTemplate = capCutTemplate
        self.duration = duration
        self.viewCount = viewCount
        self.likeCount = likeCount
        self.commentCount = commentCount
        self.bookmarkCount = bookmarkCount
        self.shareCount = shareCount
        self.isLiked = isLiked
        self.isBookmarked = isBookmarked
        self.isReposted = isReposted
        self.isPinnedOnProfile = isPinnedOnProfile
        self.category = category
        self.backdropPalette = backdropPalette
        self.visualMotifSymbol = visualMotifSymbol
        self.visualTagline = visualTagline
        self.comments = comments
    }
}

struct InboxThread: Identifiable, Hashable {
    let id: UUID
    let participant: Creator
    var lastMessage: String
    var timestamp: String
    var unreadCount: Int
    var isOnline: Bool
    var noteText: String?
    var messages: [DirectMessage]

    init(
        id: UUID = UUID(),
        participant: Creator,
        lastMessage: String,
        timestamp: String,
        unreadCount: Int = 0,
        isOnline: Bool = false,
        noteText: String? = nil,
        messages: [DirectMessage] = []
    ) {
        self.id = id
        self.participant = participant
        self.lastMessage = lastMessage
        self.timestamp = timestamp
        self.unreadCount = unreadCount
        self.isOnline = isOnline
        self.noteText = noteText
        self.messages = messages
    }
}

struct DirectMessage: Identifiable, Hashable {
    let id: UUID
    let text: String
    let isFromMe: Bool
    let timestamp: String

    init(id: UUID = UUID(), text: String, isFromMe: Bool, timestamp: String) {
        self.id = id
        self.text = text
        self.isFromMe = isFromMe
        self.timestamp = timestamp
    }
}

struct ActivityNotification: Identifiable, Hashable {
    var id: UUID = UUID()
    let actor: String
    let actionText: String
    let timeAgo: String
    let accentColors: [Color]
    let iconName: String
    let isUnread: Bool
}

struct UserProfile: Hashable {
    var displayName: String
    var username: String
    var bio: String
    var link: String
    var followingCount: Int
    var followerCount: Int
    var likeCount: Int
    var avatarSymbol: String
    var avatarColors: [Color]
}
