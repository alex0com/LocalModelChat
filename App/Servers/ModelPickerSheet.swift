import GueeeCore
import SwiftUI

/// Every model a server lists, searchable.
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
    @State private var error: InferenceError?
    @State private var isLoading = true
    @State private var query = ""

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
        return sorted.filter { $0.id.localizedCaseInsensitiveContains(query) }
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
            ModelRow(model: model)
        }
        .accessibilityHint("\(actionLabel) \(model.displayName)")
    }

    private func load() async {
        guard let connection else { return }
        isLoading = true
        error = nil
        let key = app.apiKey(for: connection)
        do {
            models = try await ProviderFactory.make(connection: connection, apiKey: key).listModels()
        } catch {
            self.error = InferenceError.from(error)
        }
        isLoading = false
    }
}
