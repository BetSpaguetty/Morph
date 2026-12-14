import SwiftUI

struct TextView: View {
    @Environment(MorphRouter.self) private var router
    @Environment(CRTBarrelConfig.self) private var crtConfig
    @Environment(MorphKeyboardVisualConfig.self) private var keyboardConfig
    @Environment(CRTTextInputBridge.self) private var textInputBridge
    @Environment(SavedFilesStore.self) private var savedFilesStore
    @Environment(SineTonePlayer.self) private var tonePlayer: SineTonePlayer?

    init(fileID: UUID? = nil) {
        _activeSavedFileID = State(initialValue: fileID)
        let interpretador = Interpretador()
        _interpretador = State(initialValue: interpretador)
        _motor = State(initialValue: MotorAoVivo(interpretador: interpretador))
    }

    @State private var interpretador: Interpretador
    @State private var motor: MotorAoVivo
    @State private var scrollController = RetroScrollController()
    @State private var texto: String = ""
    @AppStorage("morph.liveModeEnabled") private var liveModeEnabled = false
    @AppStorage("morph.liveUseRawReading") private var liveUseRawReading = false
    @State private var modo: ModoChamadas = .umaChamada
    @State private var estrutura: EstruturaResposta = .partes
    @State private var comEvidencia: Bool = true
    @State private var deterministico: Bool = false
    @State private var filtros = Filtros()

    @State private var isEditingText: Bool = true
    @State private var showingSettingsSheet: Bool = false
    @State private var isDismissingScreen: Bool = false
    @State private var suppressKeyboardTrigger: Bool = false
    @State private var focusRequestID: Int = 0

    @State private var stageReferenceDate: Date = .now
    @State private var phraseSeed: Int = 1
    @State private var cachedWordScores: [ParameterScores] = []
    @State private var cachedWordPlans: [WordAnimationPlan] = []
    @State private var cachedWordSpacings: [CGFloat] = []
    @State private var cachedLayoutKey: Int = 0
    @State private var tarefaInterpretacao: Task<Void, Never>?
    @State private var revealDates: [Int: Date] = [:]
    @State private var lastRevealedWordCount = 0
    @State private var activeSavedFileID: UUID?
    @State private var savedStateFingerprint: SaveStateFingerprint?
    @State private var frozenPlansContext: FrozenPlansContext?
    @State private var hasLoadedInitialFile: Bool = false
    @State private var saveAlertMessage: String?

    private struct SaveStateFingerprint: Equatable {
        let texto: String
        let hasInterpretation: Bool
        let phraseSeed: Int
        let filtros: Filtros
        let loteIDs: [UUID]
        let layoutKey: Int
    }

    private struct FrozenPlansContext {
        let trimmedText: String
        let filtros: Filtros
        let phraseSeed: Int
        let loteIDs: [UUID]
        let plans: [WordAnimationPlan]
    }

    private var trimmedText: String {
        texto.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasText: Bool { !trimmedText.isEmpty }

    private var isShowingHybrid: Bool { liveModeEnabled && hasText }

    private var hasRestoredFrozenPlansForCurrentText: Bool {
        guard let ctx = frozenPlansContext else { return false }
        return ctx.trimmedText == trimmedText
            && ctx.filtros == filtros
            && ctx.phraseSeed == phraseSeed
            && ctx.loteIDs == interpretador.lote.map(\.id)
            && !ctx.plans.isEmpty
    }

    private var isShowingEditor: Bool {
        !isShowingHybrid && (isEditingText || !hasInterpretedCurrentText || !hasText)
    }

    private var isTextInputActive: Bool { isShowingEditor || isShowingHybrid }

    private var isVirtualKeyboardVisible: Bool {
        isTextInputActive && scrollController.isFocused && !isDismissingScreen
    }

    private var editorDocument: MorphEditorDocument {
        MorphEditorTokenizer.tokenize(texto)
    }

    private var editorCaretState: MorphEditorDocument.CaretState? {
        guard isShowingHybrid, scrollController.isFocused else { return nil }
        return editorDocument.caretState(at: scrollController.caretUTF16Offset)
    }

    private var activeEditorWord: MorphEditorDocument.ActiveWord? {
        editorCaretState?.activeWord
    }

    private var activeEditorWordID: Int? { activeEditorWord?.word.id }

    private var hasInterpretedCurrentText: Bool {
        (!interpretador.lote.isEmpty && interpretador.textoDoLote == trimmedText)
            || hasRestoredFrozenPlansForCurrentText
    }

    private var currentSaveStateFingerprint: SaveStateFingerprint {
        let interpreted = hasInterpretedCurrentText
        return SaveStateFingerprint(
            texto: texto,
            hasInterpretation: interpreted,
            phraseSeed: interpreted ? phraseSeed : 0,
            filtros: interpreted ? filtros : Filtros(),
            loteIDs: interpreted ? interpretador.lote.map(\.id) : [],
            layoutKey: interpreted ? cachedLayoutKey : 0
        )
    }

    private var activeScores: ParameterScores {
        interpretador.parameterScores(filtros: filtros)
    }

    private static func tokens(from text: String) -> [String] {
        let split = text
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .map(String.init)
            .filter { !$0.isEmpty }
        return split.isEmpty ? ["Morph"] : split
    }

    private var wordTokens: [String] {
        Self.tokens(from: texto)
    }

    var body: some View {
        GeometryReader { containerGeo in
            let metrics = RetroFrameMetrics(containerSize: containerGeo.size)
            let bodySize = CGSize(
                width: metrics.frameSize.width,
                height: max(120, metrics.frameSize.height - metrics.headerHeight)
            )

            VStack(spacing: 0) {
                RetroHeaderBar(
                    metrics: metrics,
                    onHome: sairParaInicio,
                    onSettings: abrirConfiguracoes,
                    onSave: salvarArquivo,
                    isSaved: activeSavedFileID != nil && savedStateFingerprint == currentSaveStateFingerprint,
                    onTapEmptySpace: { dispensarTecladoComProtecaoDeAudio() }
                )
                .zIndex(1)

                ZStack(alignment: .bottomTrailing) {
                    canvasArea(metrics: metrics)
                    statusOverlay(metrics: metrics)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .zIndex(0)

                if isVirtualKeyboardVisible {
                    MorphVirtualKeyboardView(
                        bodySize: bodySize,
                        frameMetrics: metrics,
                        visualConfig: keyboardConfig,
                        startsCapitalized: texto.isEmpty,
                        onInsert: { scrollController.insertText($0) },
                        onDeleteBackward: { scrollController.deleteBackward() },
                        onDismiss: { dispensarTecladoComProtecaoDeAudio() }
                    )
                    .zIndex(2)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(showingSettingsSheet ? nil : .easeInOut(duration: 0.2), value: isVirtualKeyboardVisible)
            .clipShape(RoundedRectangle(cornerSize: metrics.cornerSize, style: .circular))
            .overlay(
                RetroWindowFrameShape(metrics: metrics)
                    .stroke(
                        RetroTerminalStyle.ink,
                        style: StrokeStyle(
                            lineWidth: metrics.lineWidth,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                    .allowsHitTesting(false)
            )
            .padding(.horizontal, metrics.horizontalOuterPadding)
            .padding(.vertical, metrics.verticalOuterPadding)
            .onAppear {
                carregarArquivoSeNecessario()
                if liveModeEnabled {
                    atualizarDocumento()
                    iniciarModoAoVivoSeNecessario()
                }
                syncTextInputSession(metrics: metrics)
            }
            .onChange(of: metrics) { _, newMetrics in syncTextInputSession(metrics: newMetrics) }
            .onChange(of: isTextInputActive) { _, _ in syncTextInputSession(metrics: metrics) }
            .onChange(of: isShowingHybrid) { _, _ in syncTextInputSession(metrics: metrics) }
            .onChange(of: scrollController.isFocused) { _, _ in syncTextInputSession(metrics: metrics) }
            .onChange(of: isVirtualKeyboardVisible) { _, visible in
                if !visible && textInputBridge.keyboardStartYInCRT != -1.0 {
                    textInputBridge.keyboardStartYInCRT = -1.0
                }
            }
            .onChange(of: focusRequestID) { _, _ in syncTextInputSession(metrics: metrics) }
        }
        .sheet(isPresented: $showingSettingsSheet, onDismiss: {
            suppressKeyboardTrigger = false
        }) {
            SettingsSheetView(
                interpretador: interpretador,
                crtConfig: crtConfig,
                keyboardConfig: keyboardConfig,
                texto: $texto,
                modo: $modo,
                estrutura: $estrutura,
                comEvidencia: $comEvidencia,
                deterministico: $deterministico,
                filtros: $filtros,
                onTriggerRun: { reps in executarInterpretacao(repeticoes: reps) },
                onSelectExample: { novoTexto in selecionarExemplo(novoTexto) }
            )
        }
        .alert("Arquivo", isPresented: Binding(
            get: { saveAlertMessage != nil },
            set: { if !$0 { saveAlertMessage = nil } }
        )) {
            Button("OK", role: .cancel) { saveAlertMessage = nil }
        } message: {
            Text(saveAlertMessage ?? "")
        }
        .onChange(of: saveAlertMessage != nil) { _, showing in
            tonePlayer?.setSuppressed(showing, reason: "saveAlert", resumeDelay: 0.25)
        }
        .onChange(of: texto) { _, novo in
            if liveModeEnabled {
                atualizarDocumento()
                if motor.ativo {
                    motor.textoMudou(novo)
                } else {
                    iniciarModoAoVivoSeNecessario()
                }
                recomputarScoresPorPalavra()
            } else {
                // Evita recalcular planos de animação a cada letra digitada enquanto o palco está oculto.
                guard !isShowingEditor, !interpretador.lote.isEmpty else { return }
                recomputarScoresPorPalavra()
            }
        }
        .onChange(of: liveModeEnabled) { _, ligado in
            if ligado {
                atualizarDocumento()
                resetRevealDates()
                iniciarModoAoVivoSeNecessario()
            } else {
                motor.desligar()
            }
            recomputarScoresPorPalavra()
        }
        .onChange(of: motor.ultimaLeitura?.id) { _, _ in
            recomputarScoresPorPalavra()
        }
        .onChange(of: interpretador.ultimaExecucaoAoVivo?.id) { _, _ in
            recomputarScoresPorPalavra()
        }
        .onChange(of: liveUseRawReading) { _, _ in
            recomputarScoresPorPalavra()
        }
        .onChange(of: activeEditorWordID) { old, new in
            if let old, old != new {
                revealDates[old] = Date()
            }
        }
        .onChange(of: interpretador.configuracao) { _, _ in
            if liveModeEnabled {
                if motor.ativo {
                    motor.configuracaoMudou()
                } else {
                    iniciarModoAoVivoSeNecessario()
                }
            }
        }
        .onChange(of: interpretador.lote.count) { _, _ in recomputarScoresPorPalavra() }
        .onChange(of: estrutura) { _, _ in recomputarScoresPorPalavra() }
        .onChange(of: filtros.limiar) { _, _ in recomputarScoresPorPalavra() }
        .onChange(of: filtros.zerarContradicoes) { _, _ in recomputarScoresPorPalavra() }
        .onChange(of: filtros.zerarNaoLiterais) { _, _ in recomputarScoresPorPalavra() }
        .onDisappear {
            isDismissingScreen = true
            tonePlayer?.setSuppressed(false, reason: "saveAlert", resumeDelay: 0.25)
            tarefaInterpretacao?.cancel()
            motor.desligar()
            textInputBridge.session = nil
            textInputBridge.excludedFramesInCRT.removeAll()
            textInputBridge.keyboardStartYInCRT = -1.0
        }
    }

    // MARK: - Área Central (Canvas Curvado com Caret SVG + Scrollbar Condicional vs Palco de Animações)

    @ViewBuilder
    private func canvasArea(metrics: RetroFrameMetrics) -> some View {
        if isShowingHybrid {
            GeometryReader { geo in
                let document = editorDocument
                let plans = activeStagePlans
                let spacings = cachedWordSpacings.count == plans.count
                    ? cachedWordSpacings
                    : MorphWordsCanvasView.computeWordSpacings(plans: plans)
                let caretState = scrollController.isFocused
                    ? document.caretState(at: scrollController.caretUTF16Offset)
                    : nil

                MorphEditableScrollContainer(
                    viewportSize: geo.size,
                    isKeyboardVisible: isVirtualKeyboardVisible
                ) {
                    MorphEditableWordsView(
                        document: document,
                        plans: plans,
                        wordSpacings: spacings,
                        activeWord: caretState?.activeWord,
                        insertion: caretState?.insertion,
                        isFocused: scrollController.isFocused,
                        revealDates: revealDates,
                        stageReferenceDate: stageReferenceDate,
                        maxAvailableWidth: max(180, geo.size.width - 56),
                        onActivateWord: ativarPalavra
                    )
                }
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named(CRTCoordinateSpace.name))
                } action: { frame in
                    if textInputBridge.editorFrameInCRT != frame {
                        textInputBridge.editorFrameInCRT = frame
                    }
                }
            }
        } else if isShowingEditor {
            ZStack(alignment: .trailing) {
                RetroTextCanvasView(
                    scrollController: scrollController,
                    metrics: metrics,
                    text: texto
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                RetroScrollbarView(
                    metrics: metrics,
                    controller: scrollController
                )
            }
            .animation(.easeInOut(duration: 0.18), value: scrollController.metrics.needsScroll)
        } else {
            GeometryReader { geo in
                let plans = activeStagePlans
                let spacings = cachedWordSpacings.count == plans.count
                    ? cachedWordSpacings
                    : MorphWordsCanvasView.computeWordSpacings(plans: plans)
                let layoutKey = cachedWordPlans.count == plans.count
                    ? cachedLayoutKey
                    : MorphWordsCanvasView.computeLayoutKey(plans: plans)

                MorphStageScrollContainer(
                    viewportSize: geo.size,
                    resetTrigger: stageReferenceDate,
                    onTap: voltarParaEdicao,
                    content: MorphWordsCanvasView(
                        plans: plans,
                        wordSpacings: spacings,
                        layoutKey: layoutKey,
                        scope: .wholePhrase,
                        selectedWordIndex: 0,
                        stageReferenceDate: stageReferenceDate,
                        isAndamentoPaused: false,
                        onWhiteCanvas: true,
                        maxAvailableWidth: max(180, geo.size.width - 56)
                    )
                    .equatable()
                )
            }
        }
    }

    // MARK: - Feedback Minimalista (Processamento e Aviso de Erro/Chave)

    @ViewBuilder
    private func statusOverlay(metrics: RetroFrameMetrics) -> some View {
        let scale = metrics.headerScale

        if interpretador.executando {
            RetroProcessingIndicator(scale: scale)
                .padding(.trailing, scrollController.metrics.needsScroll ? 58 * scale : 20 * scale)
                .padding(.bottom, 16 * scale)
                .transition(.opacity)
        } else if let erro = interpretador.erro ?? interpretador.indisponibilidade {
            HStack(spacing: 8 * scale) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 13 * scale, weight: .semibold))
                Text(erro)
                    .font(.system(size: 12 * scale, weight: .medium, design: .monospaced))
                    .lineLimit(2)
                Button("Ajustes") { abrirConfiguracoes() }
                    .font(.system(size: 12 * scale, weight: .bold, design: .monospaced))
                    .underline()
                    .crtHitAdjusted()
                    .buttonStyle(.plain)
            }
            .foregroundStyle(RetroTerminalStyle.ink)
            .padding(.horizontal, 12 * scale)
            .padding(.vertical, 8 * scale)
            .background(
                RoundedRectangle(cornerRadius: 10 * scale, style: .continuous)
                    .fill(Color(red: 238.0 / 255, green: 230.0 / 255, blue: 184.0 / 255).opacity(0.92))
                    .stroke(RetroTerminalStyle.ink.opacity(0.65), lineWidth: max(1.5, 2 * scale))
            )
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(CRTCoordinateSpace.name))
            } action: { frame in
                textInputBridge.setExcludedFrame(frame, for: "statusBanner")
            }
            .onDisappear {
                textInputBridge.setExcludedFrame(.zero, for: "statusBanner")
            }
            .padding(.horizontal, 20 * scale)
            .padding(.bottom, 14 * scale)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Sessão de Input, Navegação, Teclado e Execução da IA

    private func syncTextInputSession(metrics: RetroFrameMetrics) {
        if isTextInputActive && !isDismissingScreen {
            textInputBridge.session = CRTTextInputBridge.Session(
                text: $texto,
                metrics: metrics,
                scrollController: scrollController,
                focusRequestID: focusRequestID,
                useSystemKeyboard: false,
                isVirtualKeyboardVisible: isVirtualKeyboardVisible,
                allowsDirectHitTesting: !isShowingHybrid,
                onKeyboardDismissed: aoAbaixarTeclado
            )
        } else {
            textInputBridge.session = nil
        }
    }

    private func sairParaInicio() {
        isDismissingScreen = true
        suppressKeyboardTrigger = true
        tarefaInterpretacao?.cancel()
        motor.desligar()
        scrollController.resignFocus()
        textInputBridge.session = nil
        router.pop()
    }

    private func salvarArquivo() {
        guard hasText else {
            saveAlertMessage = "Digite um texto antes de salvar."
            return
        }

        let interpretation: SavedInterpretationState?
        if hasInterpretedCurrentText {
            if cachedWordPlans.count != wordTokens.count {
                recomputarScoresPorPalavra()
            }
            let plansToFreeze = activeStagePlans
            interpretation = SavedInterpretationState(
                interpretedText: trimmedText,
                phraseSeed: phraseSeed,
                modo: interpretador.lote.isEmpty ? modo : interpretador.modoDoLote,
                estrutura: interpretador.lote.isEmpty ? estrutura : interpretador.estruturaNoLote,
                comEvidencia: interpretador.lote.isEmpty ? comEvidencia : interpretador.evidenciaNoLote,
                deterministico: interpretador.lote.isEmpty ? deterministico : interpretador.deterministicoNoLote,
                provedor: interpretador.lote.isEmpty ? interpretador.provedor : interpretador.provedorDoLote,
                modelo: interpretador.lote.isEmpty ? interpretador.modeloAtual : interpretador.modeloDoLote,
                filtros: filtros,
                lote: interpretador.lote,
                frozenPlans: plansToFreeze.map(SavedWordPlan.init(plan:))
            )
        } else {
            interpretation = nil
        }

        let document = SavedMorphDocument(text: texto, interpretation: interpretation)
        do {
            let file = try savedFilesStore.save(document, updating: activeSavedFileID)
            activeSavedFileID = file.id
            savedStateFingerprint = currentSaveStateFingerprint
            saveAlertMessage = "\(file.displayTitle) salvo."
        } catch {
            saveAlertMessage = "Não foi possível salvar o arquivo: \(error.localizedDescription)"
        }
    }

    private func carregarArquivoSeNecessario() {
        guard !hasLoadedInitialFile, let activeSavedFileID else { return }
        hasLoadedInitialFile = true

        do {
            let document = try savedFilesStore.document(for: activeSavedFileID)
            texto = document.text

            let loadedTrimmed = document.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let saved = document.interpretation,
               saved.interpretedText == loadedTrimmed,
               (!saved.lote.isEmpty || !saved.frozenPlans.isEmpty) {
                modo = saved.modo
                estrutura = saved.estrutura
                comEvidencia = saved.comEvidencia
                deterministico = saved.deterministico
                filtros = saved.filtros
                phraseSeed = saved.phraseSeed

                if !saved.lote.isEmpty {
                    interpretador.restaurarLote(
                        lote: saved.lote,
                        textoDoLote: saved.interpretedText,
                        modo: saved.modo,
                        estrutura: saved.estrutura,
                        comEvidencia: saved.comEvidencia,
                        deterministico: saved.deterministico,
                        provedor: saved.provedor,
                        modelo: saved.modelo
                    )
                }

                let tokens = Self.tokens(from: document.text)
                let rebuilt = saved.frozenPlans.map { $0.toWordAnimationPlan() }
                if rebuilt.count == tokens.count && zip(rebuilt, tokens).allSatisfy({ $0.word == $1 }) {
                    frozenPlansContext = FrozenPlansContext(
                        trimmedText: loadedTrimmed,
                        filtros: saved.filtros,
                        phraseSeed: saved.phraseSeed,
                        loteIDs: saved.lote.map(\.id),
                        plans: rebuilt
                    )
                    aplicarPlanos(rebuilt)
                } else {
                    frozenPlansContext = nil
                    recomputarScoresPorPalavra()
                }

                stageReferenceDate = .now
                isEditingText = !hasInterpretedCurrentText
            } else {
                frozenPlansContext = nil
                isEditingText = true
            }

            savedStateFingerprint = currentSaveStateFingerprint
        } catch {
            saveAlertMessage = "Não foi possível abrir o arquivo: \(error.localizedDescription)"
        }
    }

    private func dispensarTecladoComProtecaoDeAudio() {
        guard scrollController.isFocused else { return }
        let dismiss = {
            scrollController.resignFocus()
        }
        // Protege tanto o `resignFirstResponder()` quanto a primeira inicialização da IA em texto novo ou salvo.
        if let tonePlayer {
            tonePlayer.duckAndPerform(hold: hasInterpretedCurrentText ? 0.35 : 0.55, action: dismiss)
        } else {
            dismiss()
        }
    }

    private func abrirConfiguracoes() {
        let openSheet = {
            suppressKeyboardTrigger = true
            scrollController.resignFocus()
            showingSettingsSheet = true
        }
        if let tonePlayer {
            tonePlayer.duckAndPerform(hold: 0.42, action: openSheet)
        } else {
            openSheet()
        }
    }

    private func voltarParaEdicao() {
        focusRequestID += 1
        withAnimation(.easeInOut(duration: 0.2)) {
            isEditingText = true
        }
    }

    /// Ponto único de disparo ao encerrar o teclado virtual interno na TV.
    private func aoAbaixarTeclado() {
        guard !isDismissingScreen, !suppressKeyboardTrigger, !showingSettingsSheet else { return }
        guard hasText else { return }

        if liveModeEnabled {
            motor.concluir()
            return
        }

        if hasInterpretedCurrentText {
            if cachedWordPlans.count != wordTokens.count {
                recomputarScoresPorPalavra()
            }
            withAnimation(.easeInOut(duration: 0.2)) {
                isEditingText = false
            }
            return
        }

        guard !interpretador.executando, interpretador.indisponibilidade == nil else { return }
        executarInterpretacao(repeticoes: 1)
    }

    private var activeStagePlans: [WordAnimationPlan] {
        let tokens = wordTokens
        if cachedWordPlans.count == tokens.count {
            return cachedWordPlans
        }
        return WordEffectResolver.resolvePhrase(
            tokens: tokens,
            scoresPerWord: Array(repeating: activeScores, count: tokens.count),
            phraseSeed: phraseSeed
        )
    }

    private func aplicarPlanos(_ plans: [WordAnimationPlan]) {
        cachedWordScores = plans.map(\.scores)
        cachedWordPlans = plans
        cachedWordSpacings = MorphWordsCanvasView.computeWordSpacings(plans: plans)
        cachedLayoutKey = MorphWordsCanvasView.computeLayoutKey(plans: plans)
    }

    private func recomputarScoresPorPalavra() {
        if hasRestoredFrozenPlansForCurrentText, let ctx = frozenPlansContext {
            aplicarPlanos(ctx.plans)
            return
        }
        frozenPlansContext = nil
        let tokens = wordTokens
        let scores: [ParameterScores]
        if liveModeEnabled {
            if liveUseRawReading,
               let raw = interpretador.rawLiveWordParameterScores(tokens: tokens,
                                                                  filtros: filtros) {
                scores = raw
            } else {
                scores = interpretador.liveWordParameterScores(tokens: tokens, filtros: filtros)
            }
        } else {
            scores = interpretador.wordParameterScores(tokens: tokens, filtros: filtros)
        }
        let plans = WordEffectResolver.resolvePhrase(
            tokens: tokens,
            scoresPerWord: scores,
            phraseSeed: phraseSeed
        )
        aplicarPlanos(plans)
    }

    private func atualizarDocumento() {
        let count = editorDocument.words.count
        if count > lastRevealedWordCount {
            let agora = Date()
            for index in lastRevealedWordCount..<count {
                revealDates[index] = agora
            }
        } else if count < lastRevealedWordCount {
            revealDates = revealDates.filter { $0.key < count }
        }
        lastRevealedWordCount = count
    }

    private func resetRevealDates() {
        let agora = Date()
        revealDates = Dictionary(uniqueKeysWithValues: editorDocument.words.map { ($0.wordIndex, agora) })
        lastRevealedWordCount = editorDocument.words.count
    }

    private func ativarPalavra(_ word: MorphEditorWord) {
        suppressKeyboardTrigger = false
        let terminal = word.text.last.map { ".!?…".contains($0) } ?? false
        let caret = terminal
            ? max(word.range.lowerBound, word.range.upperBound - 1)
            : word.range.upperBound
        scrollController.setCaret(utf16Offset: caret, focus: true)
    }

    private func iniciarModoAoVivoSeNecessario() {
        guard liveModeEnabled, hasText, !isDismissingScreen,
              interpretador.indisponibilidade == nil else {
            if motor.ativo { motor.desligar() }
            return
        }
        if motor.ativo {
            motor.textoMudou(texto)
        } else {
            motor.ligar(texto: texto)
        }
    }

    private func selecionarExemplo(_ novoTexto: String) {
        texto = novoTexto
        if liveModeEnabled {
            atualizarDocumento()
            motor.reiniciar(texto: novoTexto)
            resetRevealDates()
            recomputarScoresPorPalavra()
        } else {
            executarInterpretacao(repeticoes: 1)
        }
    }

    private func executarInterpretacao(repeticoes: Int) {
        guard hasText, interpretador.indisponibilidade == nil else { return }
        suppressKeyboardTrigger = true
        scrollController.resignFocus()
        suppressKeyboardTrigger = false
        tarefaInterpretacao?.cancel()

        let textoAlvo = texto
        tarefaInterpretacao = Task {
            await interpretador.rodar(
                texto: textoAlvo,
                repeticoes: repeticoes,
                modo: modo,
                estrutura: estrutura,
                comEvidencia: comEvidencia,
                deterministico: deterministico
            )
            await MainActor.run {
                if !interpretador.lote.isEmpty && !isDismissingScreen {
                    // Opção A: gera novo seed 1x por interpretação concluída e congela os planos fora dos 60fps.
                    frozenPlansContext = nil
                    phraseSeed = Int.random(in: 1...Int.max)
                    recomputarScoresPorPalavra()
                    stageReferenceDate = .now
                    withAnimation(.easeInOut(duration: 0.25)) {
                        isEditingText = false
                    }
                }
            }
        }
    }
}

// MARK: - Contêiner de Scroll Isolado (Mudanças de Scroll NÃO Reavaliam TextView nem MorphWordsCanvasView)

private struct MorphStageScrollContainer<Content: View>: View {
    let viewportSize: CGSize
    let resetTrigger: Date
    let onTap: () -> Void
    let content: Content

    @State private var scrollOffset: CGFloat = 0
    @State private var dragStartOffset: CGFloat? = nil
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        let maxScroll = max(0, contentHeight - viewportSize.height)
        let clampedOffset = min(maxScroll, max(0, scrollOffset))

        ZStack(alignment: .top) {
            Color.clear

            VStack(spacing: 24) {
                Spacer(minLength: max(24, viewportSize.height * 0.14))

                content
                    .padding(.horizontal, 28)
                    .padding(.vertical, 60)
                    .frame(maxWidth: .infinity, minHeight: viewportSize.height * 0.45)

                Spacer(minLength: 40)
            }
            .frame(minHeight: viewportSize.height)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                if abs(contentHeight - height) > 0.5 {
                    contentHeight = height
                }
            }
            .offset(y: -clampedOffset)
        }
        .frame(width: viewportSize.width, height: viewportSize.height, alignment: .top)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .gesture(
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    guard maxScroll > 0 else { return }
                    if dragStartOffset == nil {
                        dragStartOffset = clampedOffset
                    }
                    let base = dragStartOffset ?? 0
                    scrollOffset = min(maxScroll, max(0, base - value.translation.height))
                }
                .onEnded { _ in
                    dragStartOffset = nil
                }
        )
        .onChange(of: resetTrigger) { _, _ in
            scrollOffset = 0
            dragStartOffset = nil
        }
    }
}

#Preview {
    TextView()
        .environment(MorphRouter())
        .environment(CRTBarrelConfig())
        .environment(MorphKeyboardVisualConfig())
        .environment(CRTTextInputBridge())
        .environment(SavedFilesStore())
}
