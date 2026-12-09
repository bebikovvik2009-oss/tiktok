import SwiftUI

/// Authentic iOS 26 Liquid Glass bottom tab bar styled 1:1 for TikTok's 5-tab layout.
/// Uses native `GlassEffectContainer` + `.glassEffect(.regular.interactive())` on iOS 26+,
/// with an optically rich multi-layer Liquid Glass refraction fallback on iOS 17/18.
struct LiquidGlassTabBar: View {
    @Binding var selectedTab: AppTab
    let unreadCount: Int
    let isDarkChrome: Bool
    let onCreateTapped: () -> Void

    @Namespace private var glassLensNamespace
    @State private var dragLocationX: CGFloat? = nil
    @State private var hoveredTab: AppTab? = nil
    @State private var barWidth: CGFloat = 1
    @State private var createButtonPressed = false

    private let barHeight: CGFloat = 62

    private var effectiveHighlightedTab: AppTab {
        hoveredTab ?? selectedTab
    }

    var body: some View {
        Group {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                nativeLiquidGlassBar
            } else {
                fallbackLiquidGlassBar
            }
            #else
            fallbackLiquidGlassBar
            #endif
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
        .accessibilityElement(children: .contain)
    }

    // MARK: - iOS 26 Native Liquid Glass Implementation

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private var nativeLiquidGlassBar: some View {
        GlassEffectContainer(spacing: 12) {
            tabItemsRow(useNativeGlassLens: true)
                .frame(height: barHeight)
                .padding(.horizontal, 6)
                .background {
                    // Subtle adaptive contrast tint behind the native glass so white/dark icons stay ultra-legible over bright or dark video frames
                    Capsule()
                        .fill(isDarkChrome ? Color.black.opacity(0.24) : Color.white.opacity(0.28))
                }
                .glassEffect(.regular.interactive(), in: .capsule)
                .shadow(color: Color.black.opacity(isDarkChrome ? 0.32 : 0.12), radius: 18, x: 0, y: 8)
                .simultaneousGesture(liquidTabDragGesture)
        }
    }
    #endif

    // MARK: - iOS 17/18 High-Fidelity Liquid Glass Fallback

    private var fallbackLiquidGlassBar: some View {
        tabItemsRow(useNativeGlassLens: false)
            .frame(height: barHeight)
            .padding(.horizontal, 6)
            .background {
                ZStack {
                    // 1. Frosted adaptive material core
                    Capsule()
                        .fill(isDarkChrome ? .ultraThinMaterial : .regularMaterial)
                        .environment(\.colorScheme, isDarkChrome ? .dark : .light)

                    // 2. Optical liquid tint
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: isDarkChrome
                                    ? [
                                        Color.white.opacity(0.14),
                                        Color.black.opacity(0.22),
                                        Color.white.opacity(0.06)
                                    ]
                                    : [
                                        Color.white.opacity(0.72),
                                        Color.white.opacity(0.45),
                                        Color.white.opacity(0.62)
                                    ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )

                    // 3. Top inner liquid specular sheen
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isDarkChrome ? 0.24 : 0.70),
                                    Color.white.opacity(0.0)
                                ],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                        .padding(1.5)

                    // 4. Fresnel refractive rim border (subtle chromatic highlight)
                    Capsule()
                        .strokeBorder(
                            AngularGradient(
                                gradient: Gradient(stops: [
                                    .init(color: Color.white.opacity(isDarkChrome ? 0.60 : 0.95), location: 0.00),
                                    .init(color: TikTokTheme.accentCyan.opacity(isDarkChrome ? 0.24 : 0.16), location: 0.18),
                                    .init(color: Color.white.opacity(isDarkChrome ? 0.10 : 0.32), location: 0.38),
                                    .init(color: Color.white.opacity(isDarkChrome ? 0.44 : 0.85), location: 0.56),
                                    .init(color: TikTokTheme.accentRed.opacity(isDarkChrome ? 0.22 : 0.14), location: 0.76),
                                    .init(color: Color.white.opacity(isDarkChrome ? 0.60 : 0.95), location: 1.00)
                                ]),
                                center: .center
                            ),
                            lineWidth: 1.15
                        )
                }
            }
            .shadow(color: Color.black.opacity(isDarkChrome ? 0.42 : 0.14), radius: 22, x: 0, y: 10)
            .shadow(color: Color.black.opacity(isDarkChrome ? 0.18 : 0.05), radius: 4, x: 0, y: 1)
            .simultaneousGesture(liquidTabDragGesture)
    }

    // MARK: - Shared Tab Items Row

    @ViewBuilder
    private func tabItemsRow(useNativeGlassLens: Bool) -> some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(AppTab.allCases) { tab in
                    if tab == .create {
                        createTabButton
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        standardTabButton(tab: tab, useNativeGlassLens: useNativeGlassLens)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .onAppear { barWidth = max(geo.size.width, 1) }
            .onChange(of: geo.size.width) { _, newValue in
                barWidth = max(newValue, 1)
            }
        }
    }

    private func standardTabButton(tab: AppTab, useNativeGlassLens: Bool) -> some View {
        let isSelected = (effectiveHighlightedTab == tab)
        let isDraggingOver = (hoveredTab == tab && dragLocationX != nil)

        return Button {
            selectTab(tab)
        } label: {
            ZStack {
                if isSelected {
                    activeGlassLens(useNativeGlassLens: useNativeGlassLens, isExpanded: isDraggingOver)
                        .matchedGeometryEffect(id: "ActiveLiquidLens", in: glassLensNamespace)
                        .padding(.horizontal, 3)
                        .padding(.vertical, 5)
                }

                VStack(spacing: 2.5) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: isSelected ? tab.activeIcon : tab.inactiveIcon)
                            .font(.system(size: 20, weight: isSelected ? .semibold : .regular))
                            .symbolRenderingMode(.hierarchical)
                            .scaleEffect(isDraggingOver ? 1.16 : (isSelected ? 1.04 : 0.98))

                        if tab == .inbox && unreadCount > 0 {
                            Text(unreadCount > 99 ? "99+" : "\(unreadCount)")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1.5)
                                .background(TikTokTheme.accentRed, in: Capsule())
                                .offset(x: 10, y: -5)
                        }
                    }

                    Text(tab.title)
                        .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(foregroundColor(isSelected: isSelected))
                .animation(.spring(response: 0.30, dampingFraction: 0.72), value: isSelected)
                .animation(.spring(response: 0.22, dampingFraction: 0.70), value: isDraggingOver)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func activeGlassLens(useNativeGlassLens: Bool, isExpanded: Bool) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), useNativeGlassLens {
            Capsule()
                .fill(
                    isDarkChrome
                        ? Color.white.opacity(isExpanded ? 0.24 : 0.16)
                        : Color.black.opacity(isExpanded ? 0.10 : 0.07)
                )
                .glassEffect(.clear, in: .capsule)
                .glassEffectID("ActiveLiquidLens", in: glassLensNamespace)
                .scaleEffect(isExpanded ? 1.08 : 1.0)
        } else {
            fallbackActiveGlassLens(isExpanded: isExpanded)
        }
        #else
        fallbackActiveGlassLens(isExpanded: isExpanded)
        #endif
    }

    private func fallbackActiveGlassLens(isExpanded: Bool) -> some View {
        Capsule()
            .fill(
                LinearGradient(
                    colors: isDarkChrome
                        ? [
                            Color.white.opacity(isExpanded ? 0.30 : 0.22),
                            Color.white.opacity(isExpanded ? 0.14 : 0.08)
                        ]
                        : [
                            Color.white.opacity(0.95),
                            Color.white.opacity(0.68)
                        ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        Color.white.opacity(isDarkChrome ? 0.35 : 0.85),
                        lineWidth: 0.8
                    )
            )
            .shadow(
                color: Color.black.opacity(isDarkChrome ? 0.22 : 0.08),
                radius: isExpanded ? 10 : 5,
                x: 0,
                y: 2
            )
            .scaleEffect(isExpanded ? 1.08 : 1.0)
    }

    // MARK: - Iconic TikTok Center "+" Create Button

    private var createTabButton: some View {
        Button {
            Haptics.medium()
            withAnimation(.spring(response: 0.22, dampingFraction: 0.6)) {
                createButtonPressed = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                    createButtonPressed = false
                }
                onCreateTapped()
            }
        } label: {
            ZStack {
                // TikTok signature Cyan left layer
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(TikTokTheme.accentCyan)
                    .frame(width: 44, height: 30)
                    .offset(x: -3.4)

                // TikTok signature Red/Pink right layer
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(TikTokTheme.accentRed)
                    .frame(width: 44, height: 30)
                    .offset(x: 3.4)

                // Center pill (crisp white on dark chrome, obsidian on light chrome — exact TikTok behavior!)
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isDarkChrome ? Color.white : Color(red: 0.09, green: 0.09, blue: 0.10))
                    .frame(width: 44, height: 30)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color.white.opacity(isDarkChrome ? 0.55 : 0.20), lineWidth: 0.7)
                    )
                    .shadow(color: Color.black.opacity(0.18), radius: 4, x: 0, y: 2)

                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(isDarkChrome ? Color.black : Color.white)
            }
            .scaleEffect(createButtonPressed ? 0.88 : 1.0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Create")
    }

    // MARK: - Interactive Liquid Drag-Across-Tabs Gesture

    private var liquidTabDragGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                dragLocationX = value.location.x
                let fraction = min(max(value.location.x / max(barWidth, 1), 0), 0.999)
                let index = Int(fraction * Double(AppTab.allCases.count))
                if let tab = AppTab(rawValue: index), tab != .create, hoveredTab != tab {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.72)) {
                        hoveredTab = tab
                    }
                    Haptics.selection()
                }
            }
            .onEnded { _ in
                if let target = hoveredTab, target != .create {
                    selectTab(target)
                }
                withAnimation(.spring(response: 0.28, dampingFraction: 0.76)) {
                    hoveredTab = nil
                    dragLocationX = nil
                }
            }
    }

    private func selectTab(_ tab: AppTab) {
        guard tab != .create else {
            onCreateTapped()
            return
        }
        if selectedTab != tab {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.76)) {
                selectedTab = tab
            }
            Haptics.selection()
        } else {
            Haptics.light()
        }
    }

    private func foregroundColor(isSelected: Bool) -> Color {
        if isDarkChrome {
            return isSelected ? .white : .white.opacity(0.68)
        } else {
            return isSelected ? .primary : .primary.opacity(0.54)
        }
    }
}
