import Foundation

@MainActor
final class BackendManager: ObservableObject {
    static let shared = BackendManager()

    @Published private(set) var baseURL: URL?
    @Published private(set) var startupError: String?
    let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    private var process: Process?
    private var outputPipe: Pipe?
    private var outputBuffer = ""
    private var continuations: [CheckedContinuation<URL?, Never>] = []

    func start() async -> URL? {
        if let baseURL { return baseURL }
        if process == nil { launch() }
        if let baseURL { return baseURL }
        if startupError != nil { return nil }
        return await withCheckedContinuation { continuation in continuations.append(continuation) }
    }

    private func launch() {
        guard let resources = Bundle.main.resourceURL else {
            fail("Application resources are missing. / 应用资源缺失。")
            return
        }
#if arch(arm64)
        let runtimeFolder = "python-arm64"
#else
        let runtimeFolder = "python-x86_64"
#endif
        let python = resources.appendingPathComponent(runtimeFolder).appendingPathComponent("bin/python3")
        let backendDirectory = resources.appendingPathComponent("backend")
        let script = backendDirectory.appendingPathComponent("server.py")
        guard FileManager.default.isExecutableFile(atPath: python.path),
              FileManager.default.fileExists(atPath: script.path) else {
            fail("Bundled runtime is incomplete. / 内置运行环境不完整。")
            return
        }

        let pipe = Pipe()
        outputPipe = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            Task { @MainActor in self?.consume(data) }
        }

        let task = Process()
        task.executableURL = python
        task.arguments = [script.path, "--port", "0", "--app-mode"]
        task.currentDirectoryURL = backendDirectory
        task.standardOutput = pipe
        task.standardError = pipe
        var environment = ProcessInfo.processInfo.environment
        environment["PYTHONDONTWRITEBYTECODE"] = "1"
        environment["PYTHONNOUSERSITE"] = "1"
        environment["MAC_LAUNCHPAD_APP_MODE"] = "1"
        environment["MAC_LAUNCHPAD_EDITOR_TOKEN"] = token
        task.environment = environment
        task.terminationHandler = { [weak self] task in
            Task { @MainActor in
                guard let self, self.baseURL == nil else { return }
                self.fail("Local data service stopped (\(task.terminationStatus)). / 本地数据服务已停止。")
            }
        }
        do {
            try task.run()
            process = task
        } catch {
            fail("Unable to start local data service: \(error.localizedDescription)")
        }
    }

    private func consume(_ data: Data) {
        outputBuffer += String(decoding: data, as: UTF8.self)
        while let newline = outputBuffer.firstIndex(of: "\n") {
            let line = String(outputBuffer[..<newline]).trimmingCharacters(in: .whitespacesAndNewlines)
            outputBuffer.removeSubrange(...newline)
            if line.hasPrefix("READY "), let url = URL(string: String(line.dropFirst(6))) {
                baseURL = url
                let waiting = continuations
                continuations.removeAll()
                waiting.forEach { $0.resume(returning: url) }
            }
        }
    }

    private func fail(_ message: String) {
        startupError = message
        let waiting = continuations
        continuations.removeAll()
        waiting.forEach { $0.resume(returning: nil) }
    }

    func stop() {
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
    }
}

struct APIClient {
    let baseURL: URL
    let token: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    func get<T: Decodable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response: response, data: data)
        return try decoder.decode(T.self, from: data)
    }

    func post<T: Decodable, Body: Encodable>(_ path: String, body: Body, as type: T.Type = T.self) async throws -> T {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "X-Editor-Token")
        request.httpBody = try encoder.encode(body)
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response: response, data: data)
        return try decoder.decode(T.self, from: data)
    }

    func iconURL(bundleID: String) -> URL? {
        var parts = URLComponents(url: baseURL.appendingPathComponent("api/icon"), resolvingAgainstBaseURL: false)
        parts?.queryItems = [URLQueryItem(name: "bundleID", value: bundleID)]
        return parts?.url
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? decoder.decode(APIErrorResponse.self, from: data).error)
                ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw APIError.server(message)
        }
    }
}

enum APIError: LocalizedError {
    case invalidURL, invalidResponse, server(String)
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid local service URL"
        case .invalidResponse: return "Invalid local service response"
        case .server(let message): return message
        }
    }
}

struct EmptyBody: Codable {}
struct LayoutBody: Codable { var layout: LaunchpadLayout }
struct ApplyBody: Codable { var layout: LaunchpadLayout; var createBackup: Bool; var confirmToken: String }
struct BackupNameBody: Codable { var name: String }
struct RenameBackupBody: Codable { var name: String; var newName: String }
struct BundleIDBody: Codable { var bundleID: String }
struct RestoreBody: Codable { var name: String; var mode: String; var createSafetyBackup: Bool; var confirmToken: String }
