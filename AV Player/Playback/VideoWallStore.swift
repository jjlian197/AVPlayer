import Foundation

@MainActor
final class VideoWallStore: ObservableObject {
    @Published var layout: GridLayout {
        didSet { preferences.set(layout.rawValue, forKey: PreferenceKey.layout) }
    }
    @Published var presentationStyle: WallPresentationStyle {
        didSet { preferences.set(presentationStyle.rawValue, forKey: PreferenceKey.presentationStyle) }
    }
    @Published var immersiveRadius: Double {
        didSet { preferences.set(immersiveRadius, forKey: PreferenceKey.immersiveRadius) }
    }
    @Published var immersiveScreenScale: Double {
        didSet { preferences.set(immersiveScreenScale, forKey: PreferenceKey.immersiveScreenScale) }
    }
    @Published var isImmersivePresented = false
    @Published var immersiveFocusedSessionID: Int?
    var hasAutoEnteredSmokeTest = false
    private var playingSessionIDsBeforeImmersiveFocus = Set<Int>()
    @Published private(set) var isAllMuted = false
    private var audibleSessionIDsBeforeMute = Set<Int>()
    @Published private(set) var activeAudioSessionID: Int?
    @Published var focusedSessionID: Int?
    @Published private(set) var swapSourceSessionID: Int?
    @Published private var sessionOrder: [Int]

    let sessions: [PlayerSession]
    let webDAVSourceStore = WebDAVSourceStore()

    private let preferences: UserDefaults

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        layout = GridLayout(rawValue: preferences.integer(forKey: PreferenceKey.layout)) ?? .quad
        presentationStyle = WallPresentationStyle(
            rawValue: preferences.string(forKey: PreferenceKey.presentationStyle) ?? ""
        ) ?? .flat
        immersiveRadius = preferences.object(forKey: PreferenceKey.immersiveRadius) as? Double ?? 3.4
        immersiveScreenScale = preferences.object(forKey: PreferenceKey.immersiveScreenScale) as? Double ?? 1.6
        sessionOrder = preferences.array(forKey: PreferenceKey.sessionOrder) as? [Int] ?? Array(0..<9)
        sessions = (0..<9).map { PlayerSession(id: $0) }
        isAllMuted = sessions.allSatisfy { $0.player.isMuted }
        normalizeSessionOrder()
        restoreSessions()
        seedTestVideosIfNeeded()
        loadNineVideoSmokeTestIfRequested()
    }

    var visibleSessions: [PlayerSession] {
        if let focusedSessionID, let session = sessions.first(where: { $0.id == focusedSessionID }) {
            return [session]
        }
        return sessionOrder.prefix(layout.rawValue).compactMap { id in
            sessions.first(where: { $0.id == id })
        }
    }

    var effectiveColumnCount: Int {
        focusedSessionID == nil ? layout.columnCount : 1
    }

    func importVideo(from url: URL, into session: PlayerSession) {
        preferences.removeObject(forKey: PreferenceKey.remoteVideo(session.id))

        let didStartAccessingSecurityScope = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessingSecurityScope {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let bookmark = try url.bookmarkData(
                // 必须在文档选择器授予的临时沙盒权限仍然有效时创建书签，否则选择会直接失败。
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            session.load(url: url)
            save(bookmark: bookmark, title: session.title, for: session.id)
        } catch {
            session.load(url: url)
            session.errorMessage = "视频已打开，但下次启动可能需要重新选择。"
        }
    }

    func importWebDAVVideo(from url: URL, displayName: String, into session: PlayerSession) {
        do {
            let playbackURL = try webDAVSourceStore.playbackURL(for: url)
            session.load(url: playbackURL, displayName: displayName)
            preferences.removeObject(forKey: PreferenceKey.bookmark(session.id))
            preferences.set(url.absoluteString, forKey: PreferenceKey.remoteVideo(session.id))
            preferences.set(displayName, forKey: PreferenceKey.title(session.id))
        } catch {
            session.errorMessage = error.localizedDescription
        }
    }

    func activateAudio(for session: PlayerSession) {
        activeAudioSessionID = session.id
        sessions.forEach { $0.setMuted($0.id != session.id) }
        isAllMuted = false
    }

    func playAllVisible() {
        if let immersiveFocusedSessionID,
           let focusedSession = sessions.first(where: { $0.id == immersiveFocusedSessionID }) {
            if !focusedSession.isFailed {
                focusedSession.play()
            }
            return
        }
        visibleSessions
            .filter { !$0.isFailed }
            .forEach { $0.play() }
    }

    func pauseAll() {
        sessions.forEach { $0.pause() }
    }

    func muteAll() {
        guard !isAllMuted else { return }
        audibleSessionIDsBeforeMute = Set(sessions.filter { !$0.player.isMuted }.map(\.id))
        activeAudioSessionID = nil
        sessions.forEach { $0.setMuted(true) }
        isAllMuted = true
    }

    func unmuteAll() {
        guard isAllMuted else { return }
        if audibleSessionIDsBeforeMute.isEmpty {
            let preferredSessionID = immersiveFocusedSessionID ?? sessionOrder.prefix(layout.rawValue).first
            sessions.forEach { $0.setMuted($0.id != preferredSessionID) }
            activeAudioSessionID = preferredSessionID
        } else {
            sessions.forEach { $0.setMuted(!audibleSessionIDsBeforeMute.contains($0.id)) }
            activeAudioSessionID = audibleSessionIDsBeforeMute.count == 1
                ? audibleSessionIDsBeforeMute.first
                : nil
        }
        audibleSessionIDsBeforeMute.removeAll()
        isAllMuted = false
    }

    func toggleImmersiveFocus(for session: PlayerSession) {
        print("Immersive focus toggle requested for channel \(session.id + 1).")
        if immersiveFocusedSessionID == session.id {
            immersiveFocusedSessionID = nil
            for otherSession in sessions where playingSessionIDsBeforeImmersiveFocus.contains(otherSession.id) {
                otherSession.play()
            }
            playingSessionIDsBeforeImmersiveFocus.removeAll()
            return
        }

        if immersiveFocusedSessionID == nil {
            playingSessionIDsBeforeImmersiveFocus = Set(sessions.filter(\.isPlaying).map(\.id))
        }
        immersiveFocusedSessionID = session.id
        for otherSession in sessions where otherSession.id != session.id {
            otherSession.pause()
        }
        session.play()
    }

    func clearImmersiveFocus() {
        guard let focusedSession = sessions.first(where: { $0.id == immersiveFocusedSessionID }) else { return }
        toggleImmersiveFocus(for: focusedSession)
    }

    func toggleFocus(for session: PlayerSession) {
        focusedSessionID = focusedSessionID == session.id ? nil : session.id
    }

    func selectForSwap(_ session: PlayerSession) {
        guard let sourceID = swapSourceSessionID else {
            swapSourceSessionID = session.id
            return
        }
        defer { swapSourceSessionID = nil }
        guard sourceID != session.id,
              let sourceIndex = sessionOrder.firstIndex(of: sourceID),
              let destinationIndex = sessionOrder.firstIndex(of: session.id) else { return }

        sessionOrder.swapAt(sourceIndex, destinationIndex)
        preferences.set(sessionOrder, forKey: PreferenceKey.sessionOrder)
    }

    func clear(_ session: PlayerSession) {
        session.clear()
        preferences.removeObject(forKey: PreferenceKey.bookmark(session.id))
        preferences.removeObject(forKey: PreferenceKey.remoteVideo(session.id))
        preferences.removeObject(forKey: PreferenceKey.title(session.id))
        if activeAudioSessionID == session.id { activeAudioSessionID = nil }
        if focusedSessionID == session.id { focusedSessionID = nil }
    }

    private func save(bookmark: Data, title: String, for id: Int) {
        preferences.set(bookmark, forKey: PreferenceKey.bookmark(id))
        preferences.set(title, forKey: PreferenceKey.title(id))
    }

    private func restoreSessions() {
        for session in sessions {
            if let remoteVideoURL = savedRemoteVideoURL(for: session) {
                let title = preferences.string(forKey: PreferenceKey.title(session.id))
                    ?? "画面 \(session.id + 1)"
                do {
                    let playbackURL = try webDAVSourceStore.playbackURL(for: remoteVideoURL)
                    session.load(url: playbackURL, displayName: title)
                } catch {
                    session.errorMessage = "WebDAV 凭据不可用，请重新打开该视频。"
                }
                continue
            }

            guard let bookmark = preferences.data(forKey: PreferenceKey.bookmark(session.id)) else { continue }
            let title = preferences.string(forKey: PreferenceKey.title(session.id)) ?? "画面 \(session.id + 1)"
            if !session.restore(bookmarkData: bookmark, displayName: title) {
                preferences.removeObject(forKey: PreferenceKey.bookmark(session.id))
            }
        }
    }

    private func savedRemoteVideoURL(for session: PlayerSession) -> URL? {
        guard let urlString = preferences.string(forKey: PreferenceKey.remoteVideo(session.id)) else {
            return nil
        }
        return URL(string: urlString)
    }

    private func normalizeSessionOrder() {
        // 持久化数据可能来自旧版本；过滤重复或越界 ID，并补齐九个位置。
        let validIDs = Set(sessions.map(\.id))
        var normalized: [Int] = []
        for id in sessionOrder where validIDs.contains(id) && !normalized.contains(id) {
            normalized.append(id)
        }
        normalized.append(contentsOf: sessions.map(\.id).filter { !normalized.contains($0) })
        sessionOrder = normalized
    }

    private func seedTestVideosIfNeeded() {
        guard !preferences.bool(forKey: PreferenceKey.hasSeededTestVideos),
              sessions.allSatisfy({ !$0.hasMedia }) else { return }

        let videoURLs = testVideoURLs()
        guard !videoURLs.isEmpty else { return }

        guard sessions.allSatisfy({ !$0.hasMedia }) else {
            preferences.set(true, forKey: PreferenceKey.hasSeededTestVideos)
            return
        }

        layout = .nine
        for (session, videoURL) in zip(sessions, videoURLs) {
            do {
                let bookmark = try videoURL.bookmarkData(
                    options: [],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
                session.load(url: videoURL)
                save(bookmark: bookmark, title: session.title, for: session.id)
            } catch {
                session.load(url: videoURL)
                session.errorMessage = "测试视频已打开，但下次启动可能需要重新选择。"
            }
        }
        preferences.set(true, forKey: PreferenceKey.hasSeededTestVideos)
    }

    private func loadNineVideoSmokeTestIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("--nine-video-smoke-test") else { return }

        let videoURLs = testVideoURLs()

        guard videoURLs.count == sessions.count else {
            print("Nine-video smoke test skipped: expected 9 MP4 files, found \(videoURLs.count).")
            return
        }

        // 仅在显式测试启动参数下自动装片，避免改变用户的正常启动和书签恢复流程。
        layout = .nine
        for (session, videoURL) in zip(sessions, videoURLs) {
            session.load(url: videoURL)
            session.play()
        }
        print("Nine-video smoke test started with 9 local MP4 files.")

        Task { @MainActor [sessions] in
            try? await Task.sleep(for: .seconds(8))
            for session in sessions {
                let elapsedSeconds = session.player.currentTime().seconds
                print(
                    "Smoke test channel \(session.id + 1): " +
                    "state=\(session.playbackState), elapsed=\(elapsedSeconds)"
                )
            }
        }
    }

    private func testVideoURLs() -> [URL] {
        let testVideoDirectory = URL.documentsDirectory.appending(path: "TestVideos", directoryHint: .isDirectory)
        let supportedExtensions: Set<String> = ["mp4", "mov", "m4v"]

        guard let videoURLs = try? FileManager.default.contentsOfDirectory(
            at: testVideoDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return Array(videoURLs
            .filter { supportedExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .prefix(sessions.count))
    }
}

private enum PreferenceKey {
    static let layout = "videoWall.layout"
    static let presentationStyle = "videoWall.presentationStyle"
    static let immersiveRadius = "videoWall.immersiveRadius"
    static let immersiveScreenScale = "videoWall.immersiveScreenScale"
    static let sessionOrder = "videoWall.sessionOrder"
    static let hasSeededTestVideos = "videoWall.hasSeededTestVideos"
    static func bookmark(_ id: Int) -> String { "videoWall.slot.\(id).bookmark" }
    static func remoteVideo(_ id: Int) -> String { "videoWall.slot.\(id).remoteVideo" }
    static func title(_ id: Int) -> String { "videoWall.slot.\(id).title" }
}
