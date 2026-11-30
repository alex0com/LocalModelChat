import GueeeCore
import SwiftUI

/// Built-in and custom model profiles: recommended settings per model family.
struct ProfilesView: View {
    @Environment(AppModel.self) private var app
    @State private var editing: ModelProfile?
    @State private var selection = Set<String>()
    @Environment(\.editMode) private var editMode

    var body: some View {
        List(selection: $selection) {
            if !app.profiles.custom.isEmpty {
                Section("Custom") {
                    ForEach(app.profiles.custom) { profile in
                        row(profile)
                    }
                }
            }
            Section {
                ForEach(app.profiles.visibleBuiltIn) { profile in
                    row(profile)
                }
            } header: {
                Text("Built In")
            } footer: {
                Text("Values come from each model's card. A custom profile with the same ID replaces the built-in one.")
            }
            if !app.profiles.hiddenBuiltIn.isEmpty {
                Section("Deleted Built-In Profiles") {
                    ForEach(app.profiles.hiddenBuiltIn) { profile in
                        HStack {
                            Text(profile.displayName)
                            Spacer()
                            Button("Restore") {
                                Task { await app.setHiddenBuiltInProfiles(app.profiles.hiddenBuiltInIDs.subtracting([profile.id])) }
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .navigationTitle("Model Profiles")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Profile", systemImage: "plus") {
                    editing = ModelProfile(id: "custom-\(Int(Date().timeIntervalSince1970))", displayName: "New Profile", match: [], reasoning: .auto)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
            }
            if editMode?.wrappedValue.isEditing == true, !selection.isEmpty {
                ToolbarItem(placement: .bottomBar) {
                    Button("Delete \(selection.count)", role: .destructive) {
                        Task { await delete(selection) }
                        selection = []
                    }
                }
            }
        }
        .sheet(item: $editing) { profile in
            NavigationStack {
                ProfileJSONEditor(profile: profile) { updated in
                    Task { await save(updated) }
                }
            }
        }
    }

    private func row(_ profile: ModelProfile) -> some View {
        NavigationLink {
            ProfileDetail(profile: profile) { editing = $0 }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.displayName)
                Text(profile.match.joined(separator: "  "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .tag(profile.id)
        .swipeActions {
            Button("Delete", role: .destructive) { Task { await delete([profile.id]) } }
        }
    }

    private func save(_ profile: ModelProfile) async {
        var custom = app.profiles.custom.filter { $0.id != profile.id }
        var updated = profile
        updated.isCustom = true
        custom.append(updated)
        await app.saveCustomProfiles(custom)
    }

    private func delete(_ ids: Set<String>) async {
        let customIDs = Set(app.profiles.custom.map(\.id))
        let removedCustom = ids.intersection(customIDs)
        if !removedCustom.isEmpty {
            await app.saveCustomProfiles(app.profiles.custom.filter { !removedCustom.contains($0.id) })
        }
        let builtIn = ids.subtracting(customIDs).filter { id in app.profiles.builtIn.contains { $0.id == id } }
        if !builtIn.isEmpty {
            await app.setHiddenBuiltInProfiles(app.profiles.hiddenBuiltInIDs.union(builtIn))
        }
    }
}

private struct ProfileDetail: View {
    let profile: ModelProfile
    let onEdit: (ModelProfile) -> Void

    var body: some View {
        List {
            Section {
                LabeledContent("ID", value: profile.id)
                LabeledContent("Matches", value: profile.match.joined(separator: ", "))
                LabeledContent("Vision", value: profile.vision.map { $0 ? "Yes" : "No" } ?? "Unknown")
                LabeledContent("Tools", value: profile.tools.map { $0 ? "Yes" : "No" } ?? "Unknown")
                LabeledContent("Keeps Thinking in Context", value: profile.keepReasoningInContext ? "Yes" : "No")
            }
            samplingSection("Thinking", profile.sampling.thinking)
            samplingSection("Not Thinking", profile.sampling.nonThinking)
            samplingSection("Standard", profile.sampling.standard)
            if let source = profile.source {
                Section("Source") {
                    Text(source).font(.footnote).textSelection(.enabled)
                }
            }
        }
        .navigationTitle(profile.displayName)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(profile.isCustom ? "Edit" : "Customize") { onEdit(profile) }
            }
        }
    }

    @ViewBuilder
    private func samplingSection(_ title: String, _ settings: SamplingSettings?) -> some View {
        if let settings, !settings.isEmpty {
            Section(title) {
                ForEach(SamplingKey.displayOrder.filter { settings[$0] != nil }) { key in
                    LabeledContent(key.label, value: settings[key]?.displayString ?? "")
                }
            }
        }
    }
}

/// Edits a profile as JSON (one entry of the bundled model-profiles.json).
private struct ProfileJSONEditor: View {
    let profile: ModelProfile
    let onSave: (ModelProfile) -> Void
    @State private var text = ""
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .font(.caption.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 360)
            } footer: {
                if let error { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle(profile.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    do {
                        let decoded = try JSONDecoder().decode(ModelProfile.self, from: Data(text.utf8))
                        onSave(decoded)
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
        }
        .onAppear {
            guard text.isEmpty else { return }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(profile), let string = String(data: data, encoding: .utf8) {
                text = string
            }
        }
    }
}
