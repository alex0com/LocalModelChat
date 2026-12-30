import GueeeCore
import SwiftUI

/// "Connect to a Server": type an OpenAI-compatible server's address or pick a cloud API, then
/// choose a model. Finishing saves the server and opens that model's workspace.
struct AddServerView: View {
    /// Called with the saved server and the chosen model (`nil` if the user saved without one).
    let onFinish: (ServerConnection, String?) -> Void
    /// Opens the on-device model library instead.
    var onOnDevice: (() -> Void)?

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Step] = []
    @State private var address = ""
    @State private var isConnecting = false
    @State private var addressError: String?

    enum Step: Hashable {
        case details(ServerConnection)
        case models(ServerConnection, apiKey: String?)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                if let onOnDevice {
                    Section {
                        Button(action: onOnDevice) {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(UIDevice.current.userInterfaceIdiom == .pad ? "Run Models on This iPad" : "Run Models on This iPhone")
                                        .foregroundStyle(.primary)
                                    Text("Download an open model, or use Apple's built-in model. Works offline.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
                            }
                        }
                    }
                }
                Section {
                    TextField("192.168.1.20:8000/v1", text: $address)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit(connectToAddress)
                    if let addressError {
                        Label(addressError, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    Button {
                        connectToAddress()
                    } label: {
                        HStack {
                            Text("Connect")
                            if isConnecting {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || isConnecting)
                } header: {
                    Text("Server Address")
                } footer: {
                    Text("The address of an OpenAI-compatible server, with its port, as it would appear in another app's settings.")
                }

                Section("Cloud and Other Servers") {
                    NavigationLink(value: Step.details(.openAI())) {
                        Label("OpenAI", systemImage: "cloud")
                    }
                    NavigationLink(value: Step.details(.anthropic())) {
                        Label("Anthropic", systemImage: "cloud")
                    }
                    NavigationLink(value: Step.details(.openAICompatible(name: "", baseURL: URL(string: "https://")!))) {
                        Label("OpenAI-Compatible Server with an API Key", systemImage: "network")
                    }
                }

                Section {
                    DisclosureGroup("Can't find your server?") {
                        VStack(alignment: .leading, spacing: 10) {
                            HelpTip(icon: "wifi", text: "This iPhone or iPad must be on the same Wi-Fi network as the computer that runs the server, or on the same VPN (for example Tailscale).")
                            HelpTip(icon: "network", text: "Many servers only listen on their own computer at first. Start the server so it listens on the network; most have a host option for this, such as 0.0.0.0.")
                            HelpTip(icon: "lock.shield", text: "Allow incoming connections in the computer's firewall.")
                            HelpTip(icon: "hand.raised", text: "If you turned off Local Network access for Local Model Chat, turn it on in Settings → Privacy & Security → Local Network.")
                            Button("Open Settings") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Connect to a Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !app.connections.isEmpty {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .details(let connection):
                    ServerDetailsStep(connection: connection) { configured, key in
                        path.append(.models(configured, apiKey: key))
                    }
                case .models(let connection, let apiKey):
                    ModelsStep(connection: connection, apiKey: apiKey, onFinish: { saved, modelID in
                        onFinish(saved, modelID)
                    }, onEditDetails: {
                        path.append(.details(connection))
                    })
                }
            }
        }
    }

    /// Goes to the model list for a typed address.
    private func connectToAddress() {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let normalized = URLBuilder.normalize(trimmed), let host = normalized.base.host else {
            addressError = "That doesn't look like an address."
            return
        }
        addressError = nil
        var connection = ServerConnection.openAICompatible(name: host, baseURL: normalized.base)
        connection.apiPrefix = normalized.prefix
        path.append(.models(connection, apiKey: nil))
    }
}

/// Name, address and API key: cloud APIs and servers that need a key.
private struct ServerDetailsStep: View {
    @State var connection: ServerConnection
    let onNext: (ServerConnection, String?) -> Void
    @State private var urlText = ""
    @State private var apiKey = ""

    var body: some View {
        Form {
            Section("Server") {
                LabeledContent("Name") {
                    TextField("Name", text: $connection.name)
                        .multilineTextAlignment(.trailing)
                }
                TextField("URL", text: $urlText)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section {
                SecureField(connection.requiresAPIKey ? "Required" : "Optional", text: $apiKey)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("API Key")
            } footer: {
                Text("Stored in the Keychain on this device. Local servers usually don't need a key.")
            }
        }
        .navigationTitle(connection.isOpenAI || connection.apiStyle == .anthropicMessages ? connection.kindLabel : "Server Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Next") {
                    var configured = connection
                    if let normalized = URLBuilder.normalize(urlText) {
                        configured.baseURL = normalized.base
                        configured.apiPrefix = normalized.prefix
                    }
                    if configured.name.trimmingCharacters(in: .whitespaces).isEmpty {
                        configured.name = configured.baseURL.host ?? configured.kindLabel
                    }
                    onNext(configured, apiKey.isEmpty ? nil : apiKey)
                }
                .disabled(URLBuilder.normalize(urlText) == nil || (connection.requiresAPIKey && apiKey.isEmpty))
            }
        }
        .onAppear {
            if urlText.isEmpty { urlText = connection.baseURL.absoluteString == "https:" ? "https://" : connection.baseURL.absoluteString }
        }
    }
}

/// Lists the server's models; picking one saves the server and opens the model.
private struct ModelsStep: View {
    let connection: ServerConnection
    let apiKey: String?
    let onFinish: (ServerConnection, String?) -> Void
    /// Opens the details step, to add an API key or fix the address.
    let onEditDetails: () -> Void

    @Environment(AppModel.self) private var app
    @State private var models: [RemoteModel] = []
    @State private var error: InferenceError?
    @State private var isLoading = true
    @State private var query = ""
    @State private var isSaving = false

    var body: some View {
        List {
            if isLoading {
                HStack {
                    ProgressView()
                    Text("Asking \(connection.hostDescription) for its models…")
                        .foregroundStyle(.secondary)
                }
            } else if let error {
                Section {
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    if let suggestion = error.recoverySuggestion {
                        Text(suggestion).font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("Try Again") { Task { await load() } }
                    Button("Add an API Key or Change the Address…", action: onEditDetails)
                    Button("Save Server Without a Model") { Task { await finish(nil) } }
                }
            } else {
                Section {
                    ForEach(filtered) { model in
                        Button {
                            Task { await finish(model.id) }
                        } label: {
                            ModelRow(model: model)
                        }
                        .disabled(isSaving)
                    }
                } header: {
                    Text("\(connection.kindLabel) · \(connection.hostDescription)")
                } footer: {
                    Text("Each model you open gets its own list of chats and settings. You can add more models later.")
                }
            }
        }
        .navigationTitle("Choose a Model")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search models")
        .task { await load() }
    }

    private var filtered: [RemoteModel] {
        let sorted = ModelNameFormatter.sortedByShortName(models) { $0.id }
        guard !query.isEmpty else { return sorted }
        return sorted.filter { $0.id.localizedCaseInsensitiveContains(query) }
    }

    private func load() async {
        isLoading = true
        error = nil
        do {
            models = try await ProviderFactory.make(connection: connection, apiKey: apiKey).listModels()
            if models.isEmpty { error = .invalidResponse("The server didn't list any models.") }
        } catch {
            self.error = InferenceError.from(error)
        }
        isLoading = false
    }

    private func finish(_ modelID: String?) async {
        isSaving = true
        let saved = await app.saveConnection(connection, apiKey: apiKey)
        Haptics.success()
        onFinish(saved, modelID)
    }
}

/// One model in a picker: name, full ID, badges.
struct ModelRow: View {
    let model: RemoteModel
    var isCurrent = false

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.displayName)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if model.displayName != model.id {
                    Text(model.id)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if ImageModelSupport.resolve(model: model, override: nil, modelID: model.id) != nil {
                Image(systemName: "photo.badge.plus").foregroundStyle(.secondary).accessibilityLabel("Image model")
            } else if model.supportsVision == true {
                Image(systemName: "eye").foregroundStyle(.secondary).accessibilityLabel("Vision")
            }
            if let context = model.contextLength {
                Text(MetricsFormatter.compactTokens(context))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if isCurrent {
                Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Current")
            }
        }
    }
}

struct HelpTip: View {
    let icon: String
    let text: String

    var body: some View {
        Label {
            Text(text).font(.footnote)
        } icon: {
            Image(systemName: icon).foregroundStyle(.tint)
        }
    }
}
