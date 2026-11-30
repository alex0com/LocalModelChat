import GueeeCore
import SwiftUI

/// "Connect to a Server": find servers on the network, type an address, or pick a cloud API;
/// then choose a model. Finishing saves the server and opens that model's workspace.
struct AddServerView: View {
    /// Called with the saved server and the chosen model (`nil` if the user saved without one).
    let onFinish: (ServerConnection, String?) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Step] = []
    @State private var scanner = NetworkScanner()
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
                Section {
                    if scanner.isScanning {
                        HStack {
                            ProgressView(value: scanner.progress)
                            Text("\(Int(scanner.progress * 100))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(scanner.found) { server in
                        Button {
                            path.append(.models(server.makeConnection(), apiKey: nil))
                        } label: {
                            HStack {
                                Image(systemName: "server.rack")
                                    .foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(server.title) · \(server.address)")
                                        .foregroundStyle(.primary)
                                    Text(server.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    if !scanner.isScanning {
                        Button(scanner.hasScanned ? "Scan Again" : "Find Servers on This Network", systemImage: "dot.radiowaves.left.and.right") {
                            scanner.start()
                        }
                    }
                    if let message = scanner.message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("On Your Network")
                } footer: {
                    Text("Looks for llama.cpp, Ollama, LM Studio, vLLM and mlx servers on your Wi-Fi network.")
                }

                Section {
                    TextField("192.168.1.20:8080", text: $address)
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
                    Text("A host name or IP address, with the port if you know it. Without a port, the usual ports are tried.")
                }

                Section("Cloud and Other Servers") {
                    NavigationLink(value: Step.details(ServerConnection.preset(.openAI))) {
                        Label("OpenAI", systemImage: "cloud")
                    }
                    NavigationLink(value: Step.details(ServerConnection.preset(.anthropic))) {
                        Label("Anthropic", systemImage: "cloud")
                    }
                    NavigationLink(value: Step.details(ServerConnection.preset(.genericOpenAI, name: "Server", baseURL: URL(string: "https://")))) {
                        Label("Other OpenAI-Compatible Server", systemImage: "network")
                    }
                }

                Section {
                    DisclosureGroup("Can't find your server?") {
                        VStack(alignment: .leading, spacing: 10) {
                            HelpTip(icon: "wifi", text: "This iPhone or iPad must be on the same Wi-Fi network as the computer that runs the server, or on the same VPN (for example Tailscale).")
                            HelpTip(icon: "network", text: "Most servers only listen on their own computer at first. Start llama-server with --host 0.0.0.0, Ollama with OLLAMA_HOST=0.0.0.0, and turn on “Serve on Local Network” in LM Studio.")
                            HelpTip(icon: "lock.shield", text: "Allow incoming connections in the computer's firewall.")
                            HelpTip(icon: "hand.raised", text: "If you turned off Local Network access for GUeeeChat, turn it on in Settings → Privacy & Security → Local Network.")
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
                    ModelsStep(connection: connection, apiKey: apiKey) { saved, modelID in
                        onFinish(saved, modelID)
                    }
                }
            }
            .onAppear {
                if app.settings.localDiscoveryEnabled, !scanner.hasScanned, !scanner.isScanning {
                    scanner.start()
                }
            }
            .onDisappear { scanner.stop() }
        }
    }

    /// Probes a typed address: the given port, or the usual ports on that host.
    private func connectToAddress() {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let normalized = URLBuilder.normalize(trimmed) else {
            addressError = "That doesn't look like an address."
            return
        }
        addressError = nil
        isConnecting = true
        Task {
            defer { isConnecting = false }
            let host = normalized.base.host ?? trimmed
            if let port = normalized.base.port {
                if let server = await LocalDiscovery.probe(host: host, port: port) {
                    var connection = server.makeConnection()
                    connection.baseURL = normalized.base
                    path.append(.models(connection, apiKey: nil))
                } else {
                    // Not answering /v1/models without a key: let the user fill in the details.
                    var connection = ServerConnection.preset(.genericOpenAI, name: host, baseURL: normalized.base)
                    connection.apiPrefix = normalized.prefix
                    addressError = "No server answered at \(host):\(port). Check the address, or enter the details by hand."
                    path.append(.details(connection))
                }
            } else {
                let found = await LocalDiscovery.scan(host: host)
                if let first = found.first {
                    path.append(.models(first.makeConnection(), apiKey: nil))
                } else {
                    addressError = "No server answered on \(host) on the usual ports (\(LocalDiscovery.defaultPorts.map(String.init).joined(separator: ", ")))."
                }
            }
        }
    }
}

/// Name, engine, address and API key for a server that wasn't found automatically.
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
                Picker("Engine", selection: $connection.engine) {
                    ForEach(EngineKind.allCases) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                }
                .onChange(of: connection.engine) { _, engine in
                    connection.apiStyle = engine.defaultAPIStyle
                    if urlText.isEmpty || urlText == "https://" { urlText = engine.defaultBaseURL.absoluteString }
                }
                TextField("URL", text: $urlText)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section {
                SecureField(connection.engine.requiresAPIKey ? "Required" : "Optional", text: $apiKey)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("API Key")
            } footer: {
                Text("Stored in the Keychain on this device. Local servers usually don't need a key.")
            }
        }
        .navigationTitle(connection.engine.isLocalByDefault ? "Server Details" : connection.engine.displayName)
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
                        configured.name = configured.baseURL.host ?? configured.engine.displayName
                    }
                    onNext(configured, apiKey.isEmpty ? nil : apiKey)
                }
                .disabled(URLBuilder.normalize(urlText) == nil || (connection.engine.requiresAPIKey && apiKey.isEmpty))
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
                    Text("\(connection.engine.displayName) · \(connection.hostDescription)")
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
            if model.supportsVision == true {
                Image(systemName: "eye").foregroundStyle(.secondary).accessibilityLabel("Vision")
            }
            if let context = model.contextLength {
                Text(MetricsFormatter.compactTokens(context))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let state = model.loadState, state != .unknown {
                Text(state.rawValue.capitalized)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(state == .loaded ? Color.green.opacity(0.18) : Color.secondary.opacity(0.15), in: Capsule())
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

/// Scans the device's subnet for servers on the usual ports.
@MainActor
@Observable
final class NetworkScanner {
    private(set) var found: [DiscoveredServer] = []
    private(set) var isScanning = false
    private(set) var hasScanned = false
    private(set) var progress = 0.0
    private(set) var message: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    func start() {
        stop()
        found = []
        message = nil
        progress = 0
        let interfaces = NetworkTools.localIPv4Addresses()
        guard let interface = interfaces.first else {
            message = "This device isn't connected to a Wi-Fi or local network."
            hasScanned = true
            return
        }
        isScanning = true
        let hosts = NetworkDiscovery.hosts(around: interface.address, prefixLength: interface.prefixLength)
        task = Task { [weak self] in
            let stream = NetworkDiscovery.scan(hosts: hosts, isOpen: { host, port in
                await NetworkTools.isPortOpen(host: host, port: port)
            })
            for await event in stream {
                guard let self else { return }
                switch event {
                case .found(let server):
                    if !self.found.contains(where: { $0.id == server.id }) {
                        self.found.append(server)
                        Haptics.tap()
                    }
                case .progress(let done, let total):
                    self.progress = total == 0 ? 1 : Double(done) / Double(total)
                }
            }
            guard let self else { return }
            self.isScanning = false
            self.hasScanned = true
            if self.found.isEmpty, !Task.isCancelled {
                self.message = "No servers found on \(interface.address.split(separator: ".").prefix(3).joined(separator: ".")).x. Make sure the server listens on the network (see below), or enter its address."
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        isScanning = false
    }
}
