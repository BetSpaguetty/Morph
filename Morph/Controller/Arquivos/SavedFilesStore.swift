import Foundation
import Observation

nonisolated struct SavedMorphFile: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var savedAt: Date
}

@MainActor
@Observable
final class SavedFilesStore {
    private(set) var files: [SavedMorphFile] = []

    @ObservationIgnored private let fileManager = FileManager.default
    @ObservationIgnored private let folderName = "MorphFiles"
    @ObservationIgnored private let indexName = "index.json"
    @ObservationIgnored private var reloadGeneration: Int = 0

    init() {
        reload()
    }

    @discardableResult
    func save(_ text: String, updating id: UUID? = nil) throws -> SavedMorphFile {
        try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true, attributes: nil)

        var file: SavedMorphFile
        if let id, let existingIndex = files.firstIndex(where: { $0.id == id }) {
            file = files[existingIndex]
            file.savedAt = .now
            try text.write(to: fileURL(named: file.name), atomically: true, encoding: .utf8)
            files[existingIndex] = file
        } else {
            file = SavedMorphFile(id: UUID(), name: nextFileName(), savedAt: .now)
            try text.write(to: fileURL(named: file.name), atomically: true, encoding: .utf8)
            files.append(file)
        }

        files.sort { $0.savedAt > $1.savedAt }
        reloadGeneration &+= 1
        try persistIndex()
        return file
    }

    func content(for id: UUID) throws -> String {
        guard let file = files.first(where: { $0.id == id }) else {
            throw SavedFilesError.fileNotFound
        }
        return try String(contentsOf: fileURL(named: file.name), encoding: .utf8)
    }

    /// Executa a leitura e varredura de disco fora da Main Thread para não travar transições para a tela de Arquivos.
    func reload() {
        reloadGeneration &+= 1
        let gen = reloadGeneration
        let folder = folderURL
        let index = indexURL
        let documents = documentsURL

        Task.detached(priority: .userInitiated) { [weak self] in
            let loaded = Self.scanSavedFilesOnDisk(folderURL: folder, indexURL: index, documentsURL: documents)
            await MainActor.run { [weak self] in
                guard let self, self.reloadGeneration == gen else { return }
                if self.files != loaded {
                    self.files = loaded
                }
            }
        }
    }

    private var documentsURL: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var folderURL: URL {
        documentsURL.appendingPathComponent(folderName, isDirectory: true)
    }

    private var indexURL: URL {
        folderURL.appendingPathComponent(indexName)
    }

    private func fileURL(named name: String) -> URL {
        let managedURL = folderURL.appendingPathComponent(name)
        let rootURL = documentsURL.appendingPathComponent(name)
        if fileManager.fileExists(atPath: managedURL.path) || !fileManager.fileExists(atPath: rootURL.path) {
            return managedURL
        }
        return rootURL
    }

    private func nextFileName() -> String {
        var number = 1
        while files.contains(where: { $0.name == "morph\(number).txt" }) {
            number += 1
        }
        return "morph\(number).txt"
    }

    private func persistIndex() throws {
        try Self.writeIndex(files, folderURL: folderURL, indexURL: indexURL)
    }

    private nonisolated static func scanSavedFilesOnDisk(
        folderURL: URL,
        indexURL: URL,
        documentsURL: URL
    ) -> [SavedMorphFile] {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let decoded: [SavedMorphFile]
        if let data = try? Data(contentsOf: indexURL),
           let savedFiles = try? decoder.decode([SavedMorphFile].self, from: data) {
            decoded = savedFiles
        } else {
            decoded = []
        }

        let urls = [folderURL, documentsURL].flatMap { directory in
            (try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )) ?? []
        }
        let knownByName = Dictionary(decoded.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let result = Dictionary(
            urls.filter { $0.pathExtension.lowercased() == "txt" }.map { ($0.lastPathComponent, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        .values
        .compactMap { url -> SavedMorphFile? in
            if let known = knownByName[url.lastPathComponent] {
                return known
            }
            guard let modifiedAt = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else {
                return nil
            }
            return SavedMorphFile(id: UUID(), name: url.lastPathComponent, savedAt: modifiedAt)
        }
        .sorted { $0.savedAt > $1.savedAt }

        if Set(result.map(\.name)) != Set(decoded.map(\.name)) {
            try? writeIndex(result, folderURL: folderURL, indexURL: indexURL)
        }
        return result
    }

    private nonisolated static func writeIndex(_ files: [SavedMorphFile], folderURL: URL, indexURL: URL) throws {
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true, attributes: nil)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(files)
        try data.write(to: indexURL, options: .atomic)
    }
}

private enum SavedFilesError: LocalizedError {
    case fileNotFound

    var errorDescription: String? {
        "Este arquivo não está mais disponível."
    }
}
