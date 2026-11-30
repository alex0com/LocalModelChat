import GueeeCore
import GueeeMCP
import SwiftUI

// MARK: - Requests from MCP servers

/// Shows the current request from an MCP server: a form, a link to open, or sampling approval.
struct InteractionSheet: View {
    let request: InteractionCenter.Request
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationStack {
            switch request {
            case .form(_, let serverName, let message, let form):
                ElicitationView(serverName: serverName, message: message, form: form) { app.interactions.finish($0) }
            case .link(_, let serverName, let message, let url):
                Form {
                    Section {
                        Text(message)
                        Text(url.absoluteString).font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    } header: {
                        Label("\(serverName) wants you to open a link", systemImage: "link")
                    }
                    Section {
                        Button("Open Link") { app.interactions.finish(.accept([:])) }
                        Button("Decline", role: .destructive) { app.interactions.finish(.decline) }
                    }
                }
                .navigationTitle("Open Link?")
                .navigationBarTitleDisplayMode(.inline)
            case .sampling(_, let serverName, let modelName, let preview, let maxTokens):
                Form {
                    Section {
                        Text("\(serverName) asks \(modelName) to write a reply (up to \(maxTokens) tokens).")
                        if !preview.isEmpty {
                            Text(preview).font(.footnote).foregroundStyle(.secondary)
                        }
                    } header: {
                        Label("Use the Model?", systemImage: "sparkles")
                    }
                    Section {
                        Button("Allow") { app.interactions.finish(.accept([:])) }
                        Button("Deny", role: .destructive) { app.interactions.finish(.decline) }
                    }
                }
                .navigationTitle("Model Request")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ElicitationView: View {
    let serverName: String
    let message: String
    @Bindable var form: ElicitationForm
    let respond: (MCPElicitationResponse) -> Void

    var body: some View {
        Form {
            Section {
                Text(message).textSelection(.enabled)
            } header: {
                Label("\(serverName) asks", systemImage: "puzzlepiece.extension")
            } footer: {
                Text("Only share what you're comfortable sending to this server.")
            }
            if !form.fields.isEmpty {
                Section {
                    ForEach(form.fields) { field in
                        ElicitationFieldView(field: field, form: form)
                    }
                } footer: {
                    if form.fields.contains(where: \.isRequired) { Text("* Required") }
                }
            }
            Section {
                Button("Decline", role: .destructive) { respond(.decline) }
            }
        }
        .navigationTitle("Information Needed")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { respond(.cancel) } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Send") {
                    if let content = form.validatedContent() { respond(.accept(content)) }
                }
            }
        }
    }
}

private struct ElicitationFieldView: View {
    let field: ElicitationField
    @Bindable var form: ElicitationForm

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            control
            if let description = field.description, !description.isEmpty {
                Text(description).font(.caption).foregroundStyle(.secondary)
            }
            if let error = form.error(for: field) {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private var label: String { field.title + (field.isRequired ? " *" : "") }

    @ViewBuilder
    private var control: some View {
        switch field.kind {
        case .boolean:
            Toggle(label, isOn: Binding(get: { form.flags[field.id] ?? false }, set: { form.flags[field.id] = $0 }))
        case .choice(let options):
            Picker(label, selection: textBinding) {
                if !field.isRequired || textBinding.wrappedValue.isEmpty { Text("—").tag("") }
                ForEach(options, id: \.value) { option in Text(option.title).tag(option.value) }
            }
        case .multiChoice(let options, _, _):
            VStack(alignment: .leading, spacing: 6) {
                Text(label)
                ForEach(options, id: \.value) { option in
                    Toggle(option.title, isOn: Binding(
                        get: { form.selections[field.id]?.contains(option.value) ?? false },
                        set: { on in
                            var set = form.selections[field.id] ?? []
                            if on { set.insert(option.value) } else { set.remove(option.value) }
                            form.selections[field.id] = set
                        }
                    ))
                }
            }
        case .number:
            TextField(label, text: textBinding)
                .keyboardType(.decimalPad)
        case .text(let format, _, _):
            switch format {
            case "date":
                DatePicker(label, selection: dateBinding, displayedComponents: .date)
            case "date-time":
                DatePicker(label, selection: dateBinding)
            case "email":
                TextField(label, text: textBinding).keyboardType(.emailAddress).textInputAutocapitalization(.never)
            case "uri", "url":
                TextField(label, text: textBinding).keyboardType(.URL).textInputAutocapitalization(.never)
            default:
                TextField(label, text: textBinding, axis: .vertical).lineLimit(1...6)
            }
        }
    }

    private var textBinding: Binding<String> {
        Binding(get: { form.text[field.id] ?? "" }, set: { form.text[field.id] = $0 })
    }

    private var dateBinding: Binding<Date> {
        Binding(get: { form.dates[field.id] ?? Date() }, set: { form.dates[field.id] = $0 })
    }
}

// MARK: - Prompts and resources for the composer

/// MCP prompts from the servers turned on for this chat; arguments fill a small form.
struct MCPPromptPicker: View {
    let workspace: WorkspaceModel
    let controller: ChatController
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var prompts: [MCPPromptInfo] = []
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    ProgressView()
                } else if prompts.isEmpty {
                    ContentUnavailableView("No Prompts", systemImage: "text.bubble", description: Text("The MCP servers turned on for this chat don't offer prompts."))
                }
                ForEach(prompts) { prompt in
                    NavigationLink {
                        PromptArgumentsForm(prompt: prompt) { arguments in
                            await use(prompt, arguments: arguments)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(prompt.displayName)
                            if let description = prompt.description {
                                Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Text(prompt.serverName).font(.caption2).foregroundStyle(.tint)
                        }
                    }
                }
            }
            .navigationTitle("MCP Prompts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task {
                let ids = workspace.toolSelection(for: controller.conversation).mcpServerIDs
                await app.mcpHost.ensureConnected(ids)
                prompts = await app.mcpHost.prompts(serverIDs: ids)
                isLoading = false
            }
        }
    }

    private func use(_ prompt: MCPPromptInfo, arguments: [String: String]) async {
        do {
            let attachments = try await app.mcpHost.getPrompt(prompt, arguments: arguments)
            controller.draft.attachments.append(contentsOf: attachments)
            dismiss()
        } catch {
            app.showError(error.localizedDescription)
        }
    }
}

private struct PromptArgumentsForm: View {
    let prompt: MCPPromptInfo
    let onUse: ([String: String]) async -> Void
    @State private var values: [String: String] = [:]
    @State private var isWorking = false

    var body: some View {
        Form {
            if let description = prompt.description {
                Section { Text(description).font(.callout) }
            }
            if !prompt.arguments.isEmpty {
                Section("Arguments") {
                    ForEach(prompt.arguments, id: \.name) { argument in
                        VStack(alignment: .leading, spacing: 2) {
                            TextField((argument.title ?? argument.name) + (argument.required ? " *" : ""), text: Binding(
                                get: { values[argument.name] ?? "" },
                                set: { values[argument.name] = $0 }
                            ), axis: .vertical)
                            if let description = argument.description {
                                Text(description).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(prompt.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Attach") {
                    isWorking = true
                    Task {
                        await onUse(values)
                        isWorking = false
                    }
                }
                .disabled(isWorking || prompt.arguments.contains { $0.required && (values[$0.name] ?? "").isEmpty })
            }
        }
    }
}

/// MCP resources (and resource templates) to attach.
struct MCPResourcePicker: View {
    let workspace: WorkspaceModel
    let controller: ChatController
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var resources: [MCPResourceInfo] = []
    @State private var templates: [MCPResourceTemplateInfo] = []
    @State private var isLoading = true
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if isLoading { ProgressView() }
                if !filteredResources.isEmpty {
                    Section("Resources") {
                        ForEach(filteredResources) { resource in
                            Button {
                                Task { await attach(serverID: resource.serverID, uri: resource.uri, name: resource.displayName) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(resource.displayName).foregroundStyle(.primary)
                                    Text(resource.uri).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                }
                if !templates.isEmpty {
                    Section("Templates") {
                        ForEach(templates) { template in
                            NavigationLink {
                                ResourceTemplateForm(template: template) { uri in
                                    await attach(serverID: template.serverID, uri: uri, name: template.name)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(template.title ?? template.name)
                                    Text(template.uriTemplate).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                }
                if !isLoading, resources.isEmpty, templates.isEmpty {
                    ContentUnavailableView("No Resources", systemImage: "shippingbox", description: Text("The MCP servers turned on for this chat don't offer resources."))
                }
            }
            .searchable(text: $query)
            .navigationTitle("MCP Resources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task {
                let ids = workspace.toolSelection(for: controller.conversation).mcpServerIDs
                await app.mcpHost.ensureConnected(ids)
                resources = await app.mcpHost.resources(serverIDs: ids)
                templates = await app.mcpHost.resourceTemplates(serverIDs: ids)
                isLoading = false
            }
        }
    }

    private var filteredResources: [MCPResourceInfo] {
        guard !query.isEmpty else { return resources }
        return resources.filter { $0.displayName.localizedCaseInsensitiveContains(query) || $0.uri.localizedCaseInsensitiveContains(query) }
    }

    private func attach(serverID: UUID, uri: String, name: String) async {
        do {
            let attachment = try await app.mcpHost.readResource(serverID: serverID, uri: uri, name: name)
            controller.draft.attachments.append(attachment)
            Haptics.success()
            dismiss()
        } catch {
            app.showError(error.localizedDescription)
        }
    }
}

private struct ResourceTemplateForm: View {
    let template: MCPResourceTemplateInfo
    let onAttach: (String) async -> Void
    @State private var values: [String: String] = [:]

    var body: some View {
        Form {
            Section {
                ForEach(template.variables, id: \.self) { name in
                    TextField(name, text: Binding(get: { values[name] ?? "" }, set: { values[name] = $0 }))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } footer: {
                Text(template.expand(values)).font(.caption.monospaced())
            }
        }
        .navigationTitle(template.title ?? template.name)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Attach") { Task { await onAttach(template.expand(values)) } }
            }
        }
    }
}
