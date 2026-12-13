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
    @State private var activeRequestTask: Task<Void, Never>?
    @State private var activeRequestID = UUID()
    @State private var listedSourceID: UUID?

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
        .onDisappear {
            activeRequestTask?.cancel()
            activeRequestTask = nil
        }
    }

    private var directoryList: some View {
        List {
            if let currentURL {
                Section(currentURL.path) {
                    if canNavigateUp {
                        Button {
                            startDirectoryLoad(currentURL.deletingLastPathComponent())
                        } label: {
                            Label("上一级", systemImage: "arrow.up.circle")
                        }
                    }

                    ForEach(items) { item in
                        if item.isDirectory {
                            Button {
                                startDirectoryLoad(item.url)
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
                Button("验证并连接") {
                    startConnect()
                }
                .disabled(isLoading)

                if sourceStore.isConfigured {
                    Button("清除已保存配置", role: .destructive) {
                        forgetSource()
                    }
                    .disabled(isLoading)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }

                if baseURLText.lowercased().hasPrefix("http://") {
                    Label("局域网 HTTP 会明文传输账号和视频数据，建议优先使用 HTTPS；公网地址仅支持 HTTPS。", systemImage: "exclamationmark.triangle")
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
        startSavedSourceLoad()
    }

    private func startSavedSourceLoad() {
        activeRequestTask?.cancel()
        let requestID = UUID()
        activeRequestID = requestID
        activeRequestTask = Task {
            await connectToSavedSource(requestID: requestID)
        }
    }

    private func startConnect() {
        activeRequestTask?.cancel()
        let requestID = UUID()
        activeRequestID = requestID
        activeRequestTask = Task {
            await connect(requestID: requestID)
        }
    }

    private func startDirectoryLoad(_ directoryURL: URL) {
        activeRequestTask?.cancel()
        let requestID = UUID()
        activeRequestID = requestID
        activeRequestTask = Task {
            await loadDirectory(directoryURL, requestID: requestID)
        }
    }

    private func connectToSavedSource(requestID: UUID) async {
        isLoading = true
        defer {
            if activeRequestID == requestID { isLoading = false }
        }
        do {
            let newClient = try sourceStore.makeClient()
            let baseURL = sourceStore.source?.baseURL
            let sourceID = sourceStore.source?.id
            guard let baseURL, let sourceID else { throw WebDAVError.missingCredentials }
            let loadedItems = try await newClient.listDirectory(at: baseURL)
            guard !Task.isCancelled, activeRequestID == requestID else { return }
            client = newClient
            listedSourceID = sourceID
            items = loadedItems
            currentURL = baseURL
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard activeRequestID == requestID else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func connect(requestID: UUID) async {
        isLoading = true
        errorMessage = nil
        defer {
            if activeRequestID == requestID { isLoading = false }
        }

        do {
            let (newClient, baseURL, loadedItems, savedSourceID) = try await sourceStore.verifyAndSave(
                baseURLText: baseURLText,
                username: username,
                password: enteredPassword
            )
            guard !Task.isCancelled, activeRequestID == requestID else { return }
            client = newClient
            listedSourceID = savedSourceID
            items = loadedItems
            currentURL = baseURL
            showsSettings = false
        } catch is CancellationError {
            return
        } catch {
            guard activeRequestID == requestID else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func loadDirectory(_ directoryURL: URL, requestID: UUID) async {
        guard let client else { return }
        isLoading = true
        errorMessage = nil
        defer {
            if activeRequestID == requestID { isLoading = false }
        }

        do {
            let loadedItems = try await client.listDirectory(at: directoryURL)
            guard !Task.isCancelled, activeRequestID == requestID else { return }
            items = loadedItems
            currentURL = directoryURL
        } catch is CancellationError {
            return
        } catch {
            guard activeRequestID == requestID else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func forgetSource() {
        activeRequestTask?.cancel()
        do {
            try store.forgetWebDAVSource()
            baseURLText = ""
            username = ""
            enteredPassword = ""
            currentURL = nil
            listedSourceID = nil
            items = []
            client = nil
            errorMessage = nil
            showsSettings = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openVideo(_ item: WebDAVItem) {
        store.importWebDAVVideo(
            from: item.url,
            displayName: item.name,
            expectedSourceID: listedSourceID,
            into: session
        )
        dismiss()
    }
}
