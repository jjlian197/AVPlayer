import RealityKit
import SwiftUI

struct VideoWallView: View {
    @EnvironmentObject private var store: VideoWallStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(spacing: 18) {
            toolbar

            GeometryReader { geometry in
                if store.isImmersivePresented {
                    immersiveControlPanel
                        .frame(width: geometry.size.width, height: geometry.size.height)
                } else if store.presentationStyle == .showcase && store.focusedSessionID == nil {
                    HStack(spacing: 10) {
                        ForEach(Array(store.visibleSessions.enumerated()), id: \.element.id) { index, session in
                            VideoTileView(session: session, showsHeader: false)
                                .frame(maxWidth: .infinity)
                                .rotation3DEffect(
                                    showcaseAngle(for: index),
                                    axis: (x: 0, y: 1, z: 0)
                                )
                                .offset(z: showcaseDepth(for: index))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 72)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                } else {
                    let spacing: CGFloat = 14
                    let columns = Array(
                        repeating: GridItem(.flexible(), spacing: spacing),
                        count: store.effectiveColumnCount
                    )

                    ScrollView {
                        LazyVGrid(columns: columns, spacing: spacing) {
                            ForEach(store.visibleSessions) { session in
                                VideoTileView(session: session)
                            }
                        }
                        .padding(4)
                        .frame(minHeight: geometry.size.height, alignment: .top)
                    }
                }
            }
        }
        .padding(24)
        .background {
            LinearGradient(
                colors: [.black.opacity(0.25), .blue.opacity(0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active && !store.isImmersivePresented {
                store.pauseAll()
            }
        }
        .task {
            guard ProcessInfo.processInfo.arguments.contains("--nine-video-smoke-test"),
                  !store.hasAutoEnteredSmokeTest else { return }
            store.hasAutoEnteredSmokeTest = true
            await toggleImmersiveSpace()
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Text("AV Player")
                .font(.title2.bold())

            Picker("布局", selection: $store.layout) {
                ForEach(GridLayout.allCases) { layout in
                    Text(layout.title).tag(layout)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 300)
            .disabled(store.focusedSessionID != nil)

            Picker("展示方式", selection: $store.presentationStyle) {
                ForEach(WallPresentationStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 180)
            .disabled(store.focusedSessionID != nil)

            if store.focusedSessionID != nil {
                Button("返回监控墙", systemImage: "rectangle.grid.2x2") {
                    store.focusedSessionID = nil
                }
            }

            Button(
                store.isImmersivePresented ? "退出环绕" : "进入 180° 环绕",
                systemImage: store.isImmersivePresented ? "rectangle.compress.vertical" : "vision.pro"
            ) {
                Task { await toggleImmersiveSpace() }
            }

            Spacer()

            Button("全部播放", systemImage: "play.fill") {
                store.playAllVisible()
            }
            Button("全部暂停", systemImage: "pause.fill") {
                store.pauseAll()
            }
            Button("全部静音", systemImage: "speaker.slash.fill") {
                store.muteAll()
            }
        }
    }

    private func showcaseAngle(for index: Int) -> Angle {
        let sessionCount = store.visibleSessions.count
        guard sessionCount > 1 else { return .zero }

        let center = Double(sessionCount - 1) / 2
        let normalizedPosition = (Double(index) - center) / max(center, 1)
        return .degrees(-normalizedPosition * 32)
    }

    private func showcaseDepth(for index: Int) -> CGFloat {
        let sessionCount = store.visibleSessions.count
        guard sessionCount > 1 else { return 0 }

        let center = CGFloat(sessionCount - 1) / 2
        let normalizedDistance = abs(CGFloat(index) - center) / max(center, 1)

        // 单排弧幕两翼显著靠近用户，九路连续形成包围曲线。
        return normalizedDistance * normalizedDistance * 180
    }

    private func toggleImmersiveSpace() async {
        if store.isImmersivePresented {
            store.clearImmersiveFocus()
            await dismissImmersiveSpace()
            store.isImmersivePresented = false
            return
        }

        store.layout = .nine
        store.presentationStyle = .showcase
        if case .opened = await openImmersiveSpace(id: "video-wall-immersive") {
            store.isImmersivePresented = true
            // 独立小窗口始终位于视野中；旧控制台关闭后不会遮住环绕画面。
            openWindow(id: "mini-controls")
            dismissWindow(id: "main-controls")
        }
    }

    private var immersiveControlPanel: some View {
        VStack(spacing: 28) {
            ContentUnavailableView(
                "180° 环绕正在显示",
                systemImage: "vision.pro",
                description: Text("九块视频屏幕已放置在沉浸空间中。")
            )

            VStack(spacing: 18) {
                HStack {
                    Label("远近", systemImage: "arrow.left.and.right")
                        .frame(width: 100, alignment: .leading)
                    Slider(value: $store.immersiveRadius, in: 2.0...5.0, step: 0.1)
                    Text("\(store.immersiveRadius, specifier: "%.1f") 米")
                        .monospacedDigit()
                        .frame(width: 70, alignment: .trailing)
                }

                HStack {
                    Label("屏幕大小", systemImage: "rectangle.expand.vertical")
                        .frame(width: 100, alignment: .leading)
                    Slider(value: $store.immersiveScreenScale, in: 0.8...1.6, step: 0.05)
                    Text("\(store.immersiveScreenScale, specifier: "%.2f") 倍")
                        .monospacedDigit()
                        .frame(width: 70, alignment: .trailing)
                }
            }
            .frame(maxWidth: 640)
            .padding(24)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
        }
    }
}

struct ImmersiveVideoWallView: View {
    @EnvironmentObject private var store: VideoWallStore

    var body: some View {
        RealityView { content, attachments in
            placeScreens(in: content, attachments: attachments)
        } update: { content, attachments in
            placeScreens(in: content, attachments: attachments)
        } attachments: {
            ForEach(store.sessions) { session in
                Attachment(id: session.id) {
                    VideoTileView(
                        session: session,
                        showsHeader: false,
                        showsPlaybackControls: false,
                        onVideoTap: { store.toggleImmersiveFocus(for: session) }
                    )
                    .environmentObject(store)
                    .frame(width: 850, height: 478)
                    .contentShape(Rectangle())
                    .hoverEffect()
                }
            }

        }
    }

    private func placeScreens(
        in content: RealityViewContent,
        attachments: RealityViewAttachments
    ) {
        let sessions = store.sessions
        let radius = Float(store.immersiveRadius)
        let screenScale = Float(store.immersiveScreenScale)
        let centerIndex = Float(sessions.count - 1) / 2

        for (index, session) in sessions.enumerated() {
            guard let screen = attachments.entity(for: session.id) else { continue }

            let isFocused = store.immersiveFocusedSessionID == session.id
            screen.isEnabled = store.immersiveFocusedSessionID == nil || isFocused

            if isFocused {
                // 单屏模式移到视线正前方放大；保留同一附件以避免重建播放器。
                screen.position = [0, 1.45, -2.15]
                screen.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
                screen.scale = [2.8, 2.8, 2.8]
                if screen.parent == nil { content.add(screen) }
                continue
            }

            let normalizedIndex = (Float(index) - centerIndex) / max(centerIndex, 1)
            let angle = normalizedIndex * Float.pi * 4 / 9
            screen.position = [radius * sin(angle), 1.45, -radius * cos(angle)]
            screen.orientation = simd_quatf(angle: -angle, axis: [0, 1, 0])
            screen.scale = [screenScale, screenScale, screenScale]

            if screen.parent == nil {
                content.add(screen)
            }
        }

    }
}

struct MiniControlBarView: View {
    @EnvironmentObject private var store: VideoWallStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    var body: some View {
        HStack(spacing: 12) {
            Button("全部播放", systemImage: "play.fill") { store.playAllVisible() }
            Button("全部暂停", systemImage: "pause.fill") { store.pauseAll() }
            Button(
                store.isAllMuted ? "恢复声音" : "全部静音",
                systemImage: store.isAllMuted ? "speaker.wave.2.fill" : "speaker.slash.fill"
            ) {
                if store.isAllMuted {
                    store.unmuteAll()
                } else {
                    store.muteAll()
                }
            }
            Divider().frame(height: 34)
            Button("退出环绕", systemImage: "rectangle.compress.vertical") {
                Task {
                    store.clearImmersiveFocus()
                    openWindow(id: "main-controls")
                    await dismissImmersiveSpace()
                    store.isImmersivePresented = false
                    dismissWindow(id: "mini-controls")
                }
            }
        }
        .buttonStyle(.bordered)
        .padding(18)
        .background(.ultraThinMaterial)
        .onAppear { print("Mini control window is visible.") }
    }
}
