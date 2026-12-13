import Foundation
import UniformTypeIdentifiers

struct WebDAVItem: Identifiable, Equatable {
    let id: String
    let name: String
    let url: URL
    let isDirectory: Bool
    let contentLength: Int64?
    let lastModified: Date?

    var isVideoFile: Bool {
        !isDirectory && VideoFileSupport.extensions.contains(url.pathExtension.lowercased())
    }

}

struct WebDAVSource: Codable, Equatable {
    let id: UUID
    let baseURL: URL
    let username: String

    init(id: UUID = UUID(), baseURL: URL, username: String) {
        self.id = id
        self.baseURL = baseURL
        self.username = username
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.baseURL = try container.decode(URL.self, forKey: .baseURL)
        self.username = try container.decode(String.self, forKey: .username)
    }
}

// Restrict selection to formats natively supported by AVPlayer.
enum VideoFileSupport {
    static let extensions: Set<String> = [
        "mp4", "mov", "m4v", "m3u8"
    ]
    static var contentTypes: [UTType] {
        [.movie, .video] + extensions.sorted().compactMap { UTType(filenameExtension: $0) }
    }
}
