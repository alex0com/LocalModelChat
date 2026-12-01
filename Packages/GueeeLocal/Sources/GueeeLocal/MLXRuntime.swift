import Foundation
import GueeeCore
import HuggingFace
import MLX
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import MLXVLM
import Tokenizers
#if canImport(os)
import os
#endif

/// Keeps one MLX model in memory and loads another when asked. Loading checks that the model
/// fits in the memory iOS gives the app, so a model that's too big is refused instead of the app
/// being terminated.
public actor MLXRuntime {
    public static let shared = MLXRuntime()

    public enum State: Sendable, Hashable {
        case idle
        case loading(id: String, fraction: Double)
        case loaded(id: String)
        case failed(id: String, message: String)
    }

    private var loadedID: String?
    private var loadedWeightBytes: Int64 = 0
    private var container: ModelContainer?
    private var loadTask: (id: String, task: Task<ModelContainer, Error>)?
    private var observers: [UUID: @Sendable (State) -> Void] = [:]
    public private(set) var state: State = .idle {
        didSet { for observer in observers.values { observer(state) } }
    }

    private static let configureMemoryOnce: Void = {
        // A modest buffer pool: enough to avoid allocator churn for a few-billion-parameter
        // model, without holding memory iOS may need back.
        MLX.Memory.cacheLimit = 256 * 1024 * 1024
    }()

    public init() {}

    /// Memory the app can still allocate (iOS: `os_proc_available_memory`), plus what the
    /// currently loaded model uses, since loading another one replaces it.
    public func memoryForNextModel() -> Int64 {
        Self.availableMemory() + loadedWeightBytes
    }

    public static func availableMemory() -> Int64 {
        #if os(iOS) || os(visionOS)
        let available = Int64(os_proc_available_memory())
        if available > 0 { return available }
        #endif
        return Int64(ProcessInfo.processInfo.physicalMemory) / 2
    }

    public var loadedModelID: String? { loadedID }

    /// Calls `observer` whenever the state changes; returns a token for `removeObserver`.
    public func addObserver(_ observer: @escaping @Sendable (State) -> Void) -> UUID {
        let id = UUID()
        observers[id] = observer
        observer(state)
        return id
    }

    public func removeObserver(_ id: UUID) {
        observers[id] = nil
    }

    /// The loaded model, loading it first if needed.
    public func container(for model: InstalledModel) async throws -> ModelContainer {
        if loadedID == model.id, let container { return container }
        if let loadTask, loadTask.id == model.id { return try await loadTask.task.value }

        let needed = MemoryFit.runtimeBytes(weightBytes: model.weightBytes)
        let available = memoryForNextModel()
        if MemoryFit.check(weightBytes: model.weightBytes, availableBytes: available) == .tooBig {
            state = .failed(id: model.id, message: LocalModelError.notEnoughMemory(needed: needed, available: available).localizedDescription)
            throw LocalModelError.notEnoughMemory(needed: needed, available: available)
        }

        unload()
        _ = Self.configureMemoryOnce
        state = .loading(id: model.id, fraction: 0)
        let directory = model.directory
        let isVision = model.config.hasVision
        let id = model.id
        let task = Task<ModelContainer, Error> {
            if isVision {
                do {
                    return try await VLMModelFactory.shared.loadContainer(from: directory, using: #huggingFaceTokenizerLoader())
                } catch {
                    // Some repos keep a vision config but load as text models.
                    return try await LLMModelFactory.shared.loadContainer(from: directory, using: #huggingFaceTokenizerLoader())
                }
            }
            return try await LLMModelFactory.shared.loadContainer(from: directory, using: #huggingFaceTokenizerLoader())
        }
        loadTask = (id, task)
        do {
            let loaded = try await task.value
            guard loadTask?.id == id else { throw CancellationError() }
            loadTask = nil
            container = loaded
            loadedID = id
            loadedWeightBytes = model.weightBytes
            state = .loaded(id: id)
            return loaded
        } catch {
            if loadTask?.id == id { loadTask = nil }
            state = .failed(id: id, message: error.localizedDescription)
            throw error
        }
    }

    /// Frees the model's memory (on a memory warning, before deleting it, or to load another).
    public func unload() {
        loadTask?.task.cancel()
        loadTask = nil
        container = nil
        loadedID = nil
        loadedWeightBytes = 0
        MLX.Memory.clearCache()
        state = .idle
    }

    public func unload(id: String) {
        if loadedID == id || loadTask?.id == id { unload() }
    }
}
