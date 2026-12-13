import Foundation

@MainActor
final class VideoWallStore: ObservableObject {
    @Published var layout: GridLayout {
        didSet {
            if !isDemoMode && !isApplyingImmersiveLayout {
                preferences.set(layout.rawValue, forKey: PreferenceKey.layout)
            }
            reconcileVisibilityPlayback()
        }
    }
    @Published var presentationStyle: WallPresentationStyle {
        didSet {
            if !isApplyingImmersiveLayout {
                preferences.set(presentationStyle.rawValue, forKey: PreferenceKey.presentationStyle)
            }
        }
    }
    @Published var immersiveRadius: Double {
        didSet { preferences.set(immersiveRadius, forKey: PreferenceKey.immersiveRadius) }
    }
    @Published var immersiveScreenScale: Double {
        didSet { preferences.set(immersiveScreenScale, forKey: PreferenceKey.immersiveScreenScale) }
    }
    @Published var isImmersivePresented = false
    @Published var isImmersiveTransitioning = false
    @Published var isExitingImmersiveIntentionally = false
    @Published var isMiniControlsVisible = false
    @Published private(set) var isDemoMode = false
    @Published var immersiveFocusedSessionID: Int?
    #if DEBUG
    var hasAutoEnteredSmokeTest = false
    #endif
    private var playingSessionIDsBeforeImmersiveFocus = Set<Int>()
    private var playingSessionIDsBeforeDemo = Set<Int>()
    private var layoutBeforeDemo: GridLayout?
    private var layoutBeforeImmersive: GridLayout?
    private var presentationStyleBeforeImmersive: WallPresentationStyle?
    private var isApplyingImmersiveLayout = false
    @Published private(set) var isAllMuted = false
    private var audibleSessionIDsBeforeMute = Set<Int>()
    @Published private(set) var activeAudioSessionID: Int?
    @Published var focusedSessionID: Int? {
        didSet { reconcileVisibilityPlayback() }
    }
    @Published private(set) var swapSourceSessionID: Int?
    @Published private var sessionOrder: [Int]

    let sessions: [PlayerSession]
    private let demoSessions: [PlayerSession]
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
        demoSessions = (0..<9).map { PlayerSession(id: 100 + $0, title: "示例画面 \($0 + 1)") }
        isAllMuted = sessions.allSatisfy { $0.isMuted }
        normalizeSessionOrder()
        restoreSessions()
        #if DEBUG
        seedTestVideosIfNeeded()
        loadNineVideoSmokeTestIfRequested()
        #endif
    }

    private var activeSessions: [PlayerSession] {
        isDemoMode ? demoSessions : sessions
    }

    var orderedSessions: [PlayerSession] {
        if isDemoMode {
            return demoSessions
        }
        return sessionOrder.compactMap { id in
            sessions.first(where: { $0.id == id })
        }
    }

    var visibleSessions: [PlayerSession] {
        if let focusedSessionID, let session = activeSessions.first(where: { $0.id == focusedSessionID }) {
            return [session]
        }
        return Array(orderedSessions.prefix(layout.rawValue))
    }

    var effectiveColumnCount: Int {
        focusedSessionID == nil ? layout.columnCount : 1
    }

    func importVideo(from url: URL, into session: PlayerSession) {
        isDemoMode = false
        preferences.removeObject(forKey: PreferenceKey.remoteVideo(session.id))
        preferences.removeObject(forKey: PreferenceKey.remoteSourceID(session.id))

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
            preferences.removeObject(forKey: PreferenceKey.bookmark(session.id))
            preferences.removeObject(forKey: PreferenceKey.title(session.id))
            session.load(url: url)
            session.errorMessage = "视频已打开，但下次启动可能需要重新选择。"
        }
    }

    func importWebDAVVideo(
        from url: URL,
        displayName: String,
        expectedSourceID: UUID? = nil,
        into session: PlayerSession
    ) {
        do {
            let sanitized = try webDAVSourceStore.sanitizedURL(for: url, expectedSourceID: expectedSourceID)
            let playbackURL = try webDAVSourceStore.playbackURL(
                for: sanitized.url,
                expectedSourceID: sanitized.sourceID
            )
            isDemoMode = false
            session.load(url: playbackURL, displayName: displayName)
            preferences.removeObject(forKey: PreferenceKey.bookmark(session.id))
            preferences.set(sanitized.url.absoluteString, forKey: PreferenceKey.remoteVideo(session.id))
            preferences.set(sanitized.sourceID.uuidString, forKey: PreferenceKey.remoteSourceID(session.id))
            preferences.set(displayName, forKey: PreferenceKey.title(session.id))
        } catch {
            session.errorMessage = error.localizedDescription
        }
    }

    func activateAudio(for session: PlayerSession) {
        activeAudioSessionID = session.id
        activeSessions.forEach { $0.setMuted($0.id != session.id) }
        isAllMuted = false
    }

    func playAllVisible() {
        if let immersiveFocusedSessionID,
           let focusedSession = activeSessions.first(where: { $0.id == immersiveFocusedSessionID }) {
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
        playingSessionIDsBeforeImmersiveFocus.removeAll()
        activeSessions.forEach { $0.pause() }
    }

    func toggleMuteAll() {
        if isAllMuted {
            unmuteAll()
        } else {
            muteAll()
        }
    }

    func muteAll() {
        guard !isAllMuted else { return }
        audibleSessionIDsBeforeMute = Set(activeSessions.filter { !$0.isMuted }.map(\.id))
        activeAudioSessionID = nil
        activeSessions.forEach { $0.setMuted(true) }
        isAllMuted = true
    }

    func unmuteAll() {
        guard isAllMuted else { return }
        if audibleSessionIDsBeforeMute.isEmpty {
            let preferredSessionID = immersiveFocusedSessionID ?? visibleSessions.first?.id
            activeSessions.forEach { $0.setMuted($0.id != preferredSessionID) }
            activeAudioSessionID = preferredSessionID
        } else {
            activeSessions.forEach { $0.setMuted(!audibleSessionIDsBeforeMute.contains($0.id)) }
            activeAudioSessionID = audibleSessionIDsBeforeMute.count == 1
                ? audibleSessionIDsBeforeMute.first
                : nil
        }
        audibleSessionIDsBeforeMute.removeAll()
        isAllMuted = false
    }

    func toggleImmersiveFocus(for session: PlayerSession) {
        #if DEBUG
        print("Immersive focus toggle requested for channel \(session.id + 1).")
        #endif
        if immersiveFocusedSessionID == session.id {
            immersiveFocusedSessionID = nil
            for otherSession in activeSessions where playingSessionIDsBeforeImmersiveFocus.contains(otherSession.id) {
                otherSession.play()
            }
            playingSessionIDsBeforeImmersiveFocus.removeAll()
            return
        }

        if immersiveFocusedSessionID == nil {
            playingSessionIDsBeforeImmersiveFocus = Set(
                activeSessions.filter { $0.wantsToPlay || $0.isPlaying }.map(\.id)
            )
        }
        immersiveFocusedSessionID = session.id
        for otherSession in activeSessions where otherSession.id != session.id {
            otherSession.pause()
        }
        session.play()
    }

    func clearImmersiveFocus() {
        guard let focusedSession = activeSessions.first(where: { $0.id == immersiveFocusedSessionID }) else { return }
        toggleImmersiveFocus(for: focusedSession)
    }

    func applyImmersiveOpenState() {
        isApplyingImmersiveLayout = true
        layoutBeforeImmersive = layout
        presentationStyleBeforeImmersive = presentationStyle
        layout = .nine
        presentationStyle = .showcase
        isApplyingImmersiveLayout = false
        isImmersivePresented = true
        isExitingImmersiveIntentionally = false
    }

    func reconcileImmersiveDismissed() {
        clearImmersiveFocus()
        playingSessionIDsBeforeImmersiveFocus.removeAll()
        isImmersivePresented = false
        if let savedLayout = layoutBeforeImmersive, let savedStyle = presentationStyleBeforeImmersive {
            isApplyingImmersiveLayout = true
            layout = savedLayout
            presentationStyle = savedStyle
            isApplyingImmersiveLayout = false
        }
        layoutBeforeImmersive = nil
        presentationStyleBeforeImmersive = nil
    }

    func toggleFocus(for session: PlayerSession) {
        focusedSessionID = focusedSessionID == session.id ? nil : session.id
    }

    func selectForSwap(_ session: PlayerSession) {
        guard !isDemoMode else { return }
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
        reconcileVisibilityPlayback()
    }

    func clear(_ session: PlayerSession) {
        session.clear()
        if !isDemoMode {
            preferences.removeObject(forKey: PreferenceKey.bookmark(session.id))
            preferences.removeObject(forKey: PreferenceKey.remoteVideo(session.id))
            preferences.removeObject(forKey: PreferenceKey.remoteSourceID(session.id))
            preferences.removeObject(forKey: PreferenceKey.title(session.id))
        }
        if activeAudioSessionID == session.id { activeAudioSessionID = nil }
        if focusedSessionID == session.id { focusedSessionID = nil }
    }

    func forgetWebDAVSource() throws {
        try webDAVSourceStore.clear()
        for session in sessions where savedRemoteVideoURL(for: session) != nil {
            session.clear()
            preferences.removeObject(forKey: PreferenceKey.remoteVideo(session.id))
            preferences.removeObject(forKey: PreferenceKey.remoteSourceID(session.id))
            preferences.removeObject(forKey: PreferenceKey.title(session.id))
            if activeAudioSessionID == session.id { activeAudioSessionID = nil }
            if focusedSessionID == session.id { focusedSessionID = nil }
        }
    }

    func loadDemoWall() {
        let demoNames = ["DemoSpace1", "DemoSpace2", "DemoSpace3"]
        let demoURLs = demoNames.compactMap { Bundle.main.url(forResource: $0, withExtension: "mp4") }
        guard !demoURLs.isEmpty else { return }

        if !isDemoMode {
            layoutBeforeDemo = layout
            playingSessionIDsBeforeDemo = Set(
                sessions.filter { $0.wantsToPlay || $0.isPlaying }.map(\.id)
            )
            sessions.forEach { $0.pause() }
        }
        isDemoMode = true
        focusedSessionID = nil
        swapSourceSessionID = nil
        layout = .nine
        for (index, session) in demoSessions.enumerated() {
            if !session.hasMedia {
                session.load(
                    url: demoURLs[index % demoURLs.count],
                    displayName: "示例画面 \(index + 1)"
                )
            }
        }
        playAllVisible()
    }

    func exitDemoWall() {
        guard isDemoMode else { return }
        demoSessions.forEach { $0.pause() }
        isDemoMode = false
        focusedSessionID = nil
        swapSourceSessionID = nil
        if let layoutBeforeDemo {
            layout = layoutBeforeDemo
            self.layoutBeforeDemo = nil
        }
        for session in sessions where playingSessionIDsBeforeDemo.contains(session.id) {
            session.play()
        }
        playingSessionIDsBeforeDemo.removeAll()
    }

    private func reconcileVisibilityPlayback() {
        guard !isImmersivePresented else { return }
        let visibleIDs = Set(visibleSessions.map(\.id))
        for session in activeSessions where !visibleIDs.contains(session.id) {
            session.pause()
        }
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
                let savedSourceID = preferences.string(forKey: PreferenceKey.remoteSourceID(session.id))
                    .flatMap(UUID.init(uuidString:))
                do {
                    let playbackURL = try webDAVSourceStore.playbackURL(
                        for: remoteVideoURL,
                        expectedSourceID: savedSourceID
                    )
                    session.load(url: playbackURL, displayName: title)
                } catch {
                    preferences.removeObject(forKey: PreferenceKey.remoteVideo(session.id))
                    preferences.removeObject(forKey: PreferenceKey.remoteSourceID(session.id))
                    session.errorMessage = "WebDAV 服务器已变更或凭据不可用，请重新打开该视频。"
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

    #if DEBUG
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
                let elapsedSeconds = session.currentPlaybackTime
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
    #endif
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
    static func remoteSourceID(_ id: Int) -> String { "videoWall.slot.\(id).remoteSourceID" }
    static func title(_ id: Int) -> String { "videoWall.slot.\(id).title" }
}
