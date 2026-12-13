import AVKit
import SwiftUI
import UniformTypeIdentifiers

struct VideoTileView: View {
    @EnvironmentObject private var store: VideoWallStore
    @ObservedObject var session: PlayerSession
    @State private var isWebDAVBrowserPresented = false
    var showsHeader = true
    var showsPlaybackControls = true
    var onVideoTap: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            if showsHeader {
                header
                    .padding(12)
                    .background(.black.opacity(0.72))
            }

            ZStack {
                Color.black.opacity(0.82)

                if session.hasMedia {
                    if showsPlaybackControls {
                        VideoPlayer(player: session.player)
                    } else {
                        PlayerSurfaceView(player: session.player)
                            .allowsHitTesting(false)

                        if let onVideoTap {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture { onVideoTap() }
                        }
                    }
                } else {
                    emptyState
                }

                playbackStatus
            }
            .aspectRatio(16 / 9, contentMode: .fit)
        }
        .background(.black.opacity(0.82))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay {
            if store.swapSourceSessionID == session.id {
                RoundedRectangle(cornerRadius: 18)
                    .stroke(.blue, lineWidth: 4)
            }
        }
        .hoverEffect()
        .fileImporter(
            isPresented: $session.isImporting,
            allowedContentTypes: VideoFileSupport.contentTypes,
            allowsMultipleSelection: false
        ) { importResult in
            handleImport(importResult)
        }
        .sheet(isPresented: $isWebDAVBrowserPresented) {
            WebDAVBrowserView(
                sourceStore: store.webDAVSourceStore,
                session: session
            )
            .environmentObject(store)
        }
    }

    private var header: some View {
        HStack {
            Text(session.title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())

            Spacer()

            if session.hasMedia {
                Button {
                    store.toggleFocus(for: session)
                } label: {
                    Image(systemName: store.focusedSessionID == session.id
                          ? "arrow.down.right.and.arrow.up.left"
                          : "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.bordered)

                Button {
                    store.activateAudio(for: session)
                } label: {
                    Image(systemName: store.activeAudioSessionID == session.id
                          ? "headphones.circle.fill"
                          : "headphones.circle")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(
                    store.activeAudioSessionID == session.id ? "当前主音频" : "设为主音频"
                )
                .help(store.activeAudioSessionID == session.id ? "当前主音频" : "设为主音频")

                if !store.isDemoMode {
                    Menu {
                        Button("更换视频", systemImage: "folder") {
                            session.isImporting = true
                        }
                        Button("从 WebDAV 更换", systemImage: "network") {
                            isWebDAVBrowserPresented = true
                        }
                        Button("移除", systemImage: "trash", role: .destructive) {
                            store.clear(session)
                        }
                        Button(
                            store.swapSourceSessionID == nil ? "选择交换位置" : "与已选画面交换",
                            systemImage: "arrow.left.arrow.right"
                        ) {
                            store.selectForSwap(session)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    @ViewBuilder
    private var playbackStatus: some View {
        switch session.playbackState {
        case .buffering:
            ProgressView("正在加载…")
                .padding(10)
                .background(.ultraThinMaterial, in: Capsule())
        case .failed(let message):
            HStack {
                Text(message).lineLimit(2)
                Button("重试") { session.retry() }
            }
            .font(.caption)
            .foregroundStyle(.white)
            .padding(8)
            .background(.red.opacity(0.75), in: Capsule())
        default:
            if let notice = session.errorMessage, !notice.isEmpty {
                HStack(spacing: 8) {
                    Text(notice).lineLimit(2)
                    Button("关闭") { session.errorMessage = nil }
                }
                .font(.caption)
                .foregroundStyle(.white)
                .padding(8)
                .background(.orange.opacity(0.85), in: Capsule())
                .padding(8)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }

    private var emptyState: some View {
        Menu {
            Button("本地 / 文件提供器", systemImage: "folder") {
                session.isImporting = true
            }
            Button("WebDAV", systemImage: "network") {
                isWebDAVBrowserPresented = true
            }
            Button("加载示例视频墙", systemImage: "sparkles.tv") {
                store.loadDemoWall()
            }
        } label: {
            VStack(spacing: 12) {
                Image(systemName: "plus.rectangle.on.folder")
                    .font(.system(size: 34))
                Text("选择视频")
                    .font(.headline)
                Text("本地、网盘、NAS 或 WebDAV")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func handleImport(_ importResult: Result<[URL], Error>) {
        do {
            guard let url = try importResult.get().first else { return }
            store.importVideo(from: url, into: session)
        } catch {
            session.errorMessage = "未能打开所选视频。"
        }
    }
}

private struct PlayerSurfaceView: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = false
        controller.videoGravity = .resizeAspect
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player {
            controller.player = player
        }
        controller.showsPlaybackControls = false
    }
}
