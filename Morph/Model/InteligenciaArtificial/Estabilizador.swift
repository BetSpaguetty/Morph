import Foundation

struct LimiaresEstabilizacao: Equatable {
    var leiturasMinimas = 2
    var limiarParametro = 0.2
    var limiarPalavra = 0.25
    var limiarNucleo = 0.5
    var suporteNucleo = 2
    var separacaoNivel = 2.0
    var maxNucleosPorParte = 6
}

struct ConfiguracaoLeitura: Equatable {
    let modo: ModoChamadas
    let estrutura: EstruturaResposta
    let comEvidencia: Bool
    let deterministico: Bool
    let provedor: Provedor
    let modelo: String
}

struct ConfiguracaoEstabilizacao: Equatable {
    let texto: String
    let modo: ModoChamadas
    let estrutura: EstruturaResposta
    let comEvidencia: Bool
    let deterministico: Bool
    let provedor: Provedor
    let modelo: String

    var leitura: ConfiguracaoLeitura {
        ConfiguracaoLeitura(modo: modo, estrutura: estrutura, comEvidencia: comEvidencia,
                            deterministico: deterministico, provedor: provedor, modelo: modelo)
    }
}

struct TokenEstabilizado: Hashable {
    let id: Int
    let inicioUTF16: Int
    let fimUTF16: Int
    let texto: String
    let normalizado: String
}

struct SnapshotTexto {
    let id: UUID
    let texto: String
    let tokens: [TokenEstabilizado]

    init(texto: String, tokens: [TokenEstabilizado]) {
        self.id = UUID()
        self.texto = texto
        self.tokens = tokens
    }
}

struct ResultadoAtualizacaoTexto: Equatable {
    let manteve: Int
    let inseriu: Int
    let removeu: Int
    let similaridade: Double
    let substituicaoTotal: Bool

    static let semMudanca = ResultadoAtualizacaoTexto(manteve: 0, inseriu: 0, removeu: 0,
                                                      similaridade: 1, substituicaoTotal: false)
}

struct ResultadoAplicacao: Equatable {
    let aplicado: Bool
    let palavrasCobertas: Int
    let palavrasRelevantes: Int
    let motivo: String?
}

struct PalavraEstabilizada: Identifiable {
    let tokenID: Int
    let indice: Int
    let texto: String
    let inclusoes: Int
    let leituras: Int
    let somaNivel: Double
    let avaliacoesNucleo: Int
    let nucleos: Int

    var id: Int { tokenID }
    var confianca: Double {
        guard leituras > 0 else { return 0 }
        return Double(inclusoes) / Double(leituras)
    }
    var intensidade: Double {
        guard inclusoes > 0 else { return 0 }
        return somaNivel / Double(inclusoes)
    }
    var confiancaNucleo: Double {
        (Double(nucleos) + 0.5) / (Double(avaliacoesNucleo) + 1)
    }
}

struct NucleoEstabilizado: Identifiable {
    let inicioUTF16: Int
    let fimUTF16: Int
    let texto: String
    let confianca: Double
    let suporte: Int
    let tokenIDs: [Int]

    var id: String { "\(inicioUTF16)-\(fimUTF16)-\(texto)" }
}

struct ParteEstabilizada: Identifiable {
    let inicioUTF16: Int
    let fimUTF16: Int
    let inicioTexto: String
    let fimTexto: String
    let nivel: Double
    let confianca: Double
    let palavras: [Int]
    let palavrasIDs: [Int]
    let nucleos: [NucleoEstabilizado]

    var id: String { "\(inicioUTF16)-\(fimUTF16)" }
}

struct ResultadoEstabilizado: Identifiable {
    let id: String
    let nivel: Double
    let confianca: Double
    let leiturasComParte: Int
    let leituras: Int
    let ativo: Bool
    let partes: [ParteEstabilizada]
    let palavras: [PalavraEstabilizada]
}

struct ResumoEstabilizacao {
    let leituras: Int
    let parametrosAtivos: Int
    let partes: Int
    let nucleos: Int
}

struct Estabilizador {
    private struct TokenBruto {
        let inicioUTF16: Int
        let fimUTF16: Int
        let texto: String
        let normalizado: String
    }

    private struct PalavraAcumulada {
        var inclusoes = 0
        var somaNivel = 0.0
        var avaliacoesNucleo = 0
        var nucleos = 0
    }

    private struct ParametroAcumulado {
        var leiturasComParte = 0
        var palavras: [Int: PalavraAcumulada] = [:]
    }

    private struct EstadoInterno {
        let texto: String
        let tokens: [TokenEstabilizado]
        let proximoID: Int
        let leituras: Int
        let parametros: [String: ParametroAcumulado]
    }

    private(set) var configuracaoLeitura: ConfiguracaoLeitura?
    private(set) var textoAtual = ""
    private(set) var leituras = 0
    private var parametros: [String: ParametroAcumulado] = [:]
    private var tokens: [TokenEstabilizado] = []
    private var proximoID = 0
    private var cache: [String: EstadoInterno] = [:]
    private var ordemCache: [String] = []

    var limiarSubstituicao = 0.2
    var limiteCache = 4

    var configuracao: ConfiguracaoEstabilizacao? {
        guard let l = configuracaoLeitura else { return nil }
        return ConfiguracaoEstabilizacao(texto: textoAtual, modo: l.modo, estrutura: l.estrutura,
                                         comEvidencia: l.comEvidencia, deterministico: l.deterministico,
                                         provedor: l.provedor, modelo: l.modelo)
    }

    var temDados: Bool { leituras > 0 && !parametros.isEmpty }

    mutating func preparar(configuracao: ConfiguracaoEstabilizacao) {
        let leitura = configuracao.leitura
        if configuracaoLeitura != leitura {
            configuracaoLeitura = leitura
            reiniciarAcumulado()
        }
        if textoAtual != configuracao.texto {
            _ = atualizarTexto(configuracao.texto)
        }
    }

    mutating func reiniciarAcumulado() {
        leituras = 0
        parametros.removeAll()
        cache.removeAll()
        ordemCache.removeAll()
    }

    mutating func reiniciar() {
        configuracaoLeitura = nil
        textoAtual = ""
        leituras = 0
        parametros.removeAll()
        tokens = []
        proximoID = 0
        cache.removeAll()
        ordemCache.removeAll()
    }

    @discardableResult
    mutating func atualizarTexto(_ novo: String) -> ResultadoAtualizacaoTexto {
        guard novo != textoAtual else { return .semMudanca }

        if !textoAtual.isEmpty && (!tokens.isEmpty || leituras > 0) {
            guardarNoCache(estadoAtual())
        }

        if let estado = cache[novo] {
            tocarCache(novo)
            aplicarEstado(estado)
            return ResultadoAtualizacaoTexto(manteve: estado.tokens.count, inseriu: 0, removeu: 0,
                                             similaridade: 1, substituicaoTotal: false)
        }

        let brutos = Self.tokensDoTexto(novo)
        let antigos = tokens

        if antigos.isEmpty {
            tokens = brutos.map { bruto in
                let token = TokenEstabilizado(id: proximoID, inicioUTF16: bruto.inicioUTF16,
                                              fimUTF16: bruto.fimUTF16, texto: bruto.texto,
                                              normalizado: bruto.normalizado)
                proximoID += 1
                return token
            }
            textoAtual = novo
            return ResultadoAtualizacaoTexto(manteve: 0, inseriu: tokens.count, removeu: 0,
                                             similaridade: 1, substituicaoTotal: false)
        }

        let alinhamento = Self.alinhar(antigos: antigos.map(\.normalizado),
                                       novos: brutos.map(\.normalizado))
        let mapa = Dictionary(uniqueKeysWithValues: alinhamento.map { (novo: $0.1, antigo: $0.0) })
        let manteve = alinhamento.count
        let totalComparavel = max(antigos.count, brutos.count)
        let similaridade = totalComparavel > 0
            ? Double(manteve) / Double(totalComparavel)
            : 1
        let substituicaoTotal = manteve == 0 || similaridade < limiarSubstituicao

        var novosTokens: [TokenEstabilizado] = []
        novosTokens.reserveCapacity(brutos.count)
        for (indiceNovo, bruto) in brutos.enumerated() {
            if let indiceAntigo = mapa[indiceNovo], indiceAntigo < antigos.count {
                let antigo = antigos[indiceAntigo]
                novosTokens.append(TokenEstabilizado(id: antigo.id, inicioUTF16: bruto.inicioUTF16,
                                                     fimUTF16: bruto.fimUTF16, texto: bruto.texto,
                                                     normalizado: bruto.normalizado))
            } else {
                novosTokens.append(TokenEstabilizado(id: proximoID, inicioUTF16: bruto.inicioUTF16,
                                                     fimUTF16: bruto.fimUTF16, texto: bruto.texto,
                                                     normalizado: bruto.normalizado))
                proximoID += 1
            }
        }
        proximoID = max(proximoID, (novosTokens.map(\.id).max() ?? -1) + 1)

        if substituicaoTotal {
            leituras = 0
            parametros.removeAll()
            cache.removeAll()
            ordemCache.removeAll()
        }

        tokens = novosTokens
        textoAtual = novo

        return ResultadoAtualizacaoTexto(manteve: manteve,
                                         inseriu: brutos.count - manteve,
                                         removeu: antigos.count - manteve,
                                         similaridade: similaridade,
                                         substituicaoTotal: substituicaoTotal)
    }

    func registrarSnapshot() -> SnapshotTexto {
        SnapshotTexto(texto: textoAtual, tokens: tokens)
    }

    @discardableResult
    mutating func aplicar(_ execucao: Execucao, snapshot: SnapshotTexto? = nil,
                          ignorarModo: Bool = false) -> ResultadoAplicacao {
        guard let configuracaoLeitura,
              configuracaoLeitura.estrutura == .partes,
              ignorarModo || execucao.modo == configuracaoLeitura.modo,
              execucao.comEvidencia == configuracaoLeitura.comEvidencia,
              execucao.deterministico == configuracaoLeitura.deterministico,
              execucao.provedor == configuracaoLeitura.provedor,
              execucao.modelo == configuracaoLeitura.modelo else {
            return ResultadoAplicacao(aplicado: false, palavrasCobertas: 0, palavrasRelevantes: 0,
                                      motivo: "configuração incompatível")
        }

        let snap: SnapshotTexto
        if let snapshot {
            snap = snapshot
        } else if execucao.texto == textoAtual {
            snap = SnapshotTexto(texto: textoAtual, tokens: tokens)
        } else if let estado = cache[execucao.texto] {
            snap = SnapshotTexto(texto: estado.texto, tokens: estado.tokens)
        } else {
            return ResultadoAplicacao(aplicado: false, palavrasCobertas: 0, palavrasRelevantes: 0,
                                      motivo: "texto incompatível")
        }

        let idsAtuais = Set(tokens.map(\.id))
        let idsSnapshot = Set(snap.tokens.map(\.id))
        if snap.texto != textoAtual && idsAtuais.isDisjoint(with: idsSnapshot) {
            return ResultadoAplicacao(aplicado: false, palavrasCobertas: 0, palavrasRelevantes: 0,
                                      motivo: "leitura de texto substituído")
        }

        leituras += 1
        for definicao in Catalogo.todos where parametros[definicao.id] == nil {
            parametros[definicao.id] = ParametroAcumulado()
        }

        var totalCobertas = 0
        var totalRelevantes = 0

        for (id, resultado) in execucao.resultados {
            guard !resultado.partes.isEmpty else { continue }

            var cobertura: [Int: (nivel: Int, nucleo: Bool)] = [:]
            for parte in resultado.partes {
                for token in snap.tokens {
                    guard token.fimUTF16 > parte.inicioUTF16,
                          token.inicioUTF16 < parte.fimUTF16 else { continue }
                    let ehNucleo = parte.nucleos.contains {
                        $0.upperBound > token.inicioUTF16 && $0.lowerBound < token.fimUTF16
                    }
                    if let atual = cobertura[token.id] {
                        let nivel = abs(parte.nivel) > abs(atual.nivel) ? parte.nivel : atual.nivel
                        cobertura[token.id] = (nivel, atual.nucleo || ehNucleo)
                    } else {
                        cobertura[token.id] = (parte.nivel, ehNucleo)
                    }
                }
            }

            let relevantes = cobertura.keys.filter { idsAtuais.contains($0) }.count
            var parametro = parametros[id] ?? ParametroAcumulado()
            if relevantes > 0 { parametro.leiturasComParte += 1 }
            for (tokenID, info) in cobertura {
                var palavra = parametro.palavras[tokenID] ?? PalavraAcumulada()
                palavra.inclusoes += 1
                palavra.somaNivel += Double(info.nivel)
                palavra.avaliacoesNucleo += 1
                if info.nucleo { palavra.nucleos += 1 }
                parametro.palavras[tokenID] = palavra
            }
            parametros[id] = parametro
            totalCobertas += cobertura.count
            totalRelevantes += relevantes
        }

        return ResultadoAplicacao(aplicado: true, palavrasCobertas: totalCobertas,
                                  palavrasRelevantes: totalRelevantes, motivo: nil)
    }

    func resultado(id: String, limiares: LimiaresEstabilizacao) -> ResultadoEstabilizado? {
        guard let acumulado = parametros[id] else { return nil }
        let total = max(leituras, 1)
        let presenca = Double(acumulado.leiturasComParte) / Double(total)

        var indicePorID: [Int: Int] = [:]
        indicePorID.reserveCapacity(tokens.count)
        for (indice, token) in tokens.enumerated() { indicePorID[token.id] = indice }

        let palavras = acumulado.palavras.compactMap { tokenID, palavra -> PalavraEstabilizada? in
            guard let indice = indicePorID[tokenID] else { return nil }
            let token = tokens[indice]
            return PalavraEstabilizada(tokenID: tokenID, indice: indice, texto: token.texto,
                                       inclusoes: palavra.inclusoes, leituras: leituras,
                                       somaNivel: palavra.somaNivel,
                                       avaliacoesNucleo: palavra.avaliacoesNucleo,
                                       nucleos: palavra.nucleos)
        }
        .sorted { $0.indice < $1.indice }

        let escala = Catalogo.porID[id]?.escala ?? .bipolar
        let partes = reconstruirPartes(palavras: palavras, escala: escala, limiares: limiares)
        var nivel = 0.0
        var forca = -1.0
        for parte in partes where abs(parte.nivel) > forca {
            forca = abs(parte.nivel)
            nivel = parte.nivel
        }

        return ResultadoEstabilizado(
            id: id,
            nivel: nivel,
            confianca: presenca,
            leiturasComParte: acumulado.leiturasComParte,
            leituras: leituras,
            ativo: leituras >= limiares.leiturasMinimas && presenca >= limiares.limiarParametro,
            partes: partes,
            palavras: palavras
        )
    }

    func resumo(limiares: LimiaresEstabilizacao) -> ResumoEstabilizacao {
        var ativos = 0
        var partes = 0
        var nucleos = 0
        for id in parametros.keys {
            guard let resultado = resultado(id: id, limiares: limiares),
                  resultado.ativo else { continue }
            ativos += 1
            partes += resultado.partes.count
            nucleos += resultado.partes.reduce(0) { $0 + $1.nucleos.count }
        }
        return ResumoEstabilizacao(leituras: leituras,
                                   parametrosAtivos: ativos,
                                   partes: partes,
                                   nucleos: nucleos)
    }

    func json(limiares: LimiaresEstabilizacao) -> [String: Any]? {
        guard let configuracaoLeitura, leituras > 0 else { return nil }
        var parametrosJSON: [String: Any] = [:]
        for id in parametros.keys.sorted() {
            guard let resultado = resultado(id: id, limiares: limiares) else { continue }
            let palavras: [[String: Any]] = resultado.palavras.map { palavra in
                [
                    "indice": palavra.indice,
                    "token_id": palavra.tokenID,
                    "texto": palavra.texto,
                    "inclusoes": palavra.inclusoes,
                    "confianca": palavra.confianca,
                    "intensidade": palavra.intensidade,
                    "avaliacoes_nucleo": palavra.avaliacoesNucleo,
                    "nucleos": palavra.nucleos,
                    "confianca_nucleo": palavra.confiancaNucleo
                ]
            }
            let partes: [[String: Any]] = resultado.partes.map { parte in
                [
                    "inicio_utf16": parte.inicioUTF16,
                    "fim_utf16": parte.fimUTF16,
                    "inicio": parte.inicioTexto,
                    "fim": parte.fimTexto,
                    "nivel": parte.nivel,
                    "confianca": parte.confianca,
                    "palavras_ids": parte.palavrasIDs,
                    "nucleos": parte.nucleos.map { nucleo in
                        [
                            "inicio_utf16": nucleo.inicioUTF16,
                            "fim_utf16": nucleo.fimUTF16,
                            "texto": nucleo.texto,
                            "confianca": nucleo.confianca,
                            "suporte": nucleo.suporte,
                            "tokens": nucleo.tokenIDs
                        ] as [String: Any]
                    }
                ] as [String: Any]
            }
            parametrosJSON[id] = [
                "leituras": resultado.leituras,
                "leituras_com_parte": resultado.leiturasComParte,
                "presenca": resultado.confianca,
                "ativo": resultado.ativo,
                "nivel": resultado.nivel,
                "partes": partes,
                "palavras": palavras
            ]
        }
        return [
            "texto": textoAtual,
            "modo": configuracaoLeitura.modo.rawValue,
            "estrutura": configuracaoLeitura.estrutura.tituloCurto,
            "com_evidencia": configuracaoLeitura.comEvidencia,
            "deterministico": configuracaoLeitura.deterministico,
            "provedor": configuracaoLeitura.provedor.rawValue,
            "modelo": configuracaoLeitura.modelo,
            "leituras": leituras,
            "limiares": [
                "leituras_minimas": limiares.leiturasMinimas,
                "limiar_parametro": limiares.limiarParametro,
                "limiar_palavra": limiares.limiarPalavra,
                "limiar_nucleo": limiares.limiarNucleo,
                "suporte_nucleo": limiares.suporteNucleo,
                "separacao_nivel": limiares.separacaoNivel,
                "max_nucleos_por_parte": limiares.maxNucleosPorParte
            ],
            "parametros": parametrosJSON
        ]
    }

    private func reconstruirPartes(palavras: [PalavraEstabilizada], escala: Escala,
                                   limiares: LimiaresEstabilizacao) -> [ParteEstabilizada] {
        guard leituras >= limiares.leiturasMinimas else { return [] }
        let estaveis = palavras.filter { palavra in
            palavra.inclusoes > 0
                && palavra.confianca >= limiares.limiarPalavra
                && (escala == .unipolar || abs(palavra.intensidade) > 0.0001)
        }
        guard !estaveis.isEmpty else { return [] }

        var grupos: [[PalavraEstabilizada]] = []
        for palavra in estaveis {
            if var grupo = grupos.last, let anterior = grupo.last,
               palavra.indice == anterior.indice + 1,
               mesmaFaixa(anterior.intensidade, palavra.intensidade, escala: escala, limiares: limiares) {
                grupo.append(palavra)
                grupos[grupos.count - 1] = grupo
            } else {
                grupos.append([palavra])
            }
        }

        return grupos.compactMap { grupo in
            guard let primeira = grupo.first, let ultima = grupo.last,
                  primeira.indice >= 0, ultima.indice < tokens.count else { return nil }
            let inicioToken = tokens[primeira.indice]
            let fimToken = tokens[ultima.indice]
            let peso = grupo.reduce(0.0) { $0 + $1.confianca }
            let nivel = peso > 0
                ? grupo.reduce(0.0) { $0 + $1.intensidade * $1.confianca } / peso
                : grupo.reduce(0.0) { $0 + $1.intensidade } / Double(grupo.count)
            let confianca = grupo.reduce(0.0) { $0 + $1.confianca } / Double(grupo.count)
            let nucleos = reconstruirNucleos(grupo: grupo, limiares: limiares)
            return ParteEstabilizada(
                inicioUTF16: inicioToken.inicioUTF16,
                fimUTF16: fimToken.fimUTF16,
                inicioTexto: inicioToken.texto,
                fimTexto: fimToken.texto,
                nivel: nivel,
                confianca: confianca,
                palavras: grupo.map(\.indice),
                palavrasIDs: grupo.map(\.tokenID),
                nucleos: nucleos
            )
        }
        .sorted { $0.inicioUTF16 < $1.inicioUTF16 }
    }

    private func reconstruirNucleos(grupo: [PalavraEstabilizada],
                                    limiares: LimiaresEstabilizacao) -> [NucleoEstabilizado] {
        let candidatos = grupo.filter {
            $0.nucleos >= limiares.suporteNucleo
                && $0.confiancaNucleo >= limiares.limiarNucleo
        }
        guard !candidatos.isEmpty else { return [] }

        var gruposNucleo: [[PalavraEstabilizada]] = []
        for palavra in candidatos {
            if var atual = gruposNucleo.last, let anterior = atual.last,
               palavra.indice == anterior.indice + 1 {
                atual.append(palavra)
                gruposNucleo[gruposNucleo.count - 1] = atual
            } else {
                gruposNucleo.append([palavra])
            }
        }

        let ordenados = gruposNucleo.sorted {
            pontuacaoNucleo($0) > pontuacaoNucleo($1)
        }
        .prefix(limiares.maxNucleosPorParte)

        return ordenados.compactMap { nucleo in
            guard let primeira = nucleo.first, let ultima = nucleo.last,
                  primeira.indice >= 0, ultima.indice < tokens.count else { return nil }
            let inicio = tokens[primeira.indice].inicioUTF16
            let fim = tokens[ultima.indice].fimUTF16
            let texto = trecho(inicio..<fim) ?? primeira.texto
            let confianca = nucleo.reduce(0.0) { $0 + $1.confiancaNucleo } / Double(nucleo.count)
            let suporte = nucleo.map(\.nucleos).min() ?? 0
            return NucleoEstabilizado(inicioUTF16: inicio, fimUTF16: fim,
                                      texto: texto, confianca: confianca, suporte: suporte,
                                      tokenIDs: nucleo.map(\.tokenID))
        }
        .sorted { $0.inicioUTF16 < $1.inicioUTF16 }
    }

    private func pontuacaoNucleo(_ grupo: [PalavraEstabilizada]) -> Double {
        let confianca = grupo.reduce(0.0) { $0 + $1.confiancaNucleo } / Double(grupo.count)
        let suporte = Double(grupo.map(\.nucleos).min() ?? 0)
        return confianca * max(suporte, 1)
    }

    private func mesmaFaixa(_ a: Double, _ b: Double, escala: Escala,
                            limiares: LimiaresEstabilizacao) -> Bool {
        guard abs(a - b) < limiares.separacaoNivel else { return false }
        if escala == .bipolar, (a < 0) != (b < 0) { return false }
        return true
    }

    private func trecho(_ faixa: Range<Int>) -> String? {
        let utf16 = textoAtual.utf16
        guard faixa.lowerBound >= 0, faixa.upperBound <= utf16.count,
              let inicio = utf16.index(utf16.startIndex, offsetBy: faixa.lowerBound,
                                       limitedBy: utf16.endIndex),
              let fim = utf16.index(inicio, offsetBy: faixa.upperBound - faixa.lowerBound,
                                    limitedBy: utf16.endIndex) else { return nil }
        return String(decoding: utf16[inicio..<fim], as: UTF16.self)
    }

    private func estadoAtual() -> EstadoInterno {
        EstadoInterno(texto: textoAtual, tokens: tokens, proximoID: proximoID,
                      leituras: leituras, parametros: parametros)
    }

    private mutating func aplicarEstado(_ estado: EstadoInterno) {
        textoAtual = estado.texto
        tokens = estado.tokens
        proximoID = estado.proximoID
        leituras = estado.leituras
        parametros = estado.parametros
    }

    private mutating func guardarNoCache(_ estado: EstadoInterno) {
        guard !estado.texto.isEmpty else { return }
        cache[estado.texto] = estado
        ordemCache.removeAll { $0 == estado.texto }
        ordemCache.append(estado.texto)
        while ordemCache.count > limiteCache {
            let antigo = ordemCache.removeFirst()
            cache[antigo] = nil
        }
    }

    private mutating func tocarCache(_ texto: String) {
        ordemCache.removeAll { $0 == texto }
        ordemCache.append(texto)
    }

    private static func tokensDoTexto(_ texto: String) -> [TokenBruto] {
        var tokens: [TokenBruto] = []
        texto.enumerateSubstrings(in: texto.startIndex..<texto.endIndex,
                                  options: [.byWords, .substringNotRequired]) { _, range, _, _ in
            let inicio = range.lowerBound.utf16Offset(in: texto)
            let fim = range.upperBound.utf16Offset(in: texto)
            let trecho = String(texto[range])
            tokens.append(TokenBruto(inicioUTF16: inicio, fimUTF16: fim, texto: trecho,
                                     normalizado: normalizarTexto(trecho)))
        }
        return tokens
    }

    private static func alinhar(antigos: [String], novos: [String]) -> [(Int, Int)] {
        var prefixo = 0
        while prefixo < antigos.count, prefixo < novos.count,
              antigos[prefixo] == novos[prefixo] {
            prefixo += 1
        }

        var sufixo = 0
        while sufixo < antigos.count - prefixo,
              sufixo < novos.count - prefixo,
              antigos[antigos.count - 1 - sufixo] == novos[novos.count - 1 - sufixo] {
            sufixo += 1
        }

        var resultado: [(Int, Int)] = []
        resultado.reserveCapacity(min(antigos.count, novos.count))
        for indice in 0..<prefixo {
            resultado.append((indice, indice))
        }

        let antigoInicio = prefixo
        let antigoFim = antigos.count - sufixo
        let novoInicio = prefixo
        let novoFim = novos.count - sufixo

        if antigoInicio < antigoFim, novoInicio < novoFim {
            let a = Array(antigos[antigoInicio..<antigoFim])
            let n = Array(novos[novoInicio..<novoFim])
            let diferenca = n.difference(from: a)
            var removidos = Set<Int>()
            var inseridos = Set<Int>()
            for mudanca in diferenca {
                switch mudanca {
                case .remove(let offset, _, _):
                    removidos.insert(offset)
                case .insert(let offset, _, _):
                    inseridos.insert(offset)
                }
            }

            var i = 0
            var j = 0
            while i < a.count, j < n.count {
                if removidos.contains(i) {
                    i += 1
                    continue
                }
                if inseridos.contains(j) {
                    j += 1
                    continue
                }
                if a[i] == n[j] {
                    resultado.append((antigoInicio + i, novoInicio + j))
                    i += 1
                    j += 1
                } else {
                    if removidos.contains(i) {
                        i += 1
                    } else if inseridos.contains(j) {
                        j += 1
                    } else {
                        break
                    }
                }
            }
        }

        for indice in 0..<sufixo {
            resultado.append((antigos.count - sufixo + indice, novos.count - sufixo + indice))
        }

        return resultado.sorted { $0.1 < $1.1 }
    }
}
