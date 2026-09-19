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

    func save(baseURLText: String, username: String, password: String) throws -> URL {
        let baseURL = try WebDAVClient.normalizedBaseURL(from: baseURLText)
        let newSource = WebDAVSource(baseURL: baseURL, username: username)
        let encodedSource = try JSONEncoder().encode(newSource)

        try WebDAVCredentialStore.save(password: password, for: newSource)
        preferences.set(encodedSource, forKey: sourceKey)
        source = newSource
        self.password = password
        return baseURL
    }

    func makeClient() throws -> WebDAVClient {
        guard let source else { throw WebDAVError.missingCredentials }
        let credentials = WebDAVCredentials(username: source.username, password: password)
        return try WebDAVClient(credentials: credentials)
    }

    func playbackURL(for url: URL) throws -> URL {
        guard let source else { throw WebDAVError.missingCredentials }
        let credentials = WebDAVCredentials(username: source.username, password: password)
        return try WebDAVClient.playbackURL(for: url, credentials: credentials)
    }

    func clear() {
        if let source {
            WebDAVCredentialStore.delete(for: source)
        }
        preferences.removeObject(forKey: sourceKey)
        source = nil
        password = ""
    }
}
