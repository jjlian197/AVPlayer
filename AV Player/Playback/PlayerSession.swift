import AVFoundation
import Foundation

enum PlaybackState: Equatable {
    case empty
    case ready
    case buffering
    case playing
    case paused
    case failed(String)
}

@MainActor
final class PlayerSession: ObservableObject, Identifiable {
    let id: Int
    let player = AVPlayer()

    @Published private(set) var title: String
    @Published private(set) var hasMedia = false
    @Published private(set) var isPlaying = false
    @Published private(set) var playbackState: PlaybackState = .empty
    @Published var isImporting = false
    @Published var errorMessage: String?

    var isFailed: Bool {
        if case .failed = playbackState { return true }
        return false
    }

    private var securityScopedURL: URL?
    private var currentURL: URL?
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?

    init(id: Int, title: String? = nil) {
        self.id = id
        self.title = title ?? "画面 \(id + 1)"
        player.isMuted = true
        observePlayerTimeControlStatus()
    }

    func load(url: URL, displayName: String? = nil) {
        releaseSecurityScopedResource()

        // 文档提供器可能返回沙盒外 URL；访问权必须覆盖整个播放周期。
        if url.startAccessingSecurityScopedResource() {
            securityScopedURL = url
        }

        currentURL = url
        let playerItem = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: playerItem)
        observeStatus(of: playerItem)
        title = displayName ?? url.deletingPathExtension().lastPathComponent
        hasMedia = true
        isPlaying = false
        playbackState = .buffering
        errorMessage = nil
    }

    func restore(bookmarkData: Data, displayName: String) -> Bool {
        var isStale = false

        do {
            let url = try URL(
                resolvingBookmarkData: bookmarkData,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            guard !isStale else { return false }
            load(url: url, displayName: displayName)
            return true
        } catch {
            errorMessage = "无法恢复文件访问权限，请重新选择视频。"
            return false
        }
    }

    func play() {
        guard hasMedia else { return }
        guard !isFailed else { return }
        if let duration = player.currentItem?.duration.seconds,
           duration.isFinite,
           player.currentTime().seconds >= duration - 0.05 {
            player.seek(to: .zero)
        }
        player.play()
    }

    func pause() {
        player.pause()
    }

    func retry() {
        guard let currentURL else { return }
        let retainedTitle = title
        load(url: currentURL, displayName: retainedTitle)
        play()
    }

    func setMuted(_ isMuted: Bool) {
        player.isMuted = isMuted
    }

    func clear() {
        pause()
        player.replaceCurrentItem(with: nil)
        itemStatusObservation = nil
        releaseSecurityScopedResource()
        currentURL = nil
        title = "画面 \(id + 1)"
        hasMedia = false
        playbackState = .empty
        errorMessage = nil
    }

    private func observeStatus(of item: AVPlayerItem) {
        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self else { return }
                switch item.status {
                case .readyToPlay:
                    self.playbackState = self.isPlaying ? .playing : .ready
                case .failed:
                    let message = item.error?.localizedDescription ?? "视频加载失败。"
                    self.isolateFailedItem(message: message)
                case .unknown:
                    self.playbackState = .buffering
                @unknown default:
                    self.playbackState = .buffering
                }
            }
        }
    }

    private func observePlayerTimeControlStatus() {
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self, self.hasMedia else { return }
                switch player.timeControlStatus {
                case .playing:
                    self.isPlaying = true
                    self.playbackState = .playing
                case .paused:
                    self.isPlaying = false
                    if case .failed = self.playbackState { return }
                    self.playbackState = .paused
                case .waitingToPlayAtSpecifiedRate:
                    self.playbackState = .buffering
                @unknown default:
                    break
                }
            }
        }
    }

    private func releaseSecurityScopedResource() {
        securityScopedURL?.stopAccessingSecurityScopedResource()
        securityScopedURL = nil
    }

    private func isolateFailedItem(message: String) {
        // 失败的 AVPlayerItem 可能继续占用网络和解码资源；保留重试 URL，但立即释放资源，避免拖累其他画面。
        player.pause()
        itemStatusObservation = nil
        player.replaceCurrentItem(with: nil)
        releaseSecurityScopedResource()
        playbackState = .failed(message)
        errorMessage = message
        isPlaying = false
    }

    deinit {
        itemStatusObservation?.invalidate()
        timeControlObservation?.invalidate()
        securityScopedURL?.stopAccessingSecurityScopedResource()
    }
}
