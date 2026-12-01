import Foundation
import GueeeCore

/// Downloads a model's files from Hugging Face into the model store, with byte-level progress.
///
/// Files that are already complete are skipped, so an interrupted download continues where it
/// stopped. Only the files a model needs are fetched (weights, configuration, tokenizer,
/// chat template), and only from the chosen variant folder.
public struct ModelDownloader: Sendable {
    public struct Progress: Sendable, Hashable {
        public var completedBytes: Int64
        public var totalBytes: Int64
        public var fraction: Double { totalBytes > 0 ? min(1, Double(completedBytes) / Double(totalBytes)) : 0 }
    }

    public var store: LocalModelStore
    public var endpoint: URL

    public init(store: LocalModelStore = .shared, endpoint: URL = URL(string: "https://huggingface.co")!) {
        self.store = store
        self.endpoint = endpoint
    }

    /// The files to download and their total size.
    public func plan(for entry: LocalModelEntry) async throws -> [HubFile] {
        var url = endpoint.appendingPathComponent("api/models/\(entry.repo)/tree/main")
        if let subdirectory = entry.subdirectory { url.appendPathComponent(subdirectory) }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "recursive", value: "true")]
        let (data, response) = try await URLSession.shared.data(from: components.url!)
        guard let http = response as? HTTPURLResponse else { throw LocalModelError.download("No response from Hugging Face.") }
        if http.statusCode == 404 || http.statusCode == 401 {
            throw LocalModelError.download("Hugging Face has no public model “\(entry.id)”. Check the name.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw LocalModelError.download("Hugging Face answered with HTTP \(http.statusCode).")
        }
        let files = HubFile.modelFiles(try HubFile.parseTree(data), subdirectory: entry.subdirectory)
        guard files.contains(where: { $0.path.hasSuffix(".safetensors") }) else { throw LocalModelError.noWeights(entry.id) }
        return files
    }

    /// Downloads the model, reporting progress, and marks it installed. Cancel the calling task
    /// to stop; finished files are kept for the next attempt.
    @discardableResult
    public func download(_ entry: LocalModelEntry, progress: @escaping @Sendable (Progress) -> Void) async throws -> InstalledModel {
        let files = try await plan(for: entry)
        let folder = try await store.prepareFolder(for: entry)
        let total = files.reduce(Int64(0)) { $0 + $1.size }

        var done: Int64 = 0
        var remaining: [HubFile] = []
        for file in files {
            let destination = folder.appendingPathComponent(file.localPath(subdirectory: entry.subdirectory))
            let existing = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value
            if let existing, existing == file.size, file.size > 0 {
                done += file.size
            } else {
                remaining.append(file)
            }
        }
        let needed = remaining.reduce(Int64(0)) { $0 + $1.size }
        let free = LocalModelStore.availableStorage()
        if needed + 200_000_000 > free {
            throw LocalModelError.notEnoughStorage(needed: needed, available: free)
        }
        progress(Progress(completedBytes: done, totalBytes: total))

        for file in remaining {
            try Task.checkCancellation()
            let destination = folder.appendingPathComponent(file.localPath(subdirectory: entry.subdirectory))
            let source = endpoint.appendingPathComponent("\(entry.repo)/resolve/main/\(file.path)")
            let base = done
            try await FileDownload.run(from: source, to: destination) { written in
                progress(Progress(completedBytes: base + written, totalBytes: total))
            }
            done += file.size
            progress(Progress(completedBytes: done, totalBytes: total))
        }
        try await store.markInstalled(entry)
        guard let installed = await store.model(id: entry.id) else { throw LocalModelError.notInstalled(entry.id) }
        return installed
    }
}

/// One file download with progress, through a `URLSessionDownloadTask`.
private final class FileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let onProgress: @Sendable (Int64) -> Void
    private var continuation: CheckedContinuation<Void, Error>?
    private let lock = NSLock()
    private var finished = false

    private init(destination: URL, onProgress: @escaping @Sendable (Int64) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    static func run(from source: URL, to destination: URL, onProgress: @escaping @Sendable (Int64) -> Void) async throws {
        let delegate = FileDownload(destination: destination, onProgress: onProgress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: source)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                delegate.lock.withLock { delegate.continuation = continuation }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        let continuation: CheckedContinuation<Void, Error>? = lock.withLock {
            guard !finished else { return nil }
            finished = true
            return self.continuation
        }
        continuation?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        onProgress(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finish(.failure(LocalModelError.download("Downloading \(destination.lastPathComponent) failed with HTTP \(http.statusCode).")))
            return
        }
        do {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destination.path) { try fileManager.removeItem(at: destination) }
            try fileManager.moveItem(at: location, to: destination)
            finish(.success(()))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            if (error as NSError).code == NSURLErrorCancelled {
                finish(.failure(CancellationError()))
            } else {
                finish(.failure(LocalModelError.download("Downloading \(destination.lastPathComponent) failed: \(error.localizedDescription)")))
            }
        } else {
            finish(.success(()))
        }
    }
}
