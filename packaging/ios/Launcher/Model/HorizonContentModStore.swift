import Foundation
import Combine

/// A Horizon content mod is a .hmod WebAssembly package, not a Java .jar add-on.
struct HorizonContentMod: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let filename: String
    var enabled: Bool
}

@MainActor
final class HorizonContentModStore: ObservableObject {
    @Published private(set) var mods: [HorizonContentMod] = []

    private let fileManager = FileManager.default
    private var modsFolder: URL { GameFolder.documents.appendingPathComponent("horizon-mods", isDirectory: true) }
    private var indexURL: URL { GameFolder.documents.appendingPathComponent(".horizon-mods.json") }
    private var configURL: URL { GameFolder.documents.appendingPathComponent("horizon-mods.txt") }

    init() { reload() }

    func reload() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([HorizonContentMod].self, from: data) else {
            mods = []
            return
        }
        mods = decoded.filter {
            fileManager.fileExists(atPath: modsFolder.appendingPathComponent($0.filename).path)
        }
    }

    /// Copies the selected Files-app URL into app-owned staging before the security scope ends.
    func stageImport(from source: URL) throws -> URL {
        guard source.pathExtension.lowercased() == "hmod" else {
            throw ModrinthError(message: "Choose a .hmod Horizon content-mod file.")
        }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        try fileManager.createDirectory(at: GameFolder.documents, withIntermediateDirectories: true)
        let staged = GameFolder.documents.appendingPathComponent(".horizon-mod-import-\(UUID().uuidString).hmod")
        try fileManager.copyItem(at: source, to: staged)
        let handle = try FileHandle(forReadingFrom: staged)
        let signature = try handle.read(upToCount: 4) ?? Data()
        try handle.close()
        guard signature.starts(with: Data([0x50, 0x4b])) else {
            try? fileManager.removeItem(at: staged)
            throw ModrinthError(message: "This file is not a ZIP-based .hmod archive.")
        }
        return staged
    }

    func discardStagedFile(_ url: URL) {
        try? fileManager.removeItem(at: url)
    }

    func importStagedFile(_ staged: URL, id rawID: String, title rawTitle: String) throws {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.range(of: "^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$", options: .regularExpression) != nil else {
            throw ModrinthError(message: "Enter the exact mod ID from horizon-mod.toml (letters, numbers, dots, underscores and hyphens only).")
        }
        guard !title.isEmpty else { throw ModrinthError(message: "Enter a display name.") }
        guard !mods.contains(where: { $0.id == id }) else {
            throw ModrinthError(message: "A Horizon mod with this ID is already imported.")
        }
        try fileManager.createDirectory(at: modsFolder, withIntermediateDirectories: true)
        let filename = "\(id).hmod"
        let destination = modsFolder.appendingPathComponent(filename)
        guard !fileManager.fileExists(atPath: destination.path) else {
            throw ModrinthError(message: "A file named \(filename) already exists in horizon-mods.")
        }
        try fileManager.moveItem(at: staged, to: destination)
        mods.append(HorizonContentMod(id: id, title: title, filename: filename, enabled: false))
        saveIndex()
        try sync()
    }

    func setEnabled(_ enabled: Bool, for id: String) {
        guard let index = mods.firstIndex(where: { $0.id == id }) else { return }
        mods[index].enabled = enabled
        saveIndex()
        try? sync()
    }

    func remove(_ mod: HorizonContentMod) {
        try? fileManager.removeItem(at: modsFolder.appendingPathComponent(mod.filename))
        mods.removeAll { $0.id == mod.id }
        saveIndex()
        try? sync()
    }

    /// Horizon reads one mod.<id>:true|false line per installed content mod.
    /// Called synchronously immediately before the launch bridge command.
    func sync() throws {
        try fileManager.createDirectory(at: modsFolder, withIntermediateDirectories: true)
        let lines = mods.sorted { $0.id < $1.id }.map {
            "mod.\($0.id):\($0.enabled ? "true" : "false")"
        }
        let contents = lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
        try Data(contents.utf8).write(to: configURL, options: .atomic)
    }

    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(mods) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}
