import AVFoundation
import Foundation

enum PlaybackState: Equatable {
    case empty, ready, buffering, playing, paused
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
    @Published private(set) var isMuted = true
    @Published var isImporting = false
    @Published var errorMessage: String?

    var isFailed: Bool {
        if case .failed = playbackState { return true }
        return false
    }
    var currentPlaybackTime: TimeInterval {
        player.currentTime().seconds
    }

    private var securityScopedURL: URL?
    private var currentURL: URL?
    @Published private(set) var wantsToPlay = false
    private var failedToEndObserver: NSObjectProtocol?
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?

    init(id: Int, title: String? = nil) {
        self.id = id
        self.title = title ?? "画面 \(id + 1)"
        player.isMuted = true
        observePlayerTimeControlStatus()
    }

    func load(url: URL, displayName: String? = nil) {
        detachNativeItem()
        releaseSecurityScopedResource()
        // 文档访问权限必须覆盖播放周期，切换时不能提前释放。
        if url.startAccessingSecurityScopedResource() { securityScopedURL = url }
        currentURL = url
        wantsToPlay = false
        title = displayName ?? url.deletingPathExtension().lastPathComponent
        hasMedia = true
        isPlaying = false
        playbackState = .buffering
        errorMessage = nil
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        observeStatus(of: item)
    }

    func restore(bookmarkData: Data, displayName: String) -> Bool {
        var isStale = false
        do {
            let url = try URL(resolvingBookmarkData: bookmarkData, options: [],
                              relativeTo: nil, bookmarkDataIsStale: &isStale)
            guard !isStale else { return false }
            load(url: url, displayName: displayName)
            return true
        } catch {
            errorMessage = "无法恢复文件访问权限，请重新选择视频。"
            return false
        }
    }

    func play() {
        guard hasMedia, !isFailed else { return }
        wantsToPlay = true
        if let duration = player.currentItem?.duration.seconds,
           duration.isFinite, player.currentTime().seconds >= duration - 0.05 {
            player.seek(to: .zero)
        }
        player.play()
    }

    func pause() {
        wantsToPlay = false
        player.pause()
        isPlaying = false
        if hasMedia, !isFailed { playbackState = .paused }
    }

    func retry() {
        guard let currentURL else { return }
        load(url: currentURL, displayName: title)
        play()
    }

    func setMuted(_ muted: Bool) {
        isMuted = muted
        player.isMuted = muted
    }

    func clear() {
        wantsToPlay = false
        detachNativeItem()
        releaseSecurityScopedResource()
        currentURL = nil
        title = "画面 \(id + 1)"
        hasMedia = false
        isPlaying = false
        playbackState = .empty
        errorMessage = nil
    }

    private func observeStatus(of item: AVPlayerItem) {
        failedToEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
        ) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, self.player.currentItem === item else { return }
                self.handlePlaybackFailure()
            }
        }
        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                // KVO tasks may arrive after replacement; ignore obsolete items.
                guard let self, self.player.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.playbackState = self.isPlaying ? .playing : .ready
                case .failed:
                    self.handlePlaybackFailure()
                case .unknown:
                    self.playbackState = .buffering
                @unknown default: break
                }
            }
        }
    }

    private func observePlayerTimeControlStatus() {
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let observedItem = player.currentItem
            Task { @MainActor in
                guard let self, self.hasMedia,
                      let observedItem, self.player.currentItem === observedItem else { return }
                switch player.timeControlStatus {
                case .playing:
                    self.isPlaying = true
                    self.playbackState = .playing
                case .paused:
                    self.isPlaying = false
                    if !self.isFailed { self.playbackState = .paused }
                case .waitingToPlayAtSpecifiedRate:
                    self.isPlaying = false
                    self.playbackState = .buffering
                @unknown default: break
                }
            }
        }
    }

    private func handlePlaybackFailure() {
        isPlaying = false
        wantsToPlay = false
        let message = "无法播放此视频，请检查文件格式或网络连接。"
        detachNativeItem()
        releaseSecurityScopedResource()
        playbackState = .failed(message)
        errorMessage = message
    }

    private func detachNativeItem() {
        itemStatusObservation = nil
        if let failedToEndObserver { NotificationCenter.default.removeObserver(failedToEndObserver) }
        failedToEndObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func releaseSecurityScopedResource() {
        securityScopedURL?.stopAccessingSecurityScopedResource()
        securityScopedURL = nil
    }

    deinit {
        if let failedToEndObserver { NotificationCenter.default.removeObserver(failedToEndObserver) }
        itemStatusObservation?.invalidate()
        timeControlObservation?.invalidate()
        securityScopedURL?.stopAccessingSecurityScopedResource()
    }
}
