import GueeeCore
import GueeeLocal
import Observation
import UIKit

/// On-device models for the UI: what's downloaded, downloads in progress, the model in memory,
/// and how much memory the app can use.
@MainActor
@Observable
final class OnDeviceLibrary {
    struct Download: Equatable {
        var fraction: Double
        var completedBytes: Int64
        var totalBytes: Int64
    }

    private(set) var installed: [InstalledModel] = []
    private(set) var downloads: [String: Download] = [:]
    private(set) var runtimeState: MLXRuntime.State = .idle
    private(set) var availableMemory: Int64 = MLXRuntime.availableMemory()
    private(set) var storageUsed: Int64 = 0
    private(set) var appleModelUnavailableReason: String? = AppleModelProvider.unavailableReason

    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var observer: UUID?
    @ObservationIgnored private let store = LocalModelStore.shared
    @ObservationIgnored private let runtime = MLXRuntime.shared

    init() {
        Task { await start() }
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.memoryWarning() }
        }
    }

    private func start() async {
        observer = await runtime.addObserver { [weak self] state in
            Task { @MainActor in
                self?.runtimeState = state
                self?.availableMemory = await MLXRuntime.shared.memoryForNextModel()
            }
        }
        await refresh()
    }

    func refresh() async {
        installed = await store.installed()
        storageUsed = installed.reduce(0) { $0 + $1.bytes }
        availableMemory = await runtime.memoryForNextModel()
        appleModelUnavailableReason = AppleModelProvider.unavailableReason
    }

    func isInstalled(_ id: String) -> Bool {
        installed.contains { $0.id == id }
    }

    func installedModel(_ id: String) -> InstalledModel? {
        installed.first { $0.id == id }
    }

    func fit(weightBytes: Int64) -> MemoryFit {
        MemoryFit.check(weightBytes: weightBytes, availableBytes: availableMemory)
    }

    /// The model in memory, or being loaded.
    var activeModelID: String? {
        switch runtimeState {
        case .loaded(let id), .loading(let id, _): id
        default: nil
        }
    }

    // MARK: Downloads

    func download(_ entry: LocalModelEntry, onFinished: @escaping @MainActor (InstalledModel) -> Void = { _ in }) {
        guard tasks[entry.id] == nil else { return }
        downloads[entry.id] = Download(fraction: 0, completedBytes: 0, totalBytes: entry.weightBytes)
        // Keep going for a while if the user switches apps; iOS pauses the download after that,
        // and starting it again continues where it stopped.
        let background = UIApplication.shared.beginBackgroundTask(withName: "Download \(entry.id)")
        tasks[entry.id] = Task { [weak self] in
            defer { UIApplication.shared.endBackgroundTask(background) }
            do {
                let installed = try await ModelDownloader().download(entry) { progress in
                    Task { @MainActor in
                        self?.downloads[entry.id] = Download(fraction: progress.fraction, completedBytes: progress.completedBytes, totalBytes: progress.totalBytes)
                    }
                }
                guard let self else { return }
                self.finishDownload(entry.id)
                await self.refresh()
                Haptics.success()
                onFinished(installed)
            } catch is CancellationError {
                self?.finishDownload(entry.id)
            } catch {
                guard let self else { return }
                self.finishDownload(entry.id)
                if !Task.isCancelled {
                    AppModel.shared.showError("Couldn't download \(entry.name): \(error.localizedDescription)")
                }
            }
        }
    }

    private func finishDownload(_ id: String) {
        downloads[id] = nil
        tasks[id] = nil
    }

    func cancelDownload(_ id: String) {
        tasks[id]?.cancel()
        finishDownload(id)
    }

    /// Deletes the model's files. Its chats stay; the model shows as missing until it's
    /// downloaded again.
    func delete(_ id: String) async {
        await runtime.unload(id: id)
        try? await store.delete(id: id)
        await refresh()
    }

    func unload() async {
        await runtime.unload()
        availableMemory = await runtime.memoryForNextModel()
    }

    private func memoryWarning() {
        // Free the model unless it's answering right now; it loads again for the next message.
        guard !AppModel.shared.isGeneratingOnDevice else { return }
        Task { await unload() }
    }

    // MARK: Thinking

    /// Works out the model's thinking switch from the chat template that came with it.
    func thinkingTemplate(for id: String) async -> TemplateThinking? {
        guard let model = installedModel(id) else { return nil }
        for name in ["chat_template.jinja", "chat_template.json", "tokenizer_config.json"] {
            let url = model.directory.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url), let source = try? ChatTemplateSource.template(from: data) else { continue }
            return try? ThinkingTemplateAnalyzer.analyze(source, origin: "Downloaded with the model")
        }
        return nil
    }

    // MARK: Formatting

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}
