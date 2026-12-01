import GueeeCore
import GueeeLocal
import SwiftUI

/// On-device models: what's on this device (to open), what can be downloaded, and any
/// Hugging Face model by ID. Sizes and a memory check tell what will run.
struct ModelLibraryView: View {
    /// Opens a downloaded model (or Apple's) as a workspace.
    let onOpen: (String) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var customID = ""
    @State private var customError: String?
    @State private var deleting: InstalledModel?

    private var library: OnDeviceLibrary { app.onDevice }

    var body: some View {
        NavigationStack {
            List {
                onThisDevice
                available
                custom
                Section {
                    LabeledContent("Memory for Models", value: OnDeviceLibrary.bytes(library.availableMemory))
                    LabeledContent("Storage Used", value: OnDeviceLibrary.bytes(library.storageUsed))
                } footer: {
                    Text("iOS lets an app use only part of the device's memory. Models that don't fit are marked; the app checks again before loading one.")
                }
            }
            .navigationTitle("On-Device Models")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await library.refresh() }
            .refreshable { await library.refresh() }
            .confirmationDialog(
                "Delete \(deleting?.entry.name ?? "model")?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible,
                presenting: deleting
            ) { model in
                Button("Delete \(OnDeviceLibrary.bytes(model.bytes))", role: .destructive) {
                    Task { await library.delete(model.id) }
                }
            } message: { _ in
                Text("Its chats stay. You can download the model again at any time.")
            }
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var onThisDevice: some View {
        Section {
            AppleModelRow(reason: library.appleModelUnavailableReason) {
                onOpen(LocalModelCatalog.appleModelID)
            }
            ForEach(library.installed) { model in
                Button {
                    onOpen(model.id)
                } label: {
                    HStack(spacing: 12) {
                        ModelIcon(vision: model.config.hasVision)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.entry.name).foregroundStyle(.primary)
                            Text("\(OnDeviceLibrary.bytes(model.bytes)) · \(model.config.hasVision ? "Images · " : "")\(statusText(model.id))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        FitBadge(fit: library.fit(weightBytes: model.weightBytes))
                    }
                }
                .swipeActions {
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = model }
                }
                .contextMenu {
                    Button("Open", systemImage: "bubble.left") { onOpen(model.id) }
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = model }
                }
            }
        } header: {
            Text("On This Device")
        } footer: {
            if library.installed.isEmpty {
                Text("Download a model below. Downloads keep going briefly if you switch apps; if one stops, start it again and it continues.")
            }
        }
    }

    @ViewBuilder
    private var available: some View {
        let entries = LocalModelCatalog.entries.filter { !library.isInstalled($0.id) }
        if !entries.isEmpty {
            Section("Available to Download") {
                ForEach(entries) { entry in
                    CatalogRow(entry: entry, fit: library.fit(weightBytes: entry.weightBytes), download: library.downloads[entry.id]) {
                        library.download(entry) { installed in onOpen(installed.id) }
                    } cancel: {
                        library.cancelDownload(entry.id)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var custom: some View {
        let pending = library.downloads.keys.filter { id in LocalModelCatalog.entry(id: id) == nil && !library.isInstalled(id) }.sorted()
        Section {
            ForEach(pending, id: \.self) { id in
                if let progress = library.downloads[id] {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(ModelNameFormatter.shortName(id))
                            ProgressView(value: progress.fraction)
                        }
                        Button("Cancel", systemImage: "xmark.circle.fill") { library.cancelDownload(id) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
            }
            TextField("mlx-community/model-name", text: $customID)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.go)
                .onSubmit(downloadCustom)
            if let customError {
                Text(customError).font(.footnote).foregroundStyle(.orange)
            }
            Button("Download", systemImage: "arrow.down.circle", action: downloadCustom)
                .disabled(customID.trimmingCharacters(in: .whitespaces).isEmpty)
        } header: {
            Text("Any MLX Model")
        } footer: {
            Text("A Hugging Face model converted for MLX, such as one from mlx-community. Check its size first: it must fit in the memory shown below.")
        }
    }

    private func downloadCustom() {
        guard let entry = LocalModelEntry.custom(customID) else {
            customError = "Enter a model ID like mlx-community/Qwen3.5-4B-4bit."
            return
        }
        customError = nil
        customID = ""
        library.download(entry) { installed in onOpen(installed.id) }
    }

    private func statusText(_ id: String) -> String {
        switch library.runtimeState {
        case .loaded(let loaded) where loaded == id: return "In memory"
        case .loading(let loading, _) where loading == id: return "Loading…"
        default: return "Downloaded"
        }
    }
}

private struct AppleModelRow: View {
    let reason: String?
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                Image(systemName: "apple.intelligence")
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple On-Device Model").foregroundStyle(.primary)
                    Text(reason ?? "Built in · no download")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .disabled(reason != nil)
    }
}

private struct CatalogRow: View {
    let entry: LocalModelEntry
    let fit: MemoryFit
    let download: OnDeviceLibrary.Download?
    let start: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ModelIcon(vision: entry.vision)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(entry.name).font(.body.weight(.medium))
                    if entry.isRecommended {
                        Text("Recommended")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                            .foregroundStyle(.tint)
                    }
                }
                Text(entry.summary).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Text(OnDeviceLibrary.bytes(entry.weightBytes))
                    FitBadge(fit: fit)
                }
                .font(.caption)
                if let download {
                    ProgressView(value: download.fraction) {
                        Text("\(OnDeviceLibrary.bytes(download.completedBytes)) of \(OnDeviceLibrary.bytes(download.totalBytes))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 4)
            if download != nil {
                Button("Cancel Download", systemImage: "xmark.circle.fill", action: cancel)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            } else {
                Button("Download", systemImage: "arrow.down.circle", action: start)
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .buttonStyle(.borderless)
                    .disabled(fit == .tooBig)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ModelIcon: View {
    let vision: Bool

    var body: some View {
        Image(systemName: vision ? "eye" : "cpu")
            .font(.title3)
            .foregroundStyle(.tint)
            .frame(width: 32)
    }
}

/// "Fits", "Tight" or "Too big" for this device's memory.
struct FitBadge: View {
    let fit: MemoryFit

    var body: some View {
        let (text, color): (String, Color) = switch fit {
        case .fits: ("Fits", .green)
        case .tight: ("Tight fit", .orange)
        case .tooBig: ("Too big for this device", .red)
        }
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}
