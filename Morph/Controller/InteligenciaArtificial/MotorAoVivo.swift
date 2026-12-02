import Foundation
import FoundationModels
import Observation

enum MotivoPausaAoVivo: Equatable {
    case concluindo
    case falhas
    case cota
    case textoLongo
    case recusaConteudo
    case manual
}

enum EstadoAoVivo: Equatable {
    case desligado
    case ocioso
    case aguardando(TimeInterval)
    case interpretando
    case pausado(MotivoPausaAoVivo)
    case esgotadoDiario
}

struct LeituraAoVivo: Identifiable {
    let id: UUID
    let texto: String
    let atualizadoEm: Date
    let leituras: Int
    let parametros: [ResultadoEstabilizado]
    let niveisBrutos: [String: Double]
    let niveisSuavizados: [String: Double]

    init(texto: String, atualizadoEm: Date, leituras: Int,
         parametros: [ResultadoEstabilizado], niveisBrutos: [String: Double],
         niveisSuavizados: [String: Double]) {
        self.id = UUID()
        self.texto = texto
        self.atualizadoEm = atualizadoEm
        self.leituras = leituras
        self.parametros = parametros
        self.niveisBrutos = niveisBrutos
        self.niveisSuavizados = niveisSuavizados
    }
}

struct FiltroPassaBaixa {
    var deltaMinimo = 1.0
    private var valores: [String: Double] = [:]

    mutating func aplicar(chave: String, valor: Double) -> Double {
        guard let anterior = valores[chave] else {
            valores[chave] = valor
            return valor
        }
        if abs(valor - anterior) > deltaMinimo {
            valores[chave] = valor
            return valor
        }
        return anterior
    }

    mutating func limpar() {
        valores.removeAll()
    }
}

@MainActor
@Observable
final class MotorAoVivo {
    private let interpretador: Interpretador
    private let orcamento: OrcamentoChamadas
    private let relogio: () -> Date
    private let dormir: (TimeInterval) async throws -> Void

    var ativo = false
    private(set) var estado: EstadoAoVivo = .desligado
    private(set) var ultimaLeitura: LeituraAoVivo?
    private(set) var ultimaAtualizacao: Date?
    private(set) var falhasConsecutivas = 0
    private(set) var aviso: String?
    private(set) var chamadasAgendadas = 0
    private(set) var chamadasExecutadas = 0

    var intervaloMinimo: TimeInterval = 4.5
    var limiteCaracteres = 20_000
    var maxFalhasConsecutivas = 3
    var deltaPassaBaixa = 1.0

    private var textoAtual = ""
    private var sujo = false
    private var pausadoParaConcluir = false
    private var ultimoTextoInterpretado: String?
    private var ultimaChamada: Date?
    private var tarefa: Task<Void, Never>?
    private var tarefaConcluir: Task<Void, Never>?
    private var configuracaoCache: ConfiguracaoLeitura?
    private var filtro = FiltroPassaBaixa()
    private var cache: Set<String> = []
    private var ordemCache: [String] = []

    init(interpretador: Interpretador,
         orcamento: OrcamentoChamadas? = nil,
         relogio: @escaping () -> Date = Date.init,
         dormir: @escaping (TimeInterval) async throws -> Void = { segundos in
             try await Task.sleep(for: .seconds(segundos))
         }) {
        self.interpretador = interpretador
        self.orcamento = orcamento ?? interpretador.orcamento
        self.relogio = relogio
        self.dormir = dormir
    }

    var descricaoEstado: String {
        switch estado {
        case .desligado:
            return "Desligado"
        case .ocioso:
            return "Aguardando texto"
        case .aguardando(let segundos):
            return "Aguardando \(Int(segundos.rounded()))s"
        case .interpretando:
            return "Interpretando"
        case .pausado(.concluindo):
            return "Concluindo"
        case .pausado(.falhas):
            return "Pausado após falhas"
        case .pausado(.cota):
            return "Cota do provedor"
        case .pausado(.textoLongo):
            return "Texto longo"
        case .pausado(.recusaConteudo):
            return "Conteúdo recusado"
        case .pausado(.manual):
            return "Pausado"
        case .esgotadoDiario:
            return "Cota diária esgotada"
        }
    }

    var statusOrcamento: StatusOrcamento { orcamento.status }

    func ligar(texto: String) {
        tarefa?.cancel()
        tarefa = nil
        tarefaConcluir?.cancel()
        tarefaConcluir = nil
        ativo = true
        textoAtual = texto
        aviso = nil
        falhasConsecutivas = 0
        pausadoParaConcluir = false
        sincronizarConfiguracao()
        interpretador.prepararEstabilizacaoAoVivo(texto: texto)
        _ = interpretador.atualizarTextoAoVivo(texto)
        ultimoTextoInterpretado = nil
        sujo = true
        estado = .ocioso
        agendar()
    }

    func reiniciar(texto: String) {
        cache.removeAll()
        ordemCache.removeAll()
        filtro.limpar()
        ligar(texto: texto)
    }

    func desligar() {
        ativo = false
        pausadoParaConcluir = false
        tarefa?.cancel()
        tarefa = nil
        tarefaConcluir?.cancel()
        tarefaConcluir = nil
        estado = .desligado
    }

    func textoMudou(_ novo: String) {
        textoAtual = novo
        guard ativo else { return }

        sincronizarConfiguracao()

        if novo.count > limiteCaracteres {
            sujo = false
            estado = .pausado(.textoLongo)
            aviso = "Texto com \(novo.count) caracteres. O modo ao vivo funciona até \(limiteCaracteres). Use Concluir ou divida o texto."
            return
        }
        if estado == .pausado(.textoLongo) {
            estado = .ocioso
            aviso = nil
        }
        if estado == .esgotadoDiario, !orcamento.status.esgotadoNoDia {
            estado = .ocioso
            aviso = nil
        }
        if case .pausado(.recusaConteudo) = estado {
            estado = .ocioso
            aviso = nil
        }

        let resultado = interpretador.atualizarTextoAoVivo(novo)
        if resultado.substituicaoTotal {
            ultimaLeitura = nil
            ultimoTextoInterpretado = nil
            filtro.limpar()
            cache.removeAll()
            ordemCache.removeAll()
        }

        sujo = true

        switch estado {
        case .pausado(.falhas), .pausado(.cota), .pausado(.concluindo), .esgotadoDiario:
            return
        default:
            agendar()
        }
    }

    func concluir() {
        guard ativo else { return }
        let emAndamento: Bool
        if case .interpretando = estado {
            emAndamento = true
        } else {
            emAndamento = false
        }
        pausadoParaConcluir = true
        estado = .pausado(.concluindo)
        if !emAndamento {
            tarefa?.cancel()
        }
        tarefaConcluir?.cancel()
        tarefaConcluir = Task { [weak self] in
            await self?.executarConcluir()
        }
    }

    func configuracaoMudou() {
        guard ativo else { return }
        sincronizarConfiguracao()
        sujo = true
        agendar()
    }

    func tentarNovamente() {
        guard ativo else { return }
        if estado == .esgotadoDiario {
            orcamento.atualizarVisitante()
            if orcamento.status.esgotadoNoDia { return }
        }
        falhasConsecutivas = 0
        orcamento.retomar()
        aviso = nil
        if estado == .pausado(.falhas) || estado == .pausado(.cota) || estado == .esgotadoDiario {
            estado = .ocioso
        }
        sujo = true
        agendar()
    }

    private func sincronizarConfiguracao() {
        let atual = interpretador.configuracaoLeituraAoVivo
        guard configuracaoCache != atual else { return }
        configuracaoCache = atual
        cache.removeAll()
        ordemCache.removeAll()
        filtro.limpar()
        interpretador.prepararEstabilizacaoAoVivo(texto: textoAtual)
        ultimoTextoInterpretado = nil
        sujo = true
    }

    private func agendar() {
        guard ativo, tarefa == nil, !pausadoParaConcluir else { return }
        tarefa = Task { [weak self] in
            await self?.laco()
        }
    }

    private func laco() async {
        while ativo {
            if pausadoParaConcluir {
                estado = .pausado(.concluindo)
                break
            }
            guard sujo else {
                estado = .ocioso
                break
            }

            let texto = textoAtual
            if texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sujo = false
                ultimoTextoInterpretado = texto
                estado = .ocioso
                break
            }
            if texto.count > limiteCaracteres {
                sujo = false
                estado = .pausado(.textoLongo)
                aviso = "Texto com \(texto.count) caracteres. O modo ao vivo funciona até \(limiteCaracteres)."
                break
            }
            if ultimoTextoInterpretado == texto {
                sujo = false
                estado = .ocioso
                break
            }

            if let ultimaChamada {
                let espera = intervaloMinimo - relogio().timeIntervalSince(ultimaChamada)
                if espera > 0 {
                    estado = .aguardando(espera)
                    do {
                        try await dormir(espera)
                    } catch {
                        break
                    }
                    continue
                }
            }

            sincronizarConfiguracao()
            let chave = chaveCache(texto)
            if cache.contains(chave) {
                ultimaLeitura = construirLeitura(texto: texto)
                ultimaAtualizacao = relogio()
                ultimoTextoInterpretado = texto
                sujo = textoAtual != texto
                if !sujo {
                    estado = .ocioso
                    break
                }
                continue
            }

            let snapshot = interpretador.registrarSnapshotAoVivo()
            chamadasAgendadas += 1
            estado = .interpretando
            ultimaChamada = relogio()

            do {
                let execucao = try await interpretador.executarAoVivo(texto: texto)
                let aplicacao = interpretador.aplicarAoVivo(execucao, snapshot: snapshot)
                ultimaAtualizacao = relogio()
                ultimoTextoInterpretado = texto
                chamadasExecutadas += 1
                falhasConsecutivas = 0
                aviso = nil

                if aplicacao.aplicado {
                    let leitura = construirLeitura(texto: texto)
                    ultimaLeitura = leitura
                    guardarNoCache(chave)
                }

                sujo = textoAtual != texto
                if !sujo {
                    estado = .ocioso
                    break
                }
                estado = .ocioso
            } catch is CancellationError {
                break
            } catch {
                if await tratarErro(error) {
                    continue
                }
                break
            }
        }

        tarefa = nil
        if ativo, sujo, !pausadoParaConcluir {
            agendar()
        }
    }

    private func executarConcluir() async {
        guard ativo else { return }

        if let tarefa {
            await tarefa.value
        }

        let texto = textoAtual
        if texto.count > limiteCaracteres {
            estado = .pausado(.textoLongo)
            aviso = "Texto com \(texto.count) caracteres. Use Concluir apenas após dividir o texto."
            pausadoParaConcluir = false
            return
        }
        if texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            estado = .ocioso
            pausadoParaConcluir = false
            return
        }

        sincronizarConfiguracao()
        let snapshot = interpretador.registrarSnapshotAoVivo()
        estado = .interpretando

        do {
            let execucao = try await interpretador.executarConcluir(texto: texto)
            let aplicacao = interpretador.aplicarAoVivo(execucao, snapshot: snapshot)
            ultimaAtualizacao = relogio()
            ultimoTextoInterpretado = texto
            falhasConsecutivas = 0
            aviso = nil
            if aplicacao.aplicado {
                ultimaLeitura = construirLeitura(texto: texto)
                guardarNoCache(chaveCache(texto))
            }
            estado = .ocioso
        } catch is CancellationError {
            estado = ativo ? .ocioso : .desligado
        } catch {
            _ = await tratarErro(error)
        }

        tarefaConcluir = nil
        pausadoParaConcluir = false
        if ativo {
            if textoAtual != texto {
                sujo = true
            }
            if sujo {
                agendar()
            } else {
                estado = .ocioso
            }
        }
    }

    private func tratarErro(_ erro: Error) async -> Bool {
        if let erroOrcamento = erro as? ErroOrcamento {
            switch erroOrcamento {
            case .cotaDiariaEsgotada:
                if orcamento.status.esgotadoNoDia {
                    estado = .esgotadoDiario
                    aviso = "Cota diária de chamadas esgotada. O modo ao vivo volta amanhã."
                } else {
                    estado = .pausado(.cota)
                    let restantes = orcamento.status.restantesDia
                    aviso = "Cota diária insuficiente para esta operação. Restam \(restantes) chamadas hoje."
                }
                sujo = false
                return false
            case .pausadoAte:
                estado = .pausado(.cota)
                aviso = erroOrcamento.localizedDescription
                sujo = false
                return false
            case .semVagaNoMinuto(let espera):
                estado = .aguardando(espera)
                do {
                    try await dormir(max(0.5, min(espera, 10)))
                    return true
                } catch {
                    return false
                }
            }
        }

        if ehRecusaDeConteudo(erro) {
            estado = .pausado(.recusaConteudo)
            aviso = "O provedor recusou o conteúdo. Edite o texto ou troque para o modelo local."
            sujo = false
            return false
        }

        falhasConsecutivas += 1
        let detalhe = erro.localizedDescription
        if falhasConsecutivas >= maxFalhasConsecutivas {
            estado = .pausado(.falhas)
            aviso = "Modo ao vivo pausado após \(falhasConsecutivas) falhas. \(detalhe)"
            sujo = false
            return false
        }

        let espera = min(30, pow(2.0, Double(falhasConsecutivas)))
        estado = .aguardando(espera)
        aviso = "Falha ao atualizar: \(detalhe). Tentando de novo em \(Int(espera))s."
        do {
            try await dormir(espera)
            return true
        } catch {
            return false
        }
    }

    private func ehRecusaDeConteudo(_ erro: Error) -> Bool {
        if #available(iOS 27.0, macOS 27.0, visionOS 27.0, *) {
            if let e = erro as? ChatCompletionsLanguageModel.RequestError {
                if case .contentFiltered = e { return true }
                if case .invalidRequest(let descricao) = e {
                    let texto = descricao.lowercased()
                    return texto.contains("content")
                        || texto.contains("safety")
                        || texto.contains("policy")
                }
                if case .httpError(let statusCode, let data) = e {
                    let corpo = String(data: data, encoding: .utf8)?.lowercased() ?? ""
                    if statusCode == 400 || statusCode == 403 {
                        return corpo.contains("safety")
                            || corpo.contains("content")
                            || corpo.contains("policy")
                            || corpo.contains("blocked")
                    }
                }
            }
            if let e = erro as? ChatCompletionsLanguageModel.APIError {
                let texto = "\(e.code ?? "") \(e.type ?? "") \(e.message)".lowercased()
                return texto.contains("content")
                    || texto.contains("safety")
                    || texto.contains("policy")
            }
            if let e = erro as? LanguageModelError {
                switch e {
                case .guardrailViolation, .refusal:
                    return true
                default:
                    break
                }
            }
        }
        return false
    }

    private func construirLeitura(texto: String) -> LeituraAoVivo {
        var parametros: [ResultadoEstabilizado] = []
        var brutos: [String: Double] = [:]
        var suavizados: [String: Double] = [:]

        for definicao in Catalogo.todos {
            guard let resultado = interpretador.resultadoEstabilizado(definicao.id),
                  resultado.ativo, !resultado.partes.isEmpty else { continue }
            parametros.append(resultado)
            brutos[definicao.id] = resultado.nivel
            suavizados[definicao.id] = filtro.aplicar(chave: definicao.id, valor: resultado.nivel)
        }

        return LeituraAoVivo(texto: texto, atualizadoEm: relogio(),
                             leituras: interpretador.leiturasEstabilizadas,
                             parametros: parametros, niveisBrutos: brutos,
                             niveisSuavizados: suavizados)
    }

    private func chaveCache(_ texto: String) -> String {
        let config = interpretador.configuracaoLeituraAoVivo
        return [
            config.provedor.rawValue,
            config.modelo,
            config.modo.rawValue,
            config.estrutura.rawValue,
            String(config.comEvidencia),
            String(config.deterministico),
            texto
        ].joined(separator: "|")
    }

    private func guardarNoCache(_ chave: String) {
        cache.insert(chave)
        ordemCache.removeAll { $0 == chave }
        ordemCache.append(chave)
        while ordemCache.count > 5 {
            let antiga = ordemCache.removeFirst()
            cache.remove(antiga)
        }
    }

    func aguardarProcessamento() async {
        for _ in 0..<200 {
            if let tarefa {
                await tarefa.value
            } else if let tarefaConcluir {
                await tarefaConcluir.value
            } else {
                return
            }
            await Task.yield()
        }
    }
}
