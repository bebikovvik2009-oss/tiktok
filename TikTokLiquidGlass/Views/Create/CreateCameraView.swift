import AVFoundation
import Combine
import SwiftUI

struct CreateCameraView: View {
    @EnvironmentObject private var store: TikTokStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedMode: String = "15s"
    @State private var selectedSound: String = "Add sound"
    @State private var isRecording: Bool = false
    @State private var recordProgress: Double = 0
    @State private var isFlashOn: Bool = false
    @State private var isBeautyOn: Bool = true
    @State private var isFrontCamera: Bool = true
    @State private var showPublishSheet: Bool = false
    @State private var draftCaption: String = ""

    private let modes = ["10m", "60s", "15s", "PHOTO", "TEXT"]
    private let recordTimer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            // Camera Viewfinder (Simulated rich studio viewfinder so it shines on both Simulator & Device)
            CinematicFallbackCanvas(
                palette: isFrontCamera
                    ? [Color(red: 0.09, green: 0.08, blue: 0.16), Color(red: 0.24, green: 0.14, blue: 0.36), Color(red: 0.08, green: 0.36, blue: 0.44)]
                    : [Color(red: 0.06, green: 0.10, blue: 0.14), Color(red: 0.12, green: 0.28, blue: 0.34), Color(red: 0.36, green: 0.18, blue: 0.28)],
                symbol: "camera.viewfinder",
                tagline: isFrontCamera ? "FRONT CAMERA • 1080P 60FPS" : "BACK CAMERA • 4K HDR",
                isPlaying: true
            )

            VStack(spacing: 0) {
                // Top Progress Strip when recording
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.28))
                            .frame(height: 4)
                        Capsule()
                            .fill(TikTokTheme.accentCyan)
                            .frame(width: geo.size.width * recordProgress, height: 4)
                    }
                }
                .frame(height: 4)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .opacity(recordProgress > 0 ? 1 : 0.4)

                // Top Bar: Close | Add Sound | Right Tool Column
                HStack(alignment: .top) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 42, height: 42)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        Haptics.light()
                        selectedSound = selectedSound == "Add sound" ? "Midnight Neon (Trending)" : "Add sound"
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "music.note")
                                .font(.system(size: 13, weight: .bold))
                            Text(selectedSound)
                                .font(.system(size: 13.5, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.42), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)

                    Spacer()

                    // Right-side TikTok Camera Tools
                    VStack(spacing: 18) {
                        cameraTool(icon: "arrow.triangle.2.circlepath.camera", title: "Flip") {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                isFrontCamera.toggle()
                            }
                            Haptics.light()
                        }
                        cameraTool(icon: "bolt\(isFlashOn ? ".fill" : ".slash")", title: "Flash", active: isFlashOn) {
                            isFlashOn.toggle()
                            Haptics.light()
                        }
                        cameraTool(icon: "timer", title: "Timer") {
                            Haptics.light()
                            store.showToast("3s countdown timer set")
                        }
                        cameraTool(icon: "camera.filters", title: "Filters") {
                            Haptics.light()
                            store.showToast("Portrait Vivid filter active")
                        }
                        cameraTool(icon: "sparkles", title: "Retouch", active: isBeautyOn) {
                            isBeautyOn.toggle()
                            Haptics.light()
                        }
                    }
                    .frame(width: 46)
                }
                .padding(.horizontal, 10)
                .padding(.top, 10)

                Spacer()

                // Mode Selector Strip (10m • 60s • 15s • PHOTO • TEXT)
                HStack(spacing: 18) {
                    ForEach(modes, id: \.self) { mode in
                        let selected = (selectedMode == mode)
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                                selectedMode = mode
                            }
                            Haptics.selection()
                        } label: {
                            Text(mode)
                                .font(.system(size: 13, weight: selected ? .bold : .semibold))
                                .foregroundStyle(selected ? .black : .white.opacity(0.85))
                                .padding(.horizontal, selected ? 12 : 4)
                                .padding(.vertical, 5)
                                .background(selected ? Color.white : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 22)

                // Bottom Capture Controls: Effects | Record Shutter | Upload / Checkmark
                HStack(spacing: 42) {
                    Button {
                        Haptics.light()
                        store.showToast("Effects tray opened")
                    } label: {
                        VStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(
                                    LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                                )
                                .frame(width: 38, height: 38)
                                .overlay(
                                    Image(systemName: "wand.and.stars")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(.white)
                                )
                            Text("Effects")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)

                    // Iconic TikTok Red Record Shutter Button
                    Button {
                        toggleRecording()
                    } label: {
                        ZStack {
                            Circle()
                                .strokeBorder(Color.white.opacity(0.92), lineWidth: 5)
                                .frame(width: 82, height: 82)

                            if isRecording {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(TikTokTheme.accentRed)
                                    .frame(width: 34, height: 34)
                            } else {
                                Circle()
                                    .fill(selectedMode == "PHOTO" ? Color.white : TikTokTheme.accentRed)
                                    .frame(width: 66, height: 66)
                            }
                        }
                        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isRecording)
                    }
                    .buttonStyle(.plain)

                    if recordProgress > 0.05 && !isRecording {
                        Button {
                            showPublishSheet = true
                        } label: {
                            VStack(spacing: 6) {
                                Circle()
                                    .fill(TikTokTheme.accentRed)
                                    .frame(width: 38, height: 38)
                                    .overlay(
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 18, weight: .bold))
                                            .foregroundStyle(.white)
                                    )
                                Text("Next")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            showPublishSheet = true
                        } label: {
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(
                                        LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
                                    )
                                    .frame(width: 38, height: 38)
                                    .overlay(
                                        Image(systemName: "photo.on.rectangle")
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(.white)
                                    )
                                Text("Upload")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 30)
            }
        }
        .onReceive(recordTimer) { _ in
            guard isRecording else { return }
            recordProgress = min(recordProgress + 0.008, 1.0)
            if recordProgress >= 1.0 {
                isRecording = false
                showPublishSheet = true
            }
        }
        .sheet(isPresented: $showPublishSheet) {
            publishDraftSheet
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    private var publishDraftSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    TextField("Describe your post, add #hashtags...", text: $draftCaption, axis: .vertical)
                        .lineLimit(4...6)
                        .font(.system(size: 15))
                        .frame(maxWidth: .infinity)

                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(LinearGradient(colors: [TikTokTheme.accentCyan, TikTokTheme.accentRed], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 74, height: 98)
                        .overlay(
                            Image(systemName: "play.fill")
                                .foregroundStyle(.white)
                        )
                }

                Divider()

                HStack {
                    Image(systemName: "music.note")
                    Text(selectedSound == "Add sound" ? "Original sound - \(store.currentUser.username)" : selectedSound)
                        .font(.system(size: 14, weight: .medium))
                    Spacer()
                }
                .foregroundStyle(.secondary)

                Spacer()

                Button {
                    let finalSound = selectedSound == "Add sound"
                        ? "Original sound - \(store.currentUser.username)"
                        : selectedSound
                    store.publishDraftVideo(caption: draftCaption, sound: finalSound)
                    showPublishSheet = false
                    dismiss()
                } label: {
                    Text("Post")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(TikTokTheme.accentRed, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(18)
            .navigationTitle("Post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        showPublishSheet = false
                    }
                }
            }
        }
    }

    private func toggleRecording() {
        Haptics.medium()
        if selectedMode == "PHOTO" {
            showPublishSheet = true
            return
        }
        isRecording.toggle()
        if !isRecording && recordProgress > 0.05 {
            showPublishSheet = true
        }
    }

    private func cameraTool(icon: String, title: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(active ? TikTokTheme.accentCyan : .white)
                    .shadow(color: .black.opacity(0.45), radius: 3)
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 2)
            }
        }
        .buttonStyle(.plain)
    }
}
