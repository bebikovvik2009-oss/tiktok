import AVFoundation
import SwiftUI

@main
struct TikTokLiquidGlassApp: App {
    @StateObject private var store = TikTokStore()

    init() {
        configureAudioSession()
    }

    var body: some Scene {
        WindowGroup {
            MainTabContainer()
                .environmentObject(store)
        }
    }

    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            // Audio session failure is non-fatal in simulator previews
        }
    }
}
