import Foundation

struct WebDAVItem: Identifiable, Equatable {
    let id: String
    let name: String
    let url: URL
    let isDirectory: Bool
    let contentLength: Int64?
    let lastModified: Date?

    var isVideoFile: Bool {
        !isDirectory && Self.videoFileExtensions.contains(url.pathExtension.lowercased())
    }

    static let videoFileExtensions: Set<String> = ["mp4", "mov", "m4v", "m3u8"]
}

struct WebDAVSource: Codable, Equatable {
    let baseURL: URL
    let username: String
}
