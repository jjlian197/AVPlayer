import Foundation

enum WebDAVError: LocalizedError, Equatable {
    case invalidURL
    case insecurePublicHTTP
    case crossOriginMismatch
    case missingCredentials
    case keychainEncodingFailed
    case keychainReadFailed(OSStatus)
    case keychainSaveFailed(OSStatus)
    case keychainDeleteFailed(OSStatus)
    case unexpectedStatus(Int)
    case responseTooLarge
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "请输入有效的 http(s) WebDAV 地址。"
        case .insecurePublicHTTP:
            "公网 WebDAV 请使用 HTTPS；仅局域网地址允许 HTTP。"
        case .crossOriginMismatch:
            "视频地址与当前已配置的 WebDAV 服务器不匹配。"
        case .missingCredentials:
            "请输入 WebDAV 用户名和密码。"
        case .keychainEncodingFailed:
            "WebDAV 凭据编码失败。"
        case .keychainReadFailed(let status):
            "读取 WebDAV 密钥串失败（\(status)）。"
        case .keychainSaveFailed(let status):
            "保存 WebDAV 密码失败（\(status)）。"
        case .keychainDeleteFailed(let status):
            "清除 WebDAV 密钥串凭据失败（\(status)）。"
        case .unexpectedStatus(let statusCode):
            "WebDAV 服务器返回 HTTP \(statusCode)。"
        case .responseTooLarge:
            "WebDAV 目录响应过大，无法完整解析。"
        case .invalidResponse:
            "WebDAV 服务器返回了无法解析的目录内容。"
        }
    }
}

struct WebDAVCredentials: Equatable {
    let username: String
    let password: String
}

final class WebDAVClient {
    private static let maxResponseBytes = 5_000_000
    private static let maxDirectoryEntries = 2_000

    private let credentials: WebDAVCredentials
    private let baseOriginURL: URL
    private let urlSession: URLSession
    private let redirectDelegate: SameOriginRedirectDelegate?

    init(baseURL: URL, credentials: WebDAVCredentials, urlSession: URLSession? = nil) throws {
        guard !credentials.username.isEmpty, !credentials.password.isEmpty else {
            throw WebDAVError.missingCredentials
        }
        let normalizedBase = try Self.directoryURL(from: baseURL)
        self.baseOriginURL = normalizedBase
        self.credentials = credentials
        if let urlSession {
            self.urlSession = urlSession
            self.redirectDelegate = nil
        } else {
            let delegate = SameOriginRedirectDelegate(expectedOriginURL: normalizedBase)
            self.redirectDelegate = delegate
            self.urlSession = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        }
    }

    deinit {
        if redirectDelegate != nil {
            urlSession.invalidateAndCancel()
        }
    }

    func listDirectory(at directoryURL: URL) async throws -> [WebDAVItem] {
        let targetURL = try Self.directoryURL(from: directoryURL)
        guard Self.isSameOrigin(targetURL, baseOriginURL) else {
            throw WebDAVError.crossOriginMismatch
        }
        let request = try makePropfindRequest(for: targetURL)
        let (responseData, urlResponse) = try await urlSession.data(for: request)

        guard let httpURLResponse = urlResponse as? HTTPURLResponse else {
            throw WebDAVError.invalidResponse
        }
        guard (200..<300).contains(httpURLResponse.statusCode) else {
            throw WebDAVError.unexpectedStatus(httpURLResponse.statusCode)
        }
        guard responseData.count <= Self.maxResponseBytes else {
            throw WebDAVError.responseTooLarge
        }

        let finalDirectoryURL = (httpURLResponse.url.flatMap {
            try? Self.sanitizedResourceURL(for: $0, allowedOrigin: baseOriginURL)
        }) ?? targetURL
        let originURL = baseOriginURL
        let entries = try await Task.detached(priority: .userInitiated) {
            try WebDAVResponseParser.parse(
                data: responseData,
                baseDirectory: finalDirectoryURL,
                allowedOrigin: originURL,
                maxEntries: Self.maxDirectoryEntries
            )
        }.value

        return entries
            .filter { item in
                if item.isDirectory,
                   areEqualWebDAVURLs(item.url, finalDirectoryURL) || areEqualWebDAVURLs(item.url, targetURL) {
                    return false
                }
                return item.isDirectory || item.isVideoFile
            }
            .sorted { firstItem, secondItem in
                if firstItem.isDirectory != secondItem.isDirectory {
                    return firstItem.isDirectory
                }
                return firstItem.name.localizedStandardCompare(secondItem.name) == .orderedAscending
            }
    }

    static func normalizedBaseURL(from text: String) throws -> URL {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmedText) else { throw WebDAVError.invalidURL }
        return try directoryURL(from: url)
    }

    static func sanitizedResourceURL(for url: URL, allowedOrigin: URL) throws -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else {
            throw WebDAVError.invalidURL
        }
        if scheme == "http", !isLocalNetworkHost(host) {
            throw WebDAVError.insecurePublicHTTP
        }
        guard isSameOrigin(url, allowedOrigin) else {
            throw WebDAVError.crossOriginMismatch
        }
        components.percentEncodedUser = nil
        components.percentEncodedPassword = nil
        components.fragment = nil
        guard let sanitizedURL = components.url else { throw WebDAVError.invalidURL }
        return sanitizedURL
    }

    static func playbackURL(for url: URL, allowedOrigin: URL, credentials: WebDAVCredentials) throws -> URL {
        let sanitizedURL = try sanitizedResourceURL(for: url, allowedOrigin: allowedOrigin)
        guard var components = URLComponents(url: sanitizedURL, resolvingAgainstBaseURL: false) else {
            throw WebDAVError.invalidURL
        }
        components.percentEncodedUser = credentials.username.addingPercentEncoding(
            withAllowedCharacters: .urlUserAllowed
        )
        components.percentEncodedPassword = credentials.password.addingPercentEncoding(
            withAllowedCharacters: .urlPasswordAllowed
        )

        guard let playbackURL = components.url else { throw WebDAVError.invalidURL }
        return playbackURL
    }

    static func isSameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let left = URLComponents(url: lhs, resolvingAgainstBaseURL: false),
              let right = URLComponents(url: rhs, resolvingAgainstBaseURL: false),
              let leftScheme = left.scheme?.lowercased(),
              let rightScheme = right.scheme?.lowercased(),
              let leftHost = left.host?.lowercased(),
              let rightHost = right.host?.lowercased() else {
            return false
        }
        return leftScheme == rightScheme
            && leftHost == rightHost
            && effectivePort(for: left, scheme: leftScheme) == effectivePort(for: right, scheme: rightScheme)
    }

    private static func effectivePort(for components: URLComponents, scheme: String) -> Int? {
        if let port = components.port { return port }
        switch scheme {
        case "http": return 80
        case "https": return 443
        default: return nil
        }
    }

    private func makePropfindRequest(for directoryURL: URL) throws -> URLRequest {
        var request = URLRequest(url: directoryURL)
        request.httpMethod = "PROPFIND"
        request.timeoutInterval = 20
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(authorizationHeaderValue, forHTTPHeaderField: "Authorization")
        request.httpBody = Self.propfindBody.data(using: .utf8)
        return request
    }

    private var authorizationHeaderValue: String {
        let rawCredentials = "\(credentials.username):\(credentials.password)"
        let encodedCredentials = Data(rawCredentials.utf8).base64EncodedString()
        return "Basic \(encodedCredentials)"
    }

    private static func directoryURL(from url: URL) throws -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else {
            throw WebDAVError.invalidURL
        }
        if scheme == "http", !Self.isLocalNetworkHost(host) {
            throw WebDAVError.insecurePublicHTTP
        }

        // WebDAV 请求和持久化都使用无凭据 URL，避免账号信息进入 UserDefaults 或日志。
        components.percentEncodedUser = nil
        components.percentEncodedPassword = nil
        components.query = nil
        components.fragment = nil
        if components.percentEncodedPath.isEmpty {
            components.percentEncodedPath = "/"
        } else if !components.percentEncodedPath.hasSuffix("/") {
            components.percentEncodedPath += "/"
        }

        guard let normalizedURL = components.url else { throw WebDAVError.invalidURL }
        return normalizedURL
    }

    private static func isLocalNetworkHost(_ host: String) -> Bool {
        let strippedHost = host
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .lowercased()

        if strippedHost == "localhost" || strippedHost.hasSuffix(".local") {
            return true
        }

        let ipv4Octets = strippedHost.split(separator: ".", omittingEmptySubsequences: false)
        if ipv4Octets.count == 4 {
            let numbers = ipv4Octets.compactMap { UInt8($0) }
            if numbers.count == 4 {
                let first = numbers[0]
                let second = numbers[1]
                if first == 127 || first == 10 { return true }
                if first == 192 && second == 168 { return true }
                if first == 172 && (16...31).contains(second) { return true }
                if first == 169 && second == 254 { return true }
            }
        }

        let cleanIPv6 = strippedHost.split(separator: "%", maxSplits: 1).first.map(String.init) ?? strippedHost
        if cleanIPv6 == "::1"
            || (cleanIPv6.contains(":")
                && (cleanIPv6.hasPrefix("fe80:") || cleanIPv6.hasPrefix("fc") || cleanIPv6.hasPrefix("fd"))) {
            return true
        }

        return false
    }

    private func areEqualWebDAVURLs(_ firstURL: URL, _ secondURL: URL) -> Bool {
        guard let firstComponents = URLComponents(url: firstURL, resolvingAgainstBaseURL: false),
              let secondComponents = URLComponents(url: secondURL, resolvingAgainstBaseURL: false) else {
            return false
        }
        return firstComponents.host == secondComponents.host
            && firstComponents.port == secondComponents.port
            && firstComponents.percentEncodedPath == secondComponents.percentEncodedPath
    }

    private static let propfindBody = """
        <?xml version="1.0" encoding="UTF-8"?>
        <D:propfind xmlns:D="DAV:">
          <D:prop>
            <D:resourcetype/>
            <D:getcontentlength/>
            <D:getlastmodified/>
          </D:prop>
        </D:propfind>
        """
}

private final class SameOriginRedirectDelegate: NSObject, URLSessionTaskDelegate {
    private let expectedOriginURL: URL

    init(expectedOriginURL: URL) {
        self.expectedOriginURL = expectedOriginURL
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let targetURL = request.url,
              (try? WebDAVClient.sanitizedResourceURL(for: targetURL, allowedOrigin: expectedOriginURL)) != nil else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

private final class WebDAVResponseParser: NSObject, XMLParserDelegate {
    private struct PendingEntry {
        var href = ""
        var isDirectory = false
        var contentLength: Int64?
        var lastModified: Date?
    }

    private let baseDirectory: URL
    private let allowedOrigin: URL
    private let maxEntries: Int
    private var entries: [WebDAVItem] = []
    private var pendingEntry = PendingEntry()
    private var currentText = ""
    private var sawMultistatus = false

    static func parse(
        data: Data,
        baseDirectory: URL,
        allowedOrigin: URL,
        maxEntries: Int
    ) throws -> [WebDAVItem] {
        let parser = WebDAVResponseParser(
            baseDirectory: baseDirectory,
            allowedOrigin: allowedOrigin,
            maxEntries: maxEntries
        )
        let xmlParser = XMLParser(data: data)
        xmlParser.delegate = parser
        guard xmlParser.parse(), parser.sawMultistatus else {
            throw WebDAVError.invalidResponse
        }
        return parser.entries
    }

    private init(baseDirectory: URL, allowedOrigin: URL, maxEntries: Int) {
        self.baseDirectory = baseDirectory
        self.allowedOrigin = allowedOrigin
        self.maxEntries = maxEntries
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch localName(elementName: elementName, qualifiedName: qName) {
        case "multistatus":
            sawMultistatus = true
        case "response":
            pendingEntry = PendingEntry()
        case "collection":
            pendingEntry.isDirectory = true
        case "href", "getcontentlength", "getlastmodified":
            currentText = ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let trimmedText = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        switch localName(elementName: elementName, qualifiedName: qName) {
        case "href":
            pendingEntry.href = trimmedText
        case "getcontentlength":
            pendingEntry.contentLength = Int64(trimmedText)
        case "getlastmodified":
            pendingEntry.lastModified = Self.parseDate(trimmedText)
        case "response":
            appendPendingEntry()
        default:
            break
        }

        currentText = ""
    }

    private func appendPendingEntry() {
        guard entries.count < maxEntries,
              let resolvedURL = URL(string: pendingEntry.href, relativeTo: baseDirectory)?.absoluteURL,
              let sanitizedURL = try? WebDAVClient.sanitizedResourceURL(
                  for: resolvedURL,
                  allowedOrigin: allowedOrigin
              ) else {
            return
        }

        let name = Self.displayName(fromHref: pendingEntry.href)
        entries.append(
            WebDAVItem(
                id: pendingEntry.href,
                name: name,
                url: sanitizedURL,
                isDirectory: pendingEntry.isDirectory,
                contentLength: pendingEntry.contentLength,
                lastModified: pendingEntry.lastModified
            )
        )
    }

    private func localName(elementName: String, qualifiedName qName: String?) -> String {
        let qualifiedText = qName ?? elementName
        return String(qualifiedText.split(separator: ":").last ?? Substring(qualifiedText))
    }

    private static func displayName(fromHref href: String) -> String {
        var pathComponents = href.split(separator: "/")
        if pathComponents.last?.isEmpty == true {
            pathComponents.removeLast()
        }
        let encodedName = pathComponents.last.map(String.init) ?? "/"
        return encodedName.removingPercentEncoding ?? encodedName
    }

    private static func parseDate(_ text: String) -> Date? {
        if let date = ISO8601DateFormatter().date(from: text) {
            return date
        }
        return httpDateFormatter.date(from: text)
    }

    private static let httpDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter
    }()
}
