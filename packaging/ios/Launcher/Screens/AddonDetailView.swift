import SwiftUI
import UniformTypeIdentifiers

struct AddonDetailView: View {
    @EnvironmentObject private var store: AddonStore
    @Environment(\.openURL) private var openURL
    let hit: ModrinthHit
    let kind: AddonKind

    @State private var project: AddonProject?
    @State private var loadError: String?

    private var pageURL: URL { URL(string: "https://modrinth.com/\(kind.pagePath)/\(hit.slug)")! }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 16) {
                    AddonIcon(url: hit.icon, size: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hit.title).font(.title2.bold())
                        Text("by \(hit.author)").font(.subheadline).foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 24) {
                    stat(hit.downloads.compact, "Downloads")
                    if let project {
                        stat(project.followers.compact, "Followers")
                        stat(project.updated.formatted(.relative(presentation: .named)), "Updated")
                    }
                }

                action

                if let error = store.errors[hit.id] {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.red)
                }

                Text(hit.description).font(.body)

                if let project {
                    Text(Self.markdown(project.body))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else if let loadError {
                    Text(loadError).font(.footnote).foregroundStyle(.secondary)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(20)
        }
        .navigationTitle(hit.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: pageURL)
            }
        }
        .task {
            do { project = try await store.project(hit.id) }
            catch { loadError = error.localizedDescription }
        }
    }

    @ViewBuilder
    private var action: some View {
        if store.isInstalled(hit.id) {
            Label("Installed", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50)
                .launcherGlassInteractive()
        } else if let p = store.progress[hit.id] {
            HStack(spacing: 12) {
                ProgressView(value: p).tint(.ember)
                Button("Cancel") { store.cancel(hit.id) }
                    .launcherSecondaryButton()
            }
            .frame(minHeight: 50)
        } else {
            Button(action: { store.install(hit) }) {
                Label("Get \(kind == .mod ? "Mod" : String(kind.title.dropLast(1)))", systemImage: "arrow.down")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .launcherPrimaryButton()
            .controlSize(.large)
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Modrinth bodies are Markdown with some HTML; show the Markdown, drop
    /// HTML tags and image lines, and cap the length.
    private static func markdown(_ body: String) -> AttributedString {
        let cleaned = body
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("![") }
            .joined(separator: "\n")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let capped = String(cleaned.prefix(4000))
        return (try? AttributedString(markdown: capped,
                                      options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(capped)
    }
}

struct InstalledAddonsView: View {
    @EnvironmentObject private var store: AddonStore
    @EnvironmentObject private var contentMods: HorizonContentModStore
    @State private var showFileImporter = false
    @State private var showImportSheet = false
    @State private var stagedFile: URL?
    @State private var importError: String?

    var body: some View {
        List {
            if !contentMods.mods.isEmpty {
                Section {
                    ForEach(contentMods.mods) { mod in
                        Toggle(isOn: Binding(
                            get: { contentMods.mods.first(where: { $0.id == mod.id })?.enabled ?? false },
                            set: { contentMods.setEnabled($0, for: mod.id) }
                        )) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(mod.title).font(.headline)
                                Text(mod.id).font(.caption).foregroundStyle(.secondary).monospaced()
                                Text(mod.filename).font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) { contentMods.remove(mod) } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text("Horizon Content Mods")
                } footer: {
                    Text("These .hmod mods are copied into Horizon's content-mod folder. Changes are applied the next time the game starts.")
                }
            }

            ForEach(AddonKind.allCases) { kind in
                let items = store.installed.filter { $0.kind == kind }
                if !items.isEmpty {
                    Section(kind.title) {
                        ForEach(items) { addon in
                            HStack(spacing: 12) {
                                AddonIcon(url: addon.iconURL.flatMap(URL.init(string:)), size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(addon.title).font(.headline)
                                    Text(addon.versionNumber).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                            .swipeActions {
                                Button(role: .destructive) { store.remove(addon) } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if store.installed.isEmpty && contentMods.mods.isEmpty {
                ContentUnavailable("No add-ons yet", symbol: "tray",
                                   message: "Import a Horizon .hmod file or get resource packs, shaders and data packs.")
            }
        }
        .navigationTitle("Installed")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showFileImporter = true } label: {
                    Label("Import .hmod", systemImage: "square.and.arrow.down")
                }
            }
        }
        .fileImporter(isPresented: $showFileImporter,
                      allowedContentTypes: [UTType(filenameExtension: "hmod") ?? .data],
                      allowsMultipleSelection: false) { result in
            do {
                guard let url = try result.get().first else { return }
                stagedFile = try contentMods.stageImport(from: url)
                showImportSheet = true
            } catch {
                importError = error.localizedDescription
            }
        }
        .sheet(isPresented: $showImportSheet, onDismiss: {
            if let stagedFile { contentMods.discardStagedFile(stagedFile) }
            stagedFile = nil
        }) {
            if let stagedFile {
                ImportHorizonModSheet(stagedFile: stagedFile)
                    .environmentObject(contentMods)
            }
        }
        .alert("Couldn't import mod", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("OK", role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "Unknown error")
        }
    }
}

private struct ImportHorizonModSheet: View {
    @EnvironmentObject private var store: HorizonContentModStore
    @Environment(\.dismiss) private var dismiss
    let stagedFile: URL
    @State private var modID = ""
    @State private var title = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Mod details") {
                    TextField("Mod ID from horizon-mod.toml", text: $modID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Display name", text: $title)
                }
                Section {
                    Text("The ID must match the mod's id in horizon-mod.toml. Only Horizon .hmod content mods are supported here; Java .jar mods cannot run as Horizon content mods.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Import Horizon Mod")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        do {
                            try store.importStagedFile(stagedFile, id: modID, title: title)
                            dismiss()
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                    .disabled(modID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
