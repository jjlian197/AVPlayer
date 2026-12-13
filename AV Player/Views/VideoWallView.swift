import RealityKit
import SwiftUI

struct VideoWallView: View {
    @EnvironmentObject private var store: VideoWallStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var isAboutPrivacyPresented = false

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
        .sheet(isPresented: $isAboutPrivacyPresented) {
            AboutPrivacyView()
                .environmentObject(store)
        }
        #if DEBUG
        .task {
            let envMode = ProcessInfo.processInfo.environment["AVPLAYER_SCREENSHOT_MODE"]
            let args = ProcessInfo.processInfo.arguments
            let mode = envMode ?? (
                args.contains("--screenshot-9grid") ? "9grid" :
                args.contains("--screenshot-showcase") ? "showcase" :
                args.contains("--screenshot-quad") ? "quad" :
                args.contains("--screenshot-about") ? "about" :
                args.contains("--screenshot-immersive") ? "immersive" : nil
            )
            if let mode {
                store.loadDemoWall()
                switch mode {
                case "9grid":
                    store.layout = .nine
                    store.presentationStyle = .flat
                case "showcase":
                    store.layout = .nine
                    store.presentationStyle = .showcase
                case "quad":
                    store.layout = .quad
                    store.presentationStyle = .flat
                case "about":
                    store.layout = .quad
                    store.presentationStyle = .flat
                    isAboutPrivacyPresented = true
                case "immersive":
                    await toggleImmersiveSpace()
                default:
                    break
                }
                return
            }
            guard args.contains("--nine-video-smoke-test"),
                  !store.hasAutoEnteredSmokeTest else { return }
            store.hasAutoEnteredSmokeTest = true
            await toggleImmersiveSpace()
        }
        #endif
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Text("AV Player")
                .font(.title2.bold())
                .fixedSize()

            Picker("布局", selection: $store.layout) {
                ForEach(GridLayout.allCases) { layout in
                    Text(layout.title).tag(layout)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 210)
            .disabled(store.focusedSessionID != nil)

            Picker("展示方式", selection: $store.presentationStyle) {
                ForEach(WallPresentationStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 190)
            .disabled(store.focusedSessionID != nil)

            if store.focusedSessionID != nil {
                Button("返回监控墙", systemImage: "rectangle.grid.2x2") {
                    store.focusedSessionID = nil
                }
                .fixedSize()
            }

            Button(
                store.isImmersivePresented ? "退出环绕" : "180° 环绕",
                systemImage: store.isImmersivePresented ? "rectangle.compress.vertical" : "vision.pro"
            ) {
                Task { await toggleImmersiveSpace() }
            }
            .fixedSize()
            .disabled(store.isImmersiveTransitioning)

            Spacer(minLength: 8)

            if store.isDemoMode {
                Button("退出示例", systemImage: "arrow.uturn.backward") {
                    store.exitDemoWall()
                }
                .fixedSize()
            } else {
                Button("示例墙", systemImage: "sparkles.tv") {
                    store.loadDemoWall()
                }
                .fixedSize()
            }
            Button("播放", systemImage: "play.fill") {
                store.playAllVisible()
            }
            .fixedSize()
            .accessibilityLabel("全部播放")
            Button("暂停", systemImage: "pause.fill") {
                store.pauseAll()
            }
            .fixedSize()
            .accessibilityLabel("全部暂停")
            Button(
                store.isAllMuted ? "恢复声音" : "静音",
                systemImage: store.isAllMuted ? "speaker.wave.2.fill" : "speaker.slash.fill"
            ) {
                store.toggleMuteAll()
            }
            .fixedSize()
            .accessibilityLabel(store.isAllMuted ? "恢复声音" : "全部静音")
            Button {
                isAboutPrivacyPresented = true
            } label: {
                Image(systemName: "info.circle")
            }
            .accessibilityLabel("关于与隐私")
            .help("关于与隐私")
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
        guard !store.isImmersiveTransitioning else { return }
        store.isImmersiveTransitioning = true
        defer { store.isImmersiveTransitioning = false }

        if store.isImmersivePresented {
            store.isExitingImmersiveIntentionally = true
            await dismissImmersiveSpace()
            store.reconcileImmersiveDismissed()
            dismissWindow(id: "mini-controls")
            return
        }

        if case .opened = await openImmersiveSpace(id: "video-wall-immersive") {
            store.applyImmersiveOpenState()
            // 仅打开独立小窗，待小窗确认出现后再关闭旧控制台，避免失去控制入口。
            openWindow(id: "mini-controls")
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
            ForEach(store.orderedSessions) { session in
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
        .onAppear {
            store.isImmersivePresented = true
        }
        .onDisappear {
            store.reconcileImmersiveDismissed()
        }
    }

    private func placeScreens(
        in content: RealityViewContent,
        attachments: RealityViewAttachments
    ) {
        let sessions = store.orderedSessions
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
    @State private var isAboutPrivacyPresented = false
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    var body: some View {
        HStack(spacing: 12) {
            Button("全部播放", systemImage: "play.fill") { store.playAllVisible() }
            Button("全部暂停", systemImage: "pause.fill") { store.pauseAll() }
            Button(
                store.isAllMuted ? "恢复声音" : "全部静音",
                systemImage: store.isAllMuted ? "speaker.wave.2.fill" : "speaker.slash.fill"
            ) {
                store.toggleMuteAll()
            }
            Divider().frame(height: 34)
            Button("退出环绕", systemImage: "rectangle.compress.vertical") {
                Task {
                    store.isExitingImmersiveIntentionally = true
                    openWindow(id: "main-controls")
                    await dismissImmersiveSpace()
                    store.reconcileImmersiveDismissed()
                    dismissWindow(id: "mini-controls")
                }
            }
        }
        .buttonStyle(.bordered)
        .padding(18)
        .background(.ultraThinMaterial)
        .onAppear {
            store.isMiniControlsVisible = true
            if store.isImmersivePresented {
                dismissWindow(id: "main-controls")
            }
            #if DEBUG
            print("Mini control window is visible.")
            #endif
        }
        .onDisappear {
            store.isMiniControlsVisible = false
            if store.isImmersivePresented && !store.isExitingImmersiveIntentionally {
                openWindow(id: "main-controls")
            }
        }
        .onChange(of: store.isImmersivePresented) { _, isPresented in
            if !isPresented && !store.isExitingImmersiveIntentionally {
                openWindow(id: "main-controls")
                dismissWindow(id: "mini-controls")
            }
        }
    }
}

private struct AboutPrivacyView: View {
    @EnvironmentObject private var store: VideoWallStore
    @Environment(\.dismiss) private var dismiss
    @State private var statusMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("隐私说明") {
                    Text("AV Player 不会收集、追踪或向第三方上传任何个人数据。")
                    Text("本地播放历史、布局偏好以及 WebDAV 服务器地址与用户名保存在本机 UserDefaults；WebDAV 密码保存在本机 Keychain，且仅发送至你主动配置的 WebDAV 服务器。")
                    Link("在线隐私政策", destination: URL(string: "https://jjlian197.github.io/AVPlayer/privacy.html")!)
                    Link("技术支持与常见问题", destination: URL(string: "https://jjlian197.github.io/AVPlayer/support.html")!)
                }

                Section("WebDAV 凭据管理") {
                    if store.webDAVSourceStore.isConfigured {
                        Button("清除已保存的 WebDAV 配置与密码", role: .destructive) {
                            do {
                                try store.forgetWebDAVSource()
                                statusMessage = "已清除本地 WebDAV 配置与密钥串凭据。"
                            } catch {
                                statusMessage = error.localizedDescription
                            }
                        }
                    } else {
                        Text("当前未保存任何 WebDAV 凭据。")
                            .foregroundStyle(.secondary)
                    }

                    if let statusMessage {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("版本") {
                    LabeledContent("版本", value: "1.0")
                    LabeledContent("示例视频来源", value: "内置合成测试图形（H.264/AAC，静音）")
                }
            }
            .navigationTitle("关于与隐私")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .frame(minWidth: 520, minHeight: 420)
    }
}
