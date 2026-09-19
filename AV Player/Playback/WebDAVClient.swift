import Foundation

enum WebDAVError: LocalizedError, Equatable {
    case invalidURL
    case missingCredentials
    case keychainEncodingFailed
    case keychainReadFailed(OSStatus)
    case keychainSaveFailed(OSStatus)
    case unexpectedStatus(Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "请输入有效的 http(s) WebDAV 地址。"
        case .missingCredentials:
            "请输入 WebDAV 用户名和密码。"
        case .keychainEncodingFailed:
            "WebDAV 凭据编码失败。"
        case .keychainReadFailed(let status):
            "读取 WebDAV 密钥串失败（\(status)）。"
        case .keychainSaveFailed(let status):
            "保存 WebDAV 密码失败（\(status)）。"
        case .unexpectedStatus(let statusCode):
            "WebDAV 服务器返回 HTTP \(statusCode)。"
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
    private let credentials: WebDAVCredentials
    private let urlSession: URLSession

    init(credentials: WebDAVCredentials, urlSession: URLSession = .shared) throws {
        guard !credentials.username.isEmpty, !credentials.password.isEmpty else {
            throw WebDAVError.missingCredentials
        }
        self.credentials = credentials
        self.urlSession = urlSession
    }

    func listDirectory(at directoryURL: URL) async throws -> [WebDAVItem] {
        let targetURL = try Self.directoryURL(from: directoryURL)
        let request = try makePropfindRequest(for: targetURL)
        let (responseData, urlResponse) = try await urlSession.data(for: request)

        guard let httpURLResponse = urlResponse as? HTTPURLResponse else {
            throw WebDAVError.invalidResponse
        }
        guard (200..<300).contains(httpURLResponse.statusCode) else {
            throw WebDAVError.unexpectedStatus(httpURLResponse.statusCode)
        }

        let entries = try WebDAVResponseParser.parse(data: responseData, baseDirectory: targetURL)
        return entries
            .filter { item in
                if item.isDirectory, areEqualWebDAVURLs(item.url, targetURL) { return false }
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

    static func playbackURL(for url: URL, credentials: WebDAVCredentials) throws -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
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
              components.host?.isEmpty == false else {
            throw WebDAVError.invalidURL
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

private final class WebDAVResponseParser: NSObject, XMLParserDelegate {
    private struct PendingEntry {
        var href = ""
        var isDirectory = false
        var contentLength: Int64?
        var lastModified: Date?
    }

    private let baseDirectory: URL
    private var entries: [WebDAVItem] = []
    private var pendingEntry = PendingEntry()
    private var currentText = ""

    static func parse(data: Data, baseDirectory: URL) throws -> [WebDAVItem] {
        let parser = WebDAVResponseParser(baseDirectory: baseDirectory)
        let xmlParser = XMLParser(data: data)
        xmlParser.delegate = parser
        guard xmlParser.parse() else {
            throw WebDAVError.invalidResponse
        }
        return parser.entries
    }

    private init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch localName(elementName: elementName, qualifiedName: qName) {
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
        guard let hrefURL = URL(string: pendingEntry.href, relativeTo: baseDirectory)?.absoluteURL else {
            return
        }

        let name = Self.displayName(fromHref: pendingEntry.href)
        entries.append(
            WebDAVItem(
                id: pendingEntry.href,
                name: name,
                url: hrefURL,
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
