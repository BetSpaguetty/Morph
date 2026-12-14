import Foundation
import CoreGraphics
import Observation

nonisolated struct SavedMorphFile: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var savedAt: Date
    var title: String?
    var hasCustomTitle: Bool

    init(
        id: UUID,
        name: String,
        savedAt: Date,
        title: String? = nil,
        hasCustomTitle: Bool = false
    ) {
        self.id = id
        self.name = name
        self.savedAt = savedAt
        self.title = title
        self.hasCustomTitle = hasCustomTitle
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        savedAt = try container.decode(Date.self, forKey: .savedAt)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        hasCustomTitle = try container.decodeIfPresent(Bool.self, forKey: .hasCustomTitle) ?? false
    }

    var displayTitle: String {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? name : trimmed
    }
}

nonisolated struct SavedEffectSlot: Codable, Equatable, Sendable {
    let effectID: String
    let score: Int
}

nonisolated struct SavedTypography: Codable, Equatable, Sendable {
    let familyName: String
    let fontSize: CGFloat
    let dominioScore: Int
    let extraStrokeWidth: CGFloat
    let whisperOpacityMultiplier: Double
    let isDecorativeSingleWeight: Bool
}

nonisolated struct SavedWordPlan: Codable, Equatable, Sendable {
    let wordIndex: Int
    let word: String
    let scores: [String: Int]
    let typography: SavedTypography
    let staticStructure: SavedEffectSlot?
    let surface: SavedEffectSlot?
    let entrance: SavedEffectSlot?
    let continuous: SavedEffectSlot?
    let overlay: SavedEffectSlot?
    let speedMultiplier: Double
    let isEcoMode: Bool
}

nonisolated struct SavedInterpretationState: Codable, Equatable, Sendable {
    let interpretedText: String
    let phraseSeed: Int
    let modo: ModoChamadas
    let estrutura: EstruturaResposta
    let comEvidencia: Bool
    let deterministico: Bool
    let provedor: Provedor
    let modelo: String
    let filtros: Filtros
    let lote: [Execucao]
    let frozenPlans: [SavedWordPlan]
}

nonisolated struct SavedMorphDocument: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let text: String
    let interpretation: SavedInterpretationState?
    var title: String?
    var hasCustomTitle: Bool?

    init(
        schemaVersion: Int = Self.currentSchemaVersion,
        text: String,
        interpretation: SavedInterpretationState? = nil,
        title: String? = nil,
        hasCustomTitle: Bool? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.text = text
        self.interpretation = interpretation
        self.title = title
        self.hasCustomTitle = hasCustomTitle
    }
}

@MainActor
extension SavedWordPlan {
    private static let parameterByCatalogoID: [String: MorphParameter] = Dictionary(
        uniqueKeysWithValues: MorphParameter.allCases.map { ($0.catalogoId, $0) }
    )

    init(plan: WordAnimationPlan) {
        var nonZeroScores: [String: Int] = [:]
        for (param, score) in plan.scores.activeParameters {
            nonZeroScores[param.catalogoId] = score
        }

        self.init(
            wordIndex: plan.wordIndex,
            word: plan.word,
            scores: nonZeroScores,
            typography: SavedTypography(
                familyName: plan.typography.familyName,
                fontSize: plan.typography.fontSize,
                dominioScore: plan.scores[.dominio],
                extraStrokeWidth: plan.typography.extraStrokeWidth,
                whisperOpacityMultiplier: plan.typography.whisperOpacityMultiplier,
                isDecorativeSingleWeight: plan.typography.isDecorativeSingleWeight
            ),
            staticStructure: plan.staticStructure.map { SavedEffectSlot(effectID: $0.effectID.rawValue, score: $0.score) },
            surface: plan.surface.map { SavedEffectSlot(effectID: $0.effectID.rawValue, score: $0.score) },
            entrance: plan.entrance.map { SavedEffectSlot(effectID: $0.effectID.rawValue, score: $0.score) },
            continuous: plan.continuous.map { SavedEffectSlot(effectID: $0.effectID.rawValue, score: $0.score) },
            overlay: plan.overlay.map { SavedEffectSlot(effectID: $0.effectID.rawValue, score: $0.score) },
            speedMultiplier: plan.speedMultiplier,
            isEcoMode: plan.isEcoMode
        )
    }

    func toWordAnimationPlan() -> WordAnimationPlan {
        var restoredScores = ParameterScores()
        for (key, value) in scores {
            if let param = Self.parameterByCatalogoID[key] {
                restoredScores[param] = value
            }
        }

        let safeFontSize = typography.fontSize.isFinite && typography.fontSize > 0 ? typography.fontSize : 34.0
        let safeStroke = typography.extraStrokeWidth.isFinite && typography.extraStrokeWidth >= 0 ? typography.extraStrokeWidth : 0.0
        let safeOpacity = typography.whisperOpacityMultiplier.isFinite
            ? min(1.0, max(0.0, typography.whisperOpacityMultiplier))
            : 1.0
        let safeSpeed = speedMultiplier.isFinite && speedMultiplier > 0 ? speedMultiplier : 1.0

        let restoredTypography = FontRegistrationManager.shared.rebuildTypography(
            familyName: typography.familyName,
            fontSize: safeFontSize,
            dominioScore: typography.dominioScore,
            extraStrokeWidth: safeStroke,
            whisperOpacityMultiplier: safeOpacity,
            isDecorativeSingleWeight: typography.isDecorativeSingleWeight
        )

        func restoreSlot(_ saved: SavedEffectSlot?) -> ResolvedEffectSlot? {
            guard let saved,
                  let id = MorphEffectID(rawValue: saved.effectID),
                  let spec = MorphEffectCatalog.byID[id] else {
                return nil
            }
            return ResolvedEffectSlot(spec: spec, score: saved.score)
        }

        return WordAnimationPlan(
            wordIndex: wordIndex,
            word: word,
            scores: restoredScores,
            typography: restoredTypography,
            staticStructure: restoreSlot(staticStructure),
            surface: restoreSlot(surface),
            entrance: restoreSlot(entrance),
            continuous: restoreSlot(continuous),
            overlay: restoreSlot(overlay),
            speedMultiplier: safeSpeed,
            isEcoMode: isEcoMode
        )
    }
}

@MainActor
@Observable
final class SavedFilesStore {
    private(set) var files: [SavedMorphFile] = []

    @ObservationIgnored private let fileManager = FileManager.default
    @ObservationIgnored private let customDocumentsURL: URL?
    @ObservationIgnored private let folderName = "MorphFiles"
    @ObservationIgnored private let indexName = "index.json"
    @ObservationIgnored private var reloadGeneration: Int = 0

    private nonisolated static let documentExtension = "morph"
    private nonisolated static let supportedExtensions: Set<String> = ["morph", "txt"]

    init(baseDirectoryURL: URL? = nil, autoReload: Bool = true) {
        self.customDocumentsURL = baseDirectoryURL
        if autoReload {
            reload()
        }
    }

    @discardableResult
    func save(_ document: SavedMorphDocument, updating id: UUID? = nil) throws -> SavedMorphFile {
        try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true, attributes: nil)

        var updatedFiles = files
        let file: SavedMorphFile
        let targetURL: URL
        let oldURLToRemove: URL?
        var documentToPersist = document

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        if let id, let existingIndex = updatedFiles.firstIndex(where: { $0.id == id }) {
            let existing = updatedFiles[existingIndex]
            let oldURL = fileURL(named: existing.name)
            let targetName = existing.name.lowercased().hasSuffix(".\(Self.documentExtension)")
                ? existing.name
                : upgradedMorphName(from: existing.name, excluding: existing.id)
            targetURL = folderURL.appendingPathComponent(targetName)

            let resolvedTitle = existing.hasCustomTitle
                ? existing.displayTitle
                : (Self.autoTitle(from: document.text) ?? existing.title)
            documentToPersist.title = resolvedTitle
            documentToPersist.hasCustomTitle = existing.hasCustomTitle
            let data = try encoder.encode(documentToPersist)
            try data.write(to: targetURL, options: .atomic)

            file = SavedMorphFile(
                id: existing.id,
                name: targetName,
                savedAt: .now,
                title: resolvedTitle,
                hasCustomTitle: existing.hasCustomTitle
            )
            updatedFiles[existingIndex] = file
            oldURLToRemove = oldURL.standardizedFileURL != targetURL.standardizedFileURL ? oldURL : nil
        } else {
            let newName = nextFileName()
            targetURL = folderURL.appendingPathComponent(newName)

            let resolvedTitle = Self.autoTitle(from: document.text)
            documentToPersist.title = resolvedTitle
            documentToPersist.hasCustomTitle = false
            let data = try encoder.encode(documentToPersist)
            try data.write(to: targetURL, options: .atomic)

            file = SavedMorphFile(
                id: UUID(),
                name: newName,
                savedAt: .now,
                title: resolvedTitle,
                hasCustomTitle: false
            )
            updatedFiles.append(file)
            oldURLToRemove = nil
        }

        updatedFiles.sort { $0.savedAt > $1.savedAt }
        try Self.writeIndex(updatedFiles, folderURL: folderURL, indexURL: indexURL)

        files = updatedFiles
        reloadGeneration &+= 1

        if let oldURLToRemove {
            try? fileManager.removeItem(at: oldURLToRemove)
        }
        return file
    }

    @discardableResult
    func rename(id: UUID, to newTitle: String) throws -> SavedMorphFile {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SavedFilesError.emptyTitle
        }
        guard let index = files.firstIndex(where: { $0.id == id }) else {
            throw SavedFilesError.fileNotFound
        }

        var file = files[index]
        file.title = trimmed
        file.hasCustomTitle = true

        // Espelha o título no arquivo .morph para sobreviver à reconstrução do index.json.
        let url = fileURL(named: file.name)
        if url.pathExtension.lowercased() == Self.documentExtension,
           let rawData = try? Data(contentsOf: url) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if var doc = try? decoder.decode(SavedMorphDocument.self, from: rawData) {
                doc.title = trimmed
                doc.hasCustomTitle = true
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                let encoded = try encoder.encode(doc)
                try encoded.write(to: url, options: .atomic)
            }
        }

        var updatedFiles = files
        updatedFiles[index] = file
        try Self.writeIndex(updatedFiles, folderURL: folderURL, indexURL: indexURL)

        files = updatedFiles
        reloadGeneration &+= 1
        return file
    }

    func delete(id: UUID) throws {
        guard let index = files.firstIndex(where: { $0.id == id }) else {
            throw SavedFilesError.fileNotFound
        }

        let file = files[index]
        let candidates = [
            folderURL.appendingPathComponent(file.name),
            documentsURL.appendingPathComponent(file.name)
        ]
        for url in candidates where fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }

        var updatedFiles = files
        updatedFiles.remove(at: index)
        try Self.writeIndex(updatedFiles, folderURL: folderURL, indexURL: indexURL)

        files = updatedFiles
        reloadGeneration &+= 1
    }

    func document(for id: UUID) throws -> SavedMorphDocument {
        guard let file = files.first(where: { $0.id == id }) else {
            throw SavedFilesError.fileNotFound
        }
        let url = fileURL(named: file.name)
        if url.pathExtension.lowercased() == "txt" {
            let text = try String(contentsOf: url, encoding: .utf8)
            return SavedMorphDocument(text: text, interpretation: nil)
        }

        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(SavedMorphDocument.self, from: data)
        } catch {
            throw SavedFilesError.corruptedDocument
        }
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
        customDocumentsURL ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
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
        let usedStems = Set(
            files.map { URL(fileURLWithPath: $0.name).deletingPathExtension().lastPathComponent.lowercased() }
        )
        var number = 1
        while usedStems.contains("morph\(number)") {
            number += 1
        }
        return "morph\(number).\(Self.documentExtension)"
    }

    private func upgradedMorphName(from legacyName: String, excluding id: UUID) -> String {
        let stem = URL(fileURLWithPath: legacyName).deletingPathExtension().lastPathComponent
        let candidate = "\(stem).\(Self.documentExtension)"
        let collides = files.contains { $0.id != id && $0.name.lowercased() == candidate.lowercased() }
        return collides ? nextFileName() : candidate
    }

    nonisolated static func autoTitle(from text: String, maxWords: Int = 5, maxCharacters: Int = 34) -> String? {
        guard let firstLine = text
            .components(separatedBy: .newlines)
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty }) else {
            return nil
        }

        let words = firstLine.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return nil }

        var chosen: [String] = []
        var totalLength = 0
        var truncated = false

        for word in words {
            if chosen.count >= maxWords {
                truncated = true
                break
            }
            let addition = chosen.isEmpty ? word.count : word.count + 1
            if totalLength + addition > maxCharacters {
                if chosen.isEmpty {
                    let prefix = String(word.prefix(max(1, maxCharacters - 1)))
                    chosen.append(prefix)
                }
                truncated = true
                break
            }
            chosen.append(word)
            totalLength += addition
        }

        let joined = chosen.joined(separator: " ")
        if truncated {
            let cleaned = joined.trimmingCharacters(in: CharacterSet(charactersIn: ",;:-"))
            let base = cleaned.isEmpty ? joined : cleaned
            return "\(base)…"
        }
        return joined
    }

    private nonisolated static func metadataFromDisk(at url: URL) -> (title: String?, hasCustomTitle: Bool) {
        if url.pathExtension.lowercased() == "txt" {
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            return (autoTitle(from: text), false)
        }
        guard let data = try? Data(contentsOf: url) else {
            return (nil, false)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let doc = try? decoder.decode(SavedMorphDocument.self, from: data) else {
            return (nil, false)
        }
        let savedTitle = doc.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let savedTitle, !savedTitle.isEmpty {
            return (savedTitle, doc.hasCustomTitle == true)
        }
        return (autoTitle(from: doc.text), false)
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
            urls
                .filter { supportedExtensions.contains($0.pathExtension.lowercased()) }
                .map { ($0.lastPathComponent, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        .values
        .compactMap { url -> SavedMorphFile? in
            if var known = knownByName[url.lastPathComponent] {
                if known.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                    let meta = metadataFromDisk(at: url)
                    known.title = meta.title
                    known.hasCustomTitle = meta.hasCustomTitle
                }
                return known
            }
            guard let modifiedAt = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else {
                return nil
            }
            let meta = metadataFromDisk(at: url)
            return SavedMorphFile(
                id: UUID(),
                name: url.lastPathComponent,
                savedAt: modifiedAt,
                title: meta.title,
                hasCustomTitle: meta.hasCustomTitle
            )
        }
        .sorted { $0.savedAt > $1.savedAt }

        if result != decoded {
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
    case corruptedDocument
    case emptyTitle

    var errorDescription: String? {
        switch self {
        case .fileNotFound:
            return "Este arquivo não está mais disponível."
        case .corruptedDocument:
            return "O arquivo salvo está corrompido ou em um formato incompatível."
        case .emptyTitle:
            return "Digite um nome para o arquivo."
        }
    }
}

#if DEBUG
extension SavedFilesStore {
    static func runSelfCheck() {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("morph-save-selfcheck-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        do {
            try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
            let store = SavedFilesStore(baseDirectoryURL: tempRoot, autoReload: false)

            // 1. Round-trip completo Opção C (lote + filtros + phraseSeed + frozenPlans)
            let texto = "Fogo gelado silêncio"
            let tokens = ["Fogo", "gelado", "silêncio"]
            var s0 = ParameterScores(); s0[.calor] = 4; s0[.dominio] = 3; s0[.tom] = -4
            var s1 = ParameterScores(); s1[.calor] = -3; s1[.tom] = 4; s1[.volume] = -2
            var s2 = ParameterScores(); s2[.volume] = -4; s2[.abertura] = -3; s2[.valencia] = -3
            let originalPlans = WordEffectResolver.resolvePhrase(
                tokens: tokens,
                scoresPerWord: [s0, s1, s2],
                phraseSeed: 777
            )
            let parte = ParteIntervalo(
                inicioUTF16: 0,
                fimUTF16: 4,
                nivel: 4,
                nucleos: [0..<4],
                nucleosTexto: ["Fogo"],
                inicioTexto: "Fogo",
                fimTexto: "Fogo"
            )
            let exec = Execucao(
                numero: 1,
                texto: texto,
                modo: .umaChamada,
                estrutura: .partes,
                comEvidencia: true,
                deterministico: true,
                provedor: .gemini,
                modelo: "gemini-test",
                resultados: [
                    "calor": ResultadoParametro(nivel: 4, evidencia: "Fogo", contradicao: false, naoLiteral: false, partes: [parte])
                ],
                chamadas: [
                    ChamadaExecucao(rotulo: "Todos", segundos: 0.42, caracteresPrompt: 120, tokensEntrada: 30, tokensEntradaCache: 0, tokensSaida: 15)
                ],
                fria: false
            )
            let filtros = Filtros(zerarContradicoes: false, zerarNaoLiterais: true, limiar: 2)
            let savedDoc = SavedMorphDocument(
                text: texto,
                interpretation: SavedInterpretationState(
                    interpretedText: texto,
                    phraseSeed: 777,
                    modo: .umaChamada,
                    estrutura: .partes,
                    comEvidencia: true,
                    deterministico: true,
                    provedor: .gemini,
                    modelo: "gemini-test",
                    filtros: filtros,
                    lote: [exec],
                    frozenPlans: originalPlans.map(SavedWordPlan.init(plan:))
                )
            )

            let savedFile = try store.save(savedDoc)
            assert(savedFile.name == "morph1.morph", "Novo arquivo deve usar extensão .morph")
            assert(savedFile.displayTitle == "Fogo gelado silêncio" && !savedFile.hasCustomTitle, "Auto-título deve usar as primeiras palavras")

            // Recarrega do disco via scanner (simulando reabertura do app)
            let scanned = Self.scanSavedFilesOnDisk(
                folderURL: tempRoot.appendingPathComponent("MorphFiles", isDirectory: true),
                indexURL: tempRoot.appendingPathComponent("MorphFiles/index.json"),
                documentsURL: tempRoot
            )
            assert(scanned.count == 1 && scanned[0].id == savedFile.id, "Scanner deve preservar id do index.json")

            let reloadedDoc = try store.document(for: savedFile.id)
            assert(reloadedDoc.text == savedDoc.text && reloadedDoc.interpretation == savedDoc.interpretation, "Documento recarregado deve preservar texto e interpretação")
            assert(reloadedDoc.title == "Fogo gelado silêncio", "Título deve ser espelhado no arquivo .morph")
            let restoredPlans = reloadedDoc.interpretation!.frozenPlans.map { $0.toWordAnimationPlan() }
            assert(restoredPlans == originalPlans, "Planos congelados devem reconstruir WordAnimationPlan idêntico")

            // 2. Garantia da Opção C: efeito congelado explicitamente + resiliência a effectID desconhecido
            let customFrozen = SavedWordPlan(
                wordIndex: 0,
                word: "Fogo",
                scores: [:],
                typography: SavedWordPlan(plan: originalPlans[0]).typography,
                staticStructure: SavedEffectSlot(effectID: "efeitoFuturoRemovido", score: 3),
                surface: SavedEffectSlot(effectID: MorphEffectID.valFluxoArcoIris.rawValue, score: 5),
                entrance: nil,
                continuous: nil,
                overlay: nil,
                speedMultiplier: 1.75,
                isEcoMode: true
            )
            let rebuiltCustom = customFrozen.toWordAnimationPlan()
            assert(rebuiltCustom.staticStructure == nil, "ID de efeito desconhecido deve degradar para nil sem falhar")
            assert(rebuiltCustom.surface?.effectID == .valFluxoArcoIris, "Efeito congelado deve prevalecer sem re-resolver")
            assert(rebuiltCustom.speedMultiplier == 1.75 && rebuiltCustom.isEcoMode, "Flags congeladas devem ser preservadas")

            // 3. Retrocompatibilidade com .txt legado e migração segura para .morph ao re-salvar
            let legacyURL = tempRoot.appendingPathComponent("MorphFiles/morph2.txt")
            try "Texto legado".write(to: legacyURL, atomically: true, encoding: .utf8)
            let storeAfterLegacy = SavedFilesStore(baseDirectoryURL: tempRoot, autoReload: false)
            let scannedWithLegacy = Self.scanSavedFilesOnDisk(
                folderURL: tempRoot.appendingPathComponent("MorphFiles", isDirectory: true),
                indexURL: tempRoot.appendingPathComponent("MorphFiles/index.json"),
                documentsURL: tempRoot
            )
            storeAfterLegacy.files = scannedWithLegacy
            guard let legacyEntry = storeAfterLegacy.files.first(where: { $0.name == "morph2.txt" }) else {
                assertionFailure("Arquivo .txt legado deveria ser listado")
                return
            }
            let legacyDoc = try storeAfterLegacy.document(for: legacyEntry.id)
            assert(legacyDoc.text == "Texto legado" && legacyDoc.interpretation == nil, "Leitura de .txt legado deve retornar texto puro")

            let migrated = try storeAfterLegacy.save(SavedMorphDocument(text: "Texto legado atualizado"), updating: legacyEntry.id)
            assert(migrated.id == legacyEntry.id && migrated.name == "morph2.morph", "Re-salvar .txt deve migrar para .morph mantendo o id")
            assert(!fm.fileExists(atPath: legacyURL.path), "Arquivo .txt antigo deve ser removido após migração bem-sucedida")

            let thirdFile = try storeAfterLegacy.save(SavedMorphDocument(text: "O fogo abrasador derreteu o vento de gelo na montanha"))
            assert(thirdFile.name == "morph3.morph", "Numeração deve avançar sem colidir com stems existentes")
            assert(thirdFile.displayTitle == "O fogo abrasador derreteu o…", "Auto-título longo deve truncar em fronteira de palavra")

            // 4. Renomeação manual persiste e não é sobrescrita ao re-salvar o texto
            let renamed = try storeAfterLegacy.rename(id: thirdFile.id, to: "Poema de Inverno")
            assert(renamed.displayTitle == "Poema de Inverno" && renamed.hasCustomTitle, "Renomeação deve marcar título personalizado")
            let resavedAfterRename = try storeAfterLegacy.save(SavedMorphDocument(text: "Outro texto qualquer"), updating: thirdFile.id)
            assert(resavedAfterRename.displayTitle == "Poema de Inverno" && resavedAfterRename.hasCustomTitle, "Re-salvar não deve sobrescrever título renomeado")
            var threwOnEmptyRename = false
            do {
                _ = try storeAfterLegacy.rename(id: thirdFile.id, to: "   ")
            } catch {
                threwOnEmptyRename = true
            }
            assert(threwOnEmptyRename, "Renomear com nome vazio deve lançar erro")

            // 5. Exclusão remove do disco, do índice e não ressurge ao reescanear
            try storeAfterLegacy.delete(id: thirdFile.id)
            assert(!storeAfterLegacy.files.contains(where: { $0.id == thirdFile.id }), "Arquivo excluído deve sair da lista")
            let thirdURL = tempRoot.appendingPathComponent("MorphFiles/morph3.morph")
            assert(!fm.fileExists(atPath: thirdURL.path), "Arquivo excluído deve ser removido do disco")
            let scannedAfterDelete = Self.scanSavedFilesOnDisk(
                folderURL: tempRoot.appendingPathComponent("MorphFiles", isDirectory: true),
                indexURL: tempRoot.appendingPathComponent("MorphFiles/index.json"),
                documentsURL: tempRoot
            )
            assert(!scannedAfterDelete.contains(where: { $0.name == "morph3.morph" }), "Arquivo excluído não deve reaparecer no scan")
            var threwOnMissing = false
            do {
                try storeAfterLegacy.delete(id: UUID())
            } catch {
                threwOnMissing = true
            }
            assert(threwOnMissing, "Excluir ID inexistente deve lançar erro")
        } catch {
            assertionFailure("SavedFilesStore.runSelfCheck falhou: \(error)")
        }
    }
}
#endif
