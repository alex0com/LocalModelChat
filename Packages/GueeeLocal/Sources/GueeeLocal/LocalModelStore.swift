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

/// Where models live: the app's own storage (`Application Support/GUeeeChat/Models`, excluded from
/// backups), or a folder the user chose in Files, which other apps can share. Each model is a folder
/// `<org>__<name>[__<variant>]` (or `<org>/<name>`) with MLX weights.
///
/// Models in both places are listed; downloads go to the chosen folder. A folder counts as a model
/// when it has this app's marker, Local Agent Shell's, or just `config.json` and `.safetensors` weights, so
/// folders copied in with Finder, AirDrop or another app appear too.
public actor LocalModelStore {
    public static let shared = LocalModelStore()

    private static let markerName = ".gueee-model.json"
    /// In a folder while its download runs (or after it stopped): not a model yet.
    private static let downloadingName = ".gueee-downloading"
    /// Markers other apps with the same layout write (Local Agent Shell, earlier called AgentiSH).
    private static let otherMarkerNames = [".localagent-model.json", ".agentios-model.json"]
    private static let otherDownloadingNames = [".localagent-downloading", ".agentios-downloading"]

    private struct Marker: Codable {
        var entry: LocalModelEntry
        var installedAt: Date
    }

    /// The app's own storage.
    public static let defaultRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("GUeeeChat", isDirectory: true)
        .appendingPathComponent("Models", isDirectory: true)

    /// Where downloads go: the chosen folder, or the app's storage.
    public private(set) var root: URL
    /// The app's own storage (`defaultRoot`; another folder in tests).
    public let appStorage: URL

    public init(root: URL? = nil, appStorage: URL = LocalModelStore.defaultRoot) {
        self.appStorage = appStorage
        self.root = root ?? appStorage
    }

    /// Uses `folder` for downloads (and lists its models); `nil` goes back to the app's storage.
    public func setRoot(_ folder: URL?) {
        root = folder ?? appStorage
    }

    /// Whether downloads go to a folder the user chose.
    public var usesCustomRoot: Bool { root.standardizedFileURL != appStorage.standardizedFileURL }

    public func directory(for id: String) -> URL {
        root.appendingPathComponent(id.replacingOccurrences(of: "/", with: "__"), isDirectory: true)
    }

    /// Models with a completed download or copy, newest first; one per ID, the chosen folder's first.
    public func installed() -> [InstalledModel] {
        var seen: Set<String> = []
        var models: [InstalledModel] = []
        let roots = usesCustomRoot ? [root, appStorage] : [root]
        for base in roots {
            for model in Self.models(in: base) where seen.insert(model.id).inserted {
                models.append(model)
            }
        }
        return models.sorted { $0.installedAt > $1.installedAt }
    }

    /// Models in the app's own storage (for moving them to the chosen folder).
    public func modelsInAppStorage() -> [InstalledModel] {
        usesCustomRoot ? Self.models(in: appStorage) : []
    }

    public func model(id: String) -> InstalledModel? {
        installed().first { $0.id == id }
    }

    public func delete(id: String) throws {
        let folder = model(id: id)?.directory ?? directory(for: id)
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    /// Moves the models in the app's storage to the chosen folder (a copy and delete when they're on
    /// different volumes). `progress` gets the bytes moved so far and the total.
    public func moveAppStorageModels(progress: @escaping @Sendable (Int64, Int64) -> Void) throws {
        guard usesCustomRoot else { return }
        let models = Self.models(in: appStorage)
        let total = models.reduce(0) { $0 + $1.bytes }
        var moved: Int64 = 0
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        for model in models {
            let destination = directory(for: model.id)
            if fileManager.fileExists(atPath: destination.path) {
                // Already there (copied before): the app's copy goes.
                try fileManager.removeItem(at: model.directory)
            } else {
                do {
                    try fileManager.moveItem(at: model.directory, to: destination)
                } catch {
                    let partial = destination.appendingPathExtension("partial")
                    try? fileManager.removeItem(at: partial)
                    try fileManager.copyItem(at: model.directory, to: partial)
                    try fileManager.moveItem(at: partial, to: destination)
                    try fileManager.removeItem(at: model.directory)
                }
            }
            moved += model.bytes
            progress(moved, total)
        }
    }

    /// The model folders in `base`: `org__name[__variant]`, or `org/name` one level down.
    private static func models(in base: URL) -> [InstalledModel] {
        let fileManager = FileManager.default
        guard let folders = try? fileManager.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var models: [InstalledModel] = []
        for folder in folders where isDirectory(folder) && folder.pathExtension != "partial" {
            if let model = model(at: folder, nameParts: folder.lastPathComponent.components(separatedBy: "__")) {
                models.append(model)
            } else if let children = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for child in children where isDirectory(child) {
                    if let model = model(at: child, nameParts: [folder.lastPathComponent, child.lastPathComponent]) {
                        models.append(model)
                    }
                }
            }
        }
        return models
    }

    private static func model(at folder: URL, nameParts: [String]) -> InstalledModel? {
        let fileManager = FileManager.default
        guard !([downloadingName] + otherDownloadingNames).contains(where: { fileManager.fileExists(atPath: folder.appendingPathComponent($0).path) }) else { return nil }
        var entry: LocalModelEntry?
        var installedAt: Date?
        for name in [markerName] + otherMarkerNames {
            if let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
               let marker = try? JSONDecoder().decode(Marker.self, from: data) {
                entry = marker.entry
                installedAt = marker.installedAt
                break
            }
        }
        if entry == nil {
            // A folder copied in without a marker: a model if it has a config and MLX weights.
            guard fileManager.fileExists(atPath: folder.appendingPathComponent("config.json").path),
                  let files = try? fileManager.contentsOfDirectory(atPath: folder.path),
                  files.contains(where: { $0.hasSuffix(".safetensors") }),
                  nameParts.count == 2 || nameParts.count == 3,
                  hasAllShards(folder, files: Set(files))
            else { return nil }
            let id = nameParts.joined(separator: "/")
            entry = LocalModelCatalog.entries.first { $0.id == id } ?? LocalModelEntry.custom(id)
            installedAt = (try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date.distantPast
        }
        guard let entry, let installedAt else { return nil }
        let config = (try? Data(contentsOf: folder.appendingPathComponent("config.json"))).map(LocalModelConfig.parse) ?? LocalModelConfig()
        let (total, weights) = sizes(of: folder)
        let defaults = (try? Data(contentsOf: folder.appendingPathComponent("generation_config.json"))).map(GenerationDefaults.parse) ?? SamplingSettings()
        return InstalledModel(id: entry.id, entry: entry, directory: folder, bytes: total, config: config,
                              installedAt: installedAt, weightBytes: weights, generationDefaults: defaults)
    }

    /// Every weight file the index lists is there (a copy may still be in progress).
    private static func hasAllShards(_ folder: URL, files: Set<String>) -> Bool {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("model.safetensors.index.json")),
              let index = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let map = index["weight_map"] as? [String: String]
        else { return true }
        return Set(map.values).isSubset(of: files)
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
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
        if !usesCustomRoot {
            var rootURL = root
            try? rootURL.setResourceValues(values)
        }
        FileManager.default.createFile(atPath: folder.appendingPathComponent(Self.downloadingName).path, contents: Data())
        return folder
    }

    /// Marks a download complete, so the model appears as installed.
    func markInstalled(_ entry: LocalModelEntry) throws {
        let data = try JSONEncoder().encode(Marker(entry: entry, installedAt: Date()))
        try data.write(to: directory(for: entry.id).appendingPathComponent(Self.markerName), options: .atomic)
        try? FileManager.default.removeItem(at: directory(for: entry.id).appendingPathComponent(Self.downloadingName))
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
