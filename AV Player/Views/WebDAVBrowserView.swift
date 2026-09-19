import SwiftUI

struct WebDAVBrowserView: View {
    @EnvironmentObject private var store: VideoWallStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var sourceStore: WebDAVSourceStore
    let session: PlayerSession

    @State private var baseURLText = ""
    @State private var username = ""
    @State private var enteredPassword = ""
    @State private var currentURL: URL?
    @State private var items: [WebDAVItem] = []
    @State private var client: WebDAVClient?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showsSettings = false
    @State private var didLoadSavedSource = false

    var body: some View {
        NavigationStack {
            if sourceStore.isConfigured && !showsSettings {
                directoryList
            } else {
                configurationForm
            }
        }
        .frame(minWidth: 720, minHeight: 560)
        .onAppear(perform: loadSavedSource)
    }

    private var directoryList: some View {
        List {
            if let currentURL {
                Section(currentURL.path) {
                    if canNavigateUp {
                        Button {
                            Task { await loadDirectory(currentURL.deletingLastPathComponent()) }
                        } label: {
                            Label("上一级", systemImage: "arrow.up.circle")
                        }
                    }

                    ForEach(items) { item in
                        if item.isDirectory {
                            Button {
                                Task { await loadDirectory(item.url) }
                            } label: {
                                itemRow(item)
                            }
                        } else {
                            Button {
                                openVideo(item)
                            } label: {
                                itemRow(item)
                            }
                        }
                    }
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("WebDAV")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("设置") { showsSettings = true }
            }
        }
        .overlay {
            if isLoading {
                ProgressView("正在读取目录…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private var configurationForm: some View {
        Form {
            Section("WebDAV 服务器") {
                TextField("https://nas.example.com/dav", text: $baseURLText)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("用户名", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField("密码", text: $enteredPassword)
            }

            Section {
                Button("连接") {
                    Task { await connect() }
                }
                .disabled(isLoading)

                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }

                if baseURLText.lowercased().hasPrefix("http://") {
                    Label("HTTP 地址会明文传输账号和视频数据，建议使用 HTTPS。", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
        }
        .navigationTitle("WebDAV 设置")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }
            }
        }
    }

    private var canNavigateUp: Bool {
        guard let currentURL, let source = sourceStore.source else { return false }
        return currentURL.path != source.baseURL.path
    }

    private func itemRow(_ item: WebDAVItem) -> some View {
        HStack(spacing: 14) {
            Image(systemName: item.isDirectory ? "folder.fill" : "movieclapper")
                .font(.title3)
                .foregroundStyle(item.isDirectory ? .blue : .secondary)
                .frame(width: 34)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .lineLimit(1)

                if let contentLength = item.contentLength {
                    Text(ByteCountFormatter.string(fromByteCount: contentLength, countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let lastModified = item.lastModified {
                    Text(lastModified.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()
        }
    }

    private func loadSavedSource() {
        guard !didLoadSavedSource else { return }
        didLoadSavedSource = true

        if let source = sourceStore.source {
            baseURLText = source.baseURL.absoluteString
            username = source.username
            enteredPassword = sourceStore.password
        }

        guard sourceStore.isConfigured else { return }
        Task { await connectToSavedSource() }
    }

    private func connectToSavedSource() async {
        do {
            let newClient = try sourceStore.makeClient()
            client = newClient
            let baseURL = sourceStore.source?.baseURL
            guard let baseURL else { throw WebDAVError.missingCredentials }
            items = try await newClient.listDirectory(at: baseURL)
            currentURL = baseURL
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func connect() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let baseURL = try sourceStore.save(
                baseURLText: baseURLText,
                username: username,
                password: enteredPassword
            )
            let newClient = try sourceStore.makeClient()
            client = newClient
            items = try await newClient.listDirectory(at: baseURL)
            currentURL = baseURL
            showsSettings = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadDirectory(_ directoryURL: URL) async {
        guard let client else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            items = try await client.listDirectory(at: directoryURL)
            currentURL = directoryURL
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openVideo(_ item: WebDAVItem) {
        store.importWebDAVVideo(
            from: item.url,
            displayName: item.name,
            into: session
        )
        dismiss()
    }
}
