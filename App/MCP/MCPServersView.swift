import GueeeCore
import GueeeMCP
import SwiftUI
import UniformTypeIdentifiers

/// MCP servers: add, import, connect, inspect their tools and logs.
struct MCPServersView: View {
    @Environment(AppModel.self) private var app
    @State private var editing: MCPServerConfig?
    @State private var isImporting = false
    @State private var importMessage: String?

    var body: some View {
        List {
            Section {
                ForEach(app.mcpServers) { server in
                    NavigationLink {
                        MCPServerDetail(serverID: server.id)
                    } label: {
                        MCPServerRow(server: server, state: app.mcpStates[server.id])
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { Task { await app.deleteMCPServer(server) } }
                    }
                }
            } footer: {
                Text("Turn on servers for a model in its settings (ⓘ in a chat). Servers that run as local programs (stdio) can't run on iPhone or iPad; use their HTTP version, an HTTP bridge, or llama-server's --mcp-servers-config.")
            }
        }
        .navigationTitle("MCP Servers")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Add Server…", systemImage: "plus") {
                        editing = MCPServerConfig(name: "", transport: .http(url: URL(string: "https://example.com/mcp")!, headers: [:]))
                    }
                    Button("Import mcpServers JSON…", systemImage: "square.and.arrow.down") { isImporting = true }
                    Button("Paste mcpServers JSON", systemImage: "doc.on.clipboard") {
                        if let string = UIPasteboard.general.string { importJSON(Data(string.utf8)) }
                    }
                    if !app.mcpServers.isEmpty {
                        ShareLink(item: String(decoding: MCPServersJSON.export(app.mcpServers), as: UTF8.self)) {
                            Label("Export mcpServers JSON", systemImage: "square.and.arrow.up")
                        }
                    }
                } label: {
                    Label("Add", systemImage: "plus")
                }
            }
        }
        .overlay {
            if app.mcpServers.isEmpty {
                ContentUnavailableView {
                    Label("No MCP Servers", systemImage: "wrench.and.screwdriver")
                } description: {
                    Text("Add a server by URL, or import the mcpServers JSON you use with other apps.")
                }
            }
        }
        .sheet(item: $editing) { server in
            NavigationStack {
                MCPServerEditor(server: server)
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json, .plainText]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) { importJSON(data) }
        }
        .alert("Import", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importMessage ?? "")
        }
    }

    private func importJSON(_ data: Data) {
        Task {
            do {
                let result = try await app.importMCPServers(from: data)
                var lines: [String] = []
                lines.append(result.added.isEmpty ? "No servers added." : "Added \(result.added.joined(separator: ", ")).")
                if !result.skippedExisting.isEmpty { lines.append("Already here: \(result.skippedExisting.joined(separator: ", ")).") }
                if !result.skippedStdio.isEmpty {
                    lines.append("Skipped \(result.skippedStdio.joined(separator: ", ")): they run as local programs, which iPhone and iPad can't start.")
                }
                importMessage = lines.joined(separator: "\n\n")
            } catch {
                importMessage = error.localizedDescription
            }
        }
    }
}

private struct MCPServerRow: View {
    let server: MCPServerConfig
    let state: MCPServerState?

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name)
                Text("\(server.transport.kindLabel) · \(server.transport.summary)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let count = state?.tools.count, count > 0 {
                Text("\(count) tools")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var color: Color {
        guard server.isEnabled else { return .gray }
        switch state?.phase {
        case .connected: return .green
        case .failed: return .red
        case .some(let phase) where phase.isBusy: return .orange
        default: return .gray
        }
    }
}

/// Status, tools, prompts, resources and logs of one MCP server.
private struct MCPServerDetail: View {
    let serverID: UUID
    @Environment(AppModel.self) private var app
    @State private var editing: MCPServerConfig?

    var body: some View {
        let server = app.mcpServers.first { $0.id == serverID }
        let state = app.mcpStates[serverID]
        List {
            if let server {
                Section {
                    LabeledContent("Status", value: state?.phase.label ?? "Not connected")
                    if let error = state?.error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                    LabeledContent("Transport", value: server.transport.kindLabel)
                    LabeledContent("URL", value: server.transport.summary)
                    if let name = state?.serverTitle ?? state?.serverName {
                        LabeledContent("Server", value: [name, state?.serverVersion].compactMap { $0 }.joined(separator: " "))
                    }
                    if let ms = state?.connectTimeMs {
                        LabeledContent("Connected In", value: MetricsFormatter.duration(ms: ms))
                    }
                    if let capabilities = state?.capabilities, !capabilities.isEmpty {
                        LabeledContent("Offers", value: capabilities.joined(separator: ", "))
                    }
                    Toggle("Enabled", isOn: Binding(get: { server.isEnabled }, set: { enabled in
                        var updated = server
                        updated.isEnabled = enabled
                        Task { await app.saveMCPServer(updated) }
                    }))
                }
                Section {
                    if state?.isConnected == true {
                        Button("Disconnect") { Task { await app.mcpHost.disconnect(serverID) } }
                    } else {
                        Button("Connect") { Task { await app.mcpHost.connect(serverID) } }
                            .disabled(!server.isEnabled)
                    }
                    Button("Edit…") { editing = server }
                }
                if let instructions = state?.instructions, !instructions.isEmpty {
                    Section("Instructions") {
                        Text(instructions).font(.footnote)
                    }
                }
                if let tools = state?.tools, !tools.isEmpty {
                    Section("Tools") {
                        ForEach(tools) { tool in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tool.title ?? tool.originalName).font(.body.weight(.medium))
                                if let description = tool.description {
                                    Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                                }
                            }
                        }
                    }
                }
                if let prompts = state?.prompts, !prompts.isEmpty {
                    Section("Prompts") {
                        ForEach(prompts) { prompt in
                            LabeledContent(prompt.displayName, value: prompt.arguments.isEmpty ? "" : "\(prompt.arguments.count) arguments")
                        }
                    }
                }
                if let resources = state?.resources, !resources.isEmpty {
                    Section("Resources") {
                        ForEach(resources) { resource in
                            VStack(alignment: .leading) {
                                Text(resource.displayName)
                                Text(resource.uri).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let logs = state?.logs, !logs.isEmpty {
                    Section("Log") {
                        ForEach(logs.suffix(100).reversed()) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.date, style: .time).font(.caption2).foregroundStyle(.secondary)
                                Text(entry.message)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(entry.level == .error ? .red : (entry.level == .warning ? .orange : .primary))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(server?.name ?? "MCP Server")
        .sheet(item: $editing) { server in
            NavigationStack { MCPServerEditor(server: server) }
        }
    }
}

/// Adds or edits an HTTP or SSE MCP server.
private struct MCPServerEditor: View {
    let server: MCPServerConfig
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var urlText = ""
    @State private var isSSE = false
    @State private var headers: [(name: String, value: String, secret: Bool)] = []
    @State private var newHeaderName = ""
    @State private var newHeaderValue = ""
    @State private var newHeaderSecret = true
    @State private var timeout: Double = 0

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("https://example.com/mcp", text: $urlText)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("Transport", selection: $isSSE) {
                    Text("Streamable HTTP").tag(false)
                    Text("SSE (legacy)").tag(true)
                }
            }
            Section {
                ForEach(headers.indices, id: \.self) { index in
                    LabeledContent(headers[index].name, value: headers[index].secret ? "••••••" : headers[index].value)
                        .swipeActions { Button("Delete", role: .destructive) { headers.remove(at: index) } }
                }
                TextField("Header (e.g. Authorization)", text: $newHeaderName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Value", text: $newHeaderValue)
                Toggle("Store in Keychain", isOn: $newHeaderSecret)
                Button("Add Header") {
                    headers.append((newHeaderName, newHeaderValue, newHeaderSecret))
                    newHeaderName = ""
                    newHeaderValue = ""
                }
                .disabled(newHeaderName.isEmpty)
            } header: {
                Text("Headers")
            } footer: {
                Text("Tokens and keys go in the Keychain on this device.")
            }
            Section {
                Stepper(timeout == 0 ? "Tool Timeout: Default" : "Tool Timeout: \(Int(timeout)) s", value: $timeout, in: 0...1800, step: 30)
            }
        }
        .navigationTitle(server.name.isEmpty ? "Add MCP Server" : server.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
                    .disabled(name.isEmpty || URL(string: urlText)?.host == nil)
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        name = server.name
        timeout = server.toolTimeoutSeconds ?? 0
        switch server.transport {
        case .http(let url, let values), .sse(let url, let values):
            urlText = server.name.isEmpty ? "" : url.absoluteString
            isSSE = { if case .sse = server.transport { return true } else { return false } }()
            headers = values.keys.sorted().map { key in
                let secret = server.secretKeys.contains(key)
                return (key, secret ? (app.secrets.secret(for: server.secretRef(for: key)) ?? "") : (values[key] ?? ""), secret)
            }
        case .stdio:
            break
        }
    }

    private func save() {
        guard let url = URL(string: urlText.trimmingCharacters(in: .whitespaces)) else { return }
        var updated = server
        updated.name = name.trimmingCharacters(in: .whitespaces)
        var plain: [String: String] = [:]
        var secrets: [String: String] = [:]
        var secretKeys = Set<String>()
        for header in headers {
            if header.secret {
                plain[header.name] = ""
                secrets[header.name] = header.value
                secretKeys.insert(header.name)
            } else {
                plain[header.name] = header.value
            }
        }
        for removed in server.secretKeys.subtracting(secretKeys) {
            try? app.secrets.setSecret(nil, for: server.secretRef(for: removed))
        }
        updated.secretKeys = []
        updated.transport = isSSE ? .sse(url: url, headers: plain) : .http(url: url, headers: plain)
        updated.toolTimeoutSeconds = timeout == 0 ? nil : timeout
        Task {
            await app.saveMCPServer(updated, secrets: secrets)
            Haptics.success()
            dismiss()
        }
    }
}
