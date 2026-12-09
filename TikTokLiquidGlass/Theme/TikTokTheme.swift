import SwiftUI

enum TikTokTheme {
    static let accentRed = Color(red: 254 / 255, green: 44 / 255, blue: 85 / 255)      // #FE2C55
    static let accentCyan = Color(red: 37 / 255, green: 244 / 255, blue: 238 / 255)    // #25F4EE
    static let bookmarkGold = Color(red: 250 / 255, green: 206 / 255, blue: 21 / 255)  // #FACE15
    static let verifiedBlue = Color(red: 32 / 255, green: 213 / 255, blue: 236 / 255)  // #20D5EC
    static let repostYellow = Color(red: 255 / 255, green: 196 / 255, blue: 0 / 255)
    static let surfaceDark = Color(red: 18 / 255, green: 18 / 255, blue: 18 / 255)
    static let cardDark = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
    static let subtleGray = Color(red: 138 / 255, green: 139 / 255, blue: 145 / 255)
    static let lightBackground = Color(UIColor.systemBackground)
}

enum AppTab: Int, CaseIterable, Identifiable {
    case home = 0
    case friends = 1
    case create = 2
    case inbox = 3
    case profile = 4

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .friends: return "Friends"
        case .create: return ""
        case .inbox: return "Inbox"
        case .profile: return "Profile"
        }
    }

    var inactiveIcon: String {
        switch self {
        case .home: return "house"
        case .friends: return "person.2"
        case .create: return "plus"
        case .inbox: return "ellipsis.message"
        case .profile: return "person"
        }
    }

    var activeIcon: String {
        switch self {
        case .home: return "house.fill"
        case .friends: return "person.2.fill"
        case .create: return "plus"
        case .inbox: return "ellipsis.message.fill"
        case .profile: return "person.fill"
        }
    }

    var usesDarkChrome: Bool {
        switch self {
        case .home, .friends:
            return true
        case .create, .inbox, .profile:
            return false
        }
    }
}

enum HomeFeedCategory: String, CaseIterable, Identifiable {
    case explore = "Explore"
    case following = "Following"
    case forYou = "For You"

    var id: String { rawValue }
}

extension Int {
    var tiktokFormatted: String {
        if self >= 1_000_000 {
            let value = Double(self) / 1_000_000.0
            return String(format: value.truncatingRemainder(dividingBy: 1) == 0 ? "%.0fM" : "%.1fM", value)
        } else if self >= 1_000 {
            let value = Double(self) / 1_000.0
            return String(format: value.truncatingRemainder(dividingBy: 1) == 0 ? "%.0fK" : "%.1fK", value)
        }
        return "\(self)"
    }
}

enum Haptics {
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
