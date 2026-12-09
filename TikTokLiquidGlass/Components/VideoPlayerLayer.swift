import AVFoundation
import SwiftUI

final class LoopingPlayerController: ObservableObject {
    let player: AVQueuePlayer
    private var looper: AVPlayerLooper?
    private var timeObserver: Any?

    @Published var isReadyToPlay: Bool = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 15

    private var statusObservation: NSKeyValueObservation?

    init(url: URL?, fallbackDuration: Double) {
        self.player = AVQueuePlayer()
        self.duration = max(fallbackDuration, 1)
        self.player.isMuted = false
        self.player.automaticallyWaitsToMinimizeStalling = true

        if let url {
            let item = AVPlayerItem(url: url)
            self.looper = AVPlayerLooper(player: player, templateItem: item)
            self.statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
                DispatchQueue.main.async {
                    if item.status == .readyToPlay {
                        self?.isReadyToPlay = true
                        let seconds = item.duration.seconds
                        if seconds.isFinite && seconds > 0.5 {
                            self?.duration = seconds
                        }
                    }
                }
            }
        }

        let interval = CMTime(seconds: 0.12, preferredTimescale: 600)
        self.timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            let sec = time.seconds
            if sec.isFinite && sec >= 0 {
                self.currentTime = sec.truncatingRemainder(dividingBy: max(self.duration, 1))
            }
        }
    }

    func updatePlayback(isPlaying: Bool, rate: Double) {
        if isPlaying {
            if player.timeControlStatus != .playing {
                player.play()
            }
            player.rate = Float(rate)
        } else {
            player.pause()
        }
    }

    func seek(to fraction: Double) {
        let clamped = min(max(fraction, 0), 1)
        let targetSeconds = clamped * duration
        let cmTime = CMTime(seconds: targetSeconds, preferredTimescale: 600)
        player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = targetSeconds
    }

    deinit {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        statusObservation?.invalidate()
        player.pause()
    }
}

struct AVPlayerSurfaceView: UIViewRepresentable {
    let player: AVQueuePlayer

    func makeUIView(context: Context) -> PlayerContainerUIView {
        let view = PlayerContainerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: PlayerContainerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerContainerUIView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

/// High-frame-rate generative motion canvas displayed immediately while streaming or offline.
/// Gives rich color dynamics underneath the Liquid Glass bottom bar at all times.
struct CinematicFallbackCanvas: View {
    let palette: [Color]
    let symbol: String
    let tagline: String
    let isPlaying: Bool

    @State private var phase: Double = 0

    var body: some View {
        TimelineView(.animation(paused: !isPlaying)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                LinearGradient(
                    colors: [
                        palette.first ?? .black,
                        palette.count > 1 ? palette[1] : .purple,
                        palette.last ?? .blue
                    ],
                    startPoint: UnitPoint(x: 0.2 + 0.15 * sin(t * 0.45), y: 0.0),
                    endPoint: UnitPoint(x: 0.8 + 0.15 * cos(t * 0.35), y: 1.0)
                )

                // Ambient glowing light orbs moving slowly like cinema bokeh
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height

                    Circle()
                        .fill((palette.last ?? .cyan).opacity(0.42))
                        .frame(width: w * 0.85, height: w * 0.85)
                        .blur(radius: 85)
                        .position(
                            x: w * (0.28 + 0.22 * sin(t * 0.55)),
                            y: h * (0.30 + 0.14 * cos(t * 0.40))
                        )

                    Circle()
                        .fill((palette.count > 1 ? palette[1] : .pink).opacity(0.45))
                        .frame(width: w * 0.78, height: w * 0.78)
                        .blur(radius: 90)
                        .position(
                            x: w * (0.74 + 0.18 * cos(t * 0.50)),
                            y: h * (0.74 + 0.12 * sin(t * 0.48))
                        )
                }

                // Subtle center visual badge while video loads
                VStack(spacing: 12) {
                    Image(systemName: symbol)
                        .font(.system(size: 52, weight: .ultraLight))
                        .foregroundStyle(.white.opacity(0.28))
                        .scaleEffect(1.0 + 0.04 * sin(t * 1.4))

                    Text(tagline)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .tracking(2.8)
                        .foregroundStyle(.white.opacity(0.26))
                }
            }
        }
        .ignoresSafeArea()
    }
}
