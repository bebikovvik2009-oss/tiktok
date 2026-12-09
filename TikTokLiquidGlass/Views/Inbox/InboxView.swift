import SwiftUI

struct InboxView: View {
    @EnvironmentObject private var store: TikTokStore
    @State private var selectedThreadID: UUID?
    @State private var showActivityList: Bool = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    // Stories / Notes Horizontal Carousel (exact current TikTok Inbox top strip)
                    storiesAndNotesRow
                        .padding(.top, 10)
                        .padding(.bottom, 14)

                    Divider()

                    // New Followers Row
                    inboxSystemRow(
                        icon: "person.2.fill",
                        iconBG: Color(red: 0.14, green: 0.56, blue: 0.98),
                        title: "New followers",
                        subtitle: "kaito.frames and 14 others started following you",
                        badgeCount: 0
                    ) {
                        store.showToast("15 new followers this week")
                    }

                    // Activity Row (Likes, Comments, Mentions)
                    inboxSystemRow(
                        icon: "bell.fill",
                        iconBG: TikTokTheme.accentRed,
                        title: "Activity",
                        subtitle: store.activities.first.map { "\($0.actor) \($0.actionText)" } ?? "All activity",
                        badgeCount: store.activities.filter(\.isUnread).count
                    ) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            showActivityList.toggle()
                        }
                    }

                    if showActivityList {
                        VStack(spacing: 12) {
                            ForEach(store.activities) { item in
                                HStack(spacing: 12) {
                                    CreatorAvatarView(
                                        symbol: item.iconName,
                                        colors: item.accentColors,
                                        size: 40,
                                        borderWidth: 0
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(item.actor) ")
                                            .font(.system(size: 13.5, weight: .bold))
                                        + Text(item.actionText)
                                            .font(.system(size: 13.5))
                                        Text(item.timeAgo)
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 18)
                            }
                        }
                        .padding(.vertical, 10)
                        .background(Color(UIColor.secondarySystemBackground).opacity(0.6))
                    }

                    // System Notifications Row
                    inboxSystemRow(
                        icon: "tray.fill",
                        iconBG: Color(red: 0.12, green: 0.12, blue: 0.14),
                        title: "System notifications",
                        subtitle: "Account updates: Liquid Glass preview enabled",
                        badgeCount: 0
                    ) {
                        store.showToast("All system notifications read")
                    }

                    // Direct Messages Threads
                    VStack(spacing: 0) {
                        ForEach(store.inboxThreads) { thread in
                            Button {
                                store.markThreadRead(thread.id)
                                selectedThreadID = thread.id
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack(alignment: .bottomTrailing) {
                                        CreatorAvatarView(
                                            symbol: thread.participant.avatarSymbol,
                                            colors: thread.participant.avatarColors,
                                            size: 52,
                                            borderWidth: 0
                                        )
                                        if thread.isOnline {
                                            Circle()
                                                .fill(Color.green)
                                                .frame(width: 13, height: 13)
                                                .overlay(
                                                    Circle().stroke(Color(UIColor.systemBackground), lineWidth: 2)
                                                )
                                        }
                                    }

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 4) {
                                            Text(thread.participant.displayName)
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(.primary)
                                            if thread.participant.isVerified {
                                                VerifiedBadge(size: 12)
                                            }
                                        }

                                        Text("\(thread.lastMessage) · \(thread.timestamp)")
                                            .font(.system(size: 13.5))
                                            .foregroundStyle(thread.unreadCount > 0 ? .primary : .secondary)
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    if thread.unreadCount > 0 {
                                        Text("\(thread.unreadCount)")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(.white)
                                            .frame(minWidth: 20, minHeight: 20)
                                            .background(TikTokTheme.accentRed, in: Circle())
                                    } else {
                                        Image(systemName: "camera")
                                            .font(.system(size: 17))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Bottom clearance for floating Liquid Glass Tab Bar
                    Color.clear.frame(height: 110)
                }
            }
            .background(Color(UIColor.systemBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        store.showToast("New group chat")
                    } label: {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(.primary)
                    }
                }
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 5) {
                        Text("Inbox")
                            .font(.system(size: 17.5, weight: .bold))
                        Circle()
                            .fill(Color.green)
                            .frame(width: 7, height: 7)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        store.isSearchPresented = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.primary)
                    }
                }
            }
            .sheet(item: Binding(
                get: { selectedThreadID.flatMap { id in store.inboxThreads.first { $0.id == id } } },
                set: { selectedThreadID = $0?.id }
            )) { thread in
                DirectMessageSheet(threadID: thread.id)
            }
        }
    }

    private var storiesAndNotesRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                // Current User Create Story / Thought Bubble
                Button {
                    store.isCreatePresented = true
                } label: {
                    VStack(spacing: 6) {
                        ZStack(alignment: .bottomTrailing) {
                            CreatorAvatarView(
                                symbol: store.currentUser.avatarSymbol,
                                colors: store.currentUser.avatarColors,
                                size: 62,
                                borderWidth: 0
                            )
                            .overlay(alignment: .top) {
                                Text("Thoughts?")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color(UIColor.secondarySystemBackground), in: Capsule())
                                    .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                                    .offset(y: -14)
                            }

                            Circle()
                                .fill(TikTokTheme.accentCyan)
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Image(systemName: "plus")
                                        .font(.system(size: 11, weight: .black))
                                        .foregroundStyle(.black)
                                )
                                .overlay(Circle().stroke(Color(UIColor.systemBackground), lineWidth: 2))
                        }
                        .padding(.top, 14)

                        Text("Create")
                            .font(.system(size: 12))
                            .foregroundStyle(.primary)
                    }
                }
                .buttonStyle(.plain)

                // Active Friends with Notes
                ForEach(store.inboxThreads) { thread in
                    Button {
                        store.markThreadRead(thread.id)
                        selectedThreadID = thread.id
                    } label: {
                        VStack(spacing: 6) {
                            ZStack(alignment: .bottomTrailing) {
                                CreatorAvatarView(
                                    symbol: thread.participant.avatarSymbol,
                                    colors: thread.participant.avatarColors,
                                    size: 62,
                                    borderWidth: 2,
                                    borderColor: TikTokTheme.accentCyan
                                )
                                .overlay(alignment: .top) {
                                    if let note = thread.noteText {
                                        Text(note)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 4)
                                            .background(Color(UIColor.secondarySystemBackground), in: Capsule())
                                            .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                                            .offset(y: -14)
                                    }
                                }

                                if thread.isOnline {
                                    Circle()
                                        .fill(Color.green)
                                        .frame(width: 15, height: 15)
                                        .overlay(Circle().stroke(Color(UIColor.systemBackground), lineWidth: 2.5))
                                }
                            }
                            .padding(.top, 14)

                            Text(thread.participant.username)
                                .font(.system(size: 12))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .frame(width: 68)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func inboxSystemRow(
        icon: String,
        iconBG: Color,
        title: String,
        subtitle: String,
        badgeCount: Int,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Circle()
                    .fill(iconBG)
                    .frame(width: 52, height: 52)
                    .overlay(
                        Image(systemName: icon)
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(.white)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(TikTokTheme.accentRed, in: Capsule())
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct DirectMessageSheet: View {
    @EnvironmentObject private var store: TikTokStore
    @Environment(\.dismiss) private var dismiss

    let threadID: UUID
    @State private var messageText: String = ""

    private var thread: InboxThread? {
        store.inboxThreads.first { $0.id == threadID }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if let messages = thread?.messages {
                            ForEach(messages) { msg in
                                HStack {
                                    if msg.isFromMe { Spacer(minLength: 48) }
                                    Text(msg.text)
                                        .font(.system(size: 14.5))
                                        .foregroundStyle(msg.isFromMe ? .white : .primary)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .background(
                                            msg.isFromMe
                                                ? AnyShapeStyle(Color(red: 0.12, green: 0.62, blue: 0.98))
                                                : AnyShapeStyle(Color(UIColor.secondarySystemBackground)),
                                            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        )
                                    if !msg.isFromMe { Spacer(minLength: 48) }
                                }
                            }
                        }
                    }
                    .padding(16)
                }

                Divider()

                HStack(spacing: 10) {
                    TextField("Message...", text: $messageText)
                        .font(.system(size: 15))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color(UIColor.secondarySystemBackground), in: Capsule())
                        .submitLabel(.send)
                        .onSubmit(send)

                    Button(action: send) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(TikTokTheme.accentRed, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .navigationTitle(thread?.participant.displayName ?? "Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func send() {
        store.sendMessage(to: threadID, text: messageText)
        messageText = ""
    }
}
