import Foundation
import GueeeCore

/// A model whose files are on this device.
public struct InstalledModel: Identifiable, Sendable, Hashable {
    /// Same as `LocalModelEntry.id`: the repo, plus the variant folder when there is one.
    public var id: String
    public var entry: LocalModelEntry
    public var directory: URL
    /// Size of the files on disk.
    public var bytes: Int64
    public var config: LocalModelConfig
    public var installedAt: Date

    /// Bytes of the weights (what has to fit in memory).
    public var weightBytes: Int64
    /// Sampling defaults from the model's `generation_config.json`.
    public var generationDefaults: SamplingSettings

    public var remoteModel: RemoteModel {
        RemoteModel(
            id: id,
            ownedBy: entry.repo.split(separator: "/").first.map(String.init),
            contextLength: config.contextLength,
            inputModalities: config.hasVision ? ["text", "image"] : ["text"]
        )
    }
}

public enum LocalModelError: LocalizedError, Sendable {
    case notInstalled(String)
    case notEnoughMemory(needed: Int64, available: Int64)
    case notEnoughStorage(needed: Int64, available: Int64)
    case noWeights(String)
    case download(String)
    case appleModelUnavailable(String)

    public var errorDescription: String? {
        switch self {
        case .notInstalled(let id):
            "\(ModelNameFormatter.shortName(id)) isn't downloaded. Download it in the model library."
        case .notEnoughMemory(let needed, let available):
            "This model needs about \(Self.format(needed)) of memory, but only \(Self.format(available)) is available to the app. Choose a smaller model."
        case .notEnoughStorage(let needed, let available):
            "The download needs \(Self.format(needed)), but only \(Self.format(available)) of storage is free."
        case .noWeights(let id):
            "\(id) has no MLX weights (.safetensors). Use a model converted for MLX, such as one from mlx-community."
        case .download(let message):
            message
        case .appleModelUnavailable(let reason):
            reason
        }
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }
}

/// Where downloaded models live: `Application Support/GUeeeChat/Models/<org>__<name>[__<variant>]`,
/// excluded from iCloud and device backups (they can be downloaded again).
public actor LocalModelStore {
    public static let shared = LocalModelStore()

    private static let markerName = ".gueee-model.json"

    private struct Marker: Codable {
        var entry: LocalModelEntry
        var installedAt: Date
    }

    public let root: URL

    public init(root: URL? = nil) {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GUeeeChat", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
        self.root = base
    }

    public func directory(for id: String) -> URL {
        root.appendingPathComponent(id.replacingOccurrences(of: "/", with: "__"), isDirectory: true)
    }

    /// Models with a completed download, newest first.
    public func installed() -> [InstalledModel] {
        let fileManager = FileManager.default
        guard let folders = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        return folders.compactMap { folder in
            let markerURL = folder.appendingPathComponent(Self.markerName)
            guard let data = try? Data(contentsOf: markerURL),
                  let marker = try? JSONDecoder().decode(Marker.self, from: data) else { return nil }
            let config = (try? Data(contentsOf: folder.appendingPathComponent("config.json"))).map(LocalModelConfig.parse) ?? LocalModelConfig()
            let (total, weights) = Self.sizes(of: folder)
            let defaults = (try? Data(contentsOf: folder.appendingPathComponent("generation_config.json"))).map(GenerationDefaults.parse) ?? SamplingSettings()
            return InstalledModel(id: marker.entry.id, entry: marker.entry, directory: folder, bytes: total, config: config,
                                  installedAt: marker.installedAt, weightBytes: weights, generationDefaults: defaults)
        }
        .sorted { $0.installedAt > $1.installedAt }
    }

    public func model(id: String) -> InstalledModel? {
        installed().first { $0.id == id }
    }

    public func delete(id: String) throws {
        let folder = directory(for: id)
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    /// Bytes used by all downloaded models.
    public func totalBytes() -> Int64 {
        installed().reduce(0) { $0 + $1.bytes }
    }

    /// Free storage, as the system reports it for important downloads.
    public static func availableStorage() -> Int64 {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? Int64.max
    }

    /// Prepares the model folder (excluded from backup) for a download.
    func prepareFolder(for entry: LocalModelEntry) throws -> URL {
        var folder = directory(for: entry.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        var rootURL = root
        try? rootURL.setResourceValues(values)
        return folder
    }

    /// Marks a download complete, so the model appears as installed.
    func markInstalled(_ entry: LocalModelEntry) throws {
        let data = try JSONEncoder().encode(Marker(entry: entry, installedAt: Date()))
        try data.write(to: directory(for: entry.id).appendingPathComponent(Self.markerName), options: .atomic)
    }

    private static func sizes(of folder: URL) -> (total: Int64, weights: Int64) {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return (0, 0) }
        var total: Int64 = 0
        var weights: Int64 = 0
        for case let url as URL in enumerator {
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            total += size
            if url.pathExtension == "safetensors" { weights += size }
        }
        return (total, weights)
    }
}
