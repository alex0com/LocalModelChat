import GueeeCore
import SwiftUI

/// Every model a server lists, searchable. On llama.cpp routers, models can be loaded and
/// unloaded with swipe actions.
struct ModelPickerSheet: View {
    let connectionID: UUID
    let title: String
    let actionLabel: String
    var excludedModelID: String?
    var footer: String?
    let onPick: (String) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var models: [RemoteModel] = []
    @State private var isRouter = false
    @State private var error: InferenceError?
    @State private var isLoading = true
    @State private var query = ""
    @State private var busyModelID: String?

    var body: some View {
        NavigationStack {
            List {
                if isLoading && models.isEmpty {
                    HStack {
                        ProgressView()
                        Text("Loading models…").foregroundStyle(.secondary)
                    }
                } else if let error, models.isEmpty {
                    Section {
                        Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        if let suggestion = error.recoverySuggestion {
                            Text(suggestion).font(.footnote).foregroundStyle(.secondary)
                        }
                        Button("Try Again") { Task { await load() } }
                    }
                } else {
                    if !added.isEmpty {
                        Section("Added") {
                            ForEach(added) { model in row(model) }
                        }
                    }
                    Section {
                        ForEach(others) { model in row(model) }
                    } header: {
                        Text(added.isEmpty ? "Models" : "More Models")
                    } footer: {
                        if let footer { Text(footer) }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search models")
            .refreshable { await load() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private var connection: ServerConnection? { app.connection(connectionID) }

    private var visible: [RemoteModel] {
        let sorted = ModelNameFormatter.sortedByShortName(models.filter { $0.id != excludedModelID }) { $0.id }
        guard !query.isEmpty else { return sorted }
        return sorted.filter { $0.id.localizedCaseInsensitiveContains(query) || $0.aliases.contains { $0.localizedCaseInsensitiveContains(query) } }
    }

    private var addedIDs: Set<String> {
        Set(app.listedWorkspaces(for: connectionID).map(\.modelID))
    }

    private var added: [RemoteModel] { visible.filter { addedIDs.contains($0.id) } }
    private var others: [RemoteModel] { visible.filter { !addedIDs.contains($0.id) } }

    private func row(_ model: RemoteModel) -> some View {
        Button {
            Haptics.tap()
            onPick(model.id)
        } label: {
            HStack {
                ModelRow(model: model)
                if busyModelID == model.id { ProgressView() }
            }
        }
        .accessibilityHint("\(actionLabel) \(model.displayName)")
        .swipeActions(edge: .trailing) {
            if isRouter {
                if model.loadState == .loaded {
                    Button("Unload", systemImage: "eject") { Task { await setLoaded(model.id, false) } }
                        .tint(.orange)
                } else {
                    Button("Load", systemImage: "bolt") { Task { await setLoaded(model.id, true) } }
                        .tint(.green)
                }
            }
        }
    }

    private func load() async {
        guard let connection else { return }
        isLoading = true
        error = nil
        let key = app.apiKey(for: connection)
        let probe = await ServerProbe(connection: connection, apiKey: key).probe()
        if probe.capabilities.reachable, !probe.capabilities.models.isEmpty {
            models = probe.capabilities.models
            isRouter = probe.capabilities.isRouter
        } else {
            do {
                models = try await ProviderFactory.make(connection: connection, apiKey: key).listModels()
            } catch {
                self.error = InferenceError.from(error)
            }
        }
        isLoading = false
    }

    private func setLoaded(_ modelID: String, _ loaded: Bool) async {
        guard let connection else { return }
        busyModelID = modelID
        defer { busyModelID = nil }
        let client = LlamaCppClient(connection: connection, apiKey: app.apiKey(for: connection))
        do {
            if loaded { try await client.loadModel(modelID) } else { try await client.unloadModel(modelID) }
            Haptics.success()
        } catch {
            app.showError("Couldn't \(loaded ? "load" : "unload") \(ModelNameFormatter.shortName(modelID)): \(error.localizedDescription)")
        }
        await load()
        await app.refreshServer(connectionID)
    }
}
