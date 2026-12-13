import Foundation

@MainActor
final class WebDAVSourceStore: ObservableObject {
    @Published private(set) var source: WebDAVSource?
    @Published private(set) var password = ""

    private let preferences: UserDefaults
    private let sourceKey = "webdav.source"

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences

        guard let encodedSource = preferences.data(forKey: sourceKey),
              let savedSource = try? JSONDecoder().decode(WebDAVSource.self, from: encodedSource) else {
            return
        }

        source = savedSource
        password = (try? WebDAVCredentialStore.loadPassword(for: savedSource)) ?? ""
    }

    var isConfigured: Bool {
        source != nil && !password.isEmpty
    }

    private var commitGeneration: UInt64 = 0

    func save(baseURLText: String, username: String, password: String) throws -> URL {
        let baseURL = try WebDAVClient.normalizedBaseURL(from: baseURLText)
        let newSource = WebDAVSource(baseURL: baseURL, username: username)
        let encodedSource = try JSONEncoder().encode(newSource)
        let previousSource = source

        // Save new credential first (new UUID key) so a Keychain write failure never deletes the working credential.
        try WebDAVCredentialStore.save(password: password, for: newSource)
        preferences.set(encodedSource, forKey: sourceKey)
        source = newSource
        self.password = password
        if let previousSource {
            try? WebDAVCredentialStore.delete(for: previousSource)
        }
        return baseURL
    }

    func verifyAndSave(baseURLText: String, username: String, password: String) async throws -> (WebDAVClient, URL, [WebDAVItem], UUID) {
        commitGeneration &+= 1
        let generation = commitGeneration
        let baseURL = try WebDAVClient.normalizedBaseURL(from: baseURLText)
        let credentials = WebDAVCredentials(username: username, password: password)
        let testClient = try WebDAVClient(baseURL: baseURL, credentials: credentials)
        let items = try await testClient.listDirectory(at: baseURL)
        try Task.checkCancellation()
        guard generation == commitGeneration else {
            throw CancellationError()
        }
        _ = try save(baseURLText: baseURL.absoluteString, username: username, password: password)
        guard let savedSourceID = source?.id else {
            throw WebDAVError.missingCredentials
        }
        return (testClient, baseURL, items, savedSourceID)
    }

    func makeClient() throws -> WebDAVClient {
        guard let source else { throw WebDAVError.missingCredentials }
        let credentials = WebDAVCredentials(username: source.username, password: password)
        return try WebDAVClient(baseURL: source.baseURL, credentials: credentials)
    }

    func sanitizedURL(for url: URL, expectedSourceID: UUID?) throws -> (url: URL, sourceID: UUID) {
        guard let source else { throw WebDAVError.missingCredentials }
        if let expectedSourceID, expectedSourceID != source.id {
            throw WebDAVError.crossOriginMismatch
        }
        let cleanURL = try WebDAVClient.sanitizedResourceURL(for: url, allowedOrigin: source.baseURL)
        return (cleanURL, source.id)
    }

    func playbackURL(for url: URL, expectedSourceID: UUID?) throws -> URL {
        guard let source else { throw WebDAVError.missingCredentials }
        guard let expectedSourceID, expectedSourceID == source.id else {
            throw WebDAVError.crossOriginMismatch
        }
        let credentials = WebDAVCredentials(username: source.username, password: password)
        return try WebDAVClient.playbackURL(for: url, allowedOrigin: source.baseURL, credentials: credentials)
    }

    func clear() throws {
        commitGeneration &+= 1
        if let source {
            try WebDAVCredentialStore.delete(for: source)
        }
        preferences.removeObject(forKey: sourceKey)
        source = nil
        password = ""
    }
}
