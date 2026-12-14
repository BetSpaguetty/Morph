import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import SwiftUI
import UIKit

enum MorphVideoExportStyle: String, CaseIterable, Identifiable, Sendable {
    case withFrame
    case withoutFrame

    var id: String { rawValue }

    var title: String {
        switch self {
        case .withFrame: return "Com moldura"
        case .withoutFrame: return "Sem moldura"
        }
    }

    var subtitle: String {
        switch self {
        case .withFrame: return "TV retrô + filtro CRT"
        case .withoutFrame: return "Tela limpa 1:1"
        }
    }
}

struct MorphExportCRTVisual: Equatable, Sendable {
    let curvature: Double
    let vignetteStrength: Double
    let bezelShadowStrength: Double
    let glassGlareStrength: Double

    static let defaults = MorphExportCRTVisual(
        curvature: CRTBarrelConfig.defaultCurvature,
        vignetteStrength: CRTBarrelConfig.defaultVignetteStrength,
        bezelShadowStrength: CRTBarrelConfig.defaultBezelShadowStrength,
        glassGlareStrength: CRTBarrelConfig.defaultGlassGlareStrength
    )

    @MainActor
    init(config: CRTBarrelConfig?) {
        if let config {
            self.curvature = config.curvature
            self.vignetteStrength = config.vignetteStrength
            self.bezelShadowStrength = config.bezelShadowStrength
            self.glassGlareStrength = config.glassGlareStrength
        } else {
            self = .defaults
        }
    }

    init(
        curvature: Double,
        vignetteStrength: Double,
        bezelShadowStrength: Double,
        glassGlareStrength: Double
    ) {
        self.curvature = curvature
        self.vignetteStrength = vignetteStrength
        self.bezelShadowStrength = bezelShadowStrength
        self.glassGlareStrength = glassGlareStrength
    }
}

// MARK: - Palco Determinístico de Exportação (540×540 pt @2x = 1080×1080 px)

struct MorphVideoExportStageView: View {
    static let logicalSide: CGFloat = 540
    static let logicalSize = CGSize(width: logicalSide, height: logicalSide)

    private static let screenCenter = Color(red: 238.0 / 255, green: 230.0 / 255, blue: 184.0 / 255) // #EEE6B8
    private static let screenEdge = Color(red: 210.0 / 255, green: 194.0 / 255, blue: 122.0 / 255)   // #D2C27A

    let plans: [WordAnimationPlan]
    let wordSpacings: [CGFloat]
    let layoutKey: Int
    let elapsedTime: TimeInterval
    let style: MorphVideoExportStyle
    let crtVisual: MorphExportCRTVisual
    let contentScale: CGFloat

    static func safeContentSize(for style: MorphVideoExportStyle) -> CGSize {
        switch style {
        case .withFrame:
            let transform = CRTBarrelTransform(containerSize: logicalSize, curvature: CGFloat(CRTBarrelConfig.defaultCurvature))
            return CGSize(
                width: max(180, transform.openingRect.width - 56),
                height: max(180, transform.openingRect.height - 64)
            )
        case .withoutFrame:
            return CGSize(
                width: logicalSize.width - 84,
                height: logicalSize.height - 84
            )
        }
    }

    var body: some View {
        let safeSize = Self.safeContentSize(for: style)
        let clampedScale = max(0.08, min(1.0, contentScale))
        let virtualWidth = safeSize.width / clampedScale

        let wordsContent = MorphExportWordsBlock(
            plans: plans,
            wordSpacings: wordSpacings,
            layoutKey: layoutKey,
            elapsedTime: elapsedTime,
            maxAvailableWidth: virtualWidth
        )
        .frame(width: virtualWidth)
        .scaleEffect(clampedScale, anchor: .center)
        .frame(width: safeSize.width, height: safeSize.height, alignment: .center)

        Group {
            switch style {
            case .withFrame:
                let transform = CRTBarrelTransform(
                    containerSize: Self.logicalSize,
                    curvature: CGFloat(crtVisual.curvature)
                )
                ZStack {
                    Color.black

                    ZStack {
                        screenBackground
                        wordsContent
                            .frame(
                                width: transform.openingRect.width,
                                height: transform.openingRect.height,
                                alignment: .center
                            )
                    }
                    .frame(width: Self.logicalSide, height: Self.logicalSide)
                    .compositingGroup()
                    .layerEffect(
                        ShaderLibrary.crtScreenEffect(
                            .float2(transform.openingRect.minX, transform.openingRect.minY),
                            .float2(transform.openingRect.width, transform.openingRect.height),
                            .float(Float(transform.curvature)),
                            .float(Float(crtVisual.vignetteStrength)),
                            .float(Float(crtVisual.bezelShadowStrength)),
                            .float(Float(crtVisual.glassGlareStrength)),
                            .floatArray([0, 0, 0]),
                            .float4(0, 0, 1, 0),
                            .float4(0, 0, 0, 0),
                            .float4(-1, 0, 0, 0)
                        ),
                        maxSampleOffset: transform.maxSampleOffset
                    )

                    Image("borda_tv")
                        .resizable()
                        .frame(width: Self.logicalSide, height: Self.logicalSide)
                }

            case .withoutFrame:
                ZStack {
                    screenBackground
                    wordsContent
                }
            }
        }
        .frame(width: Self.logicalSide, height: Self.logicalSide)
        .clipped()
        .ignoresSafeArea()
    }

    private var screenBackground: some View {
        Rectangle()
            .fill(
                EllipticalGradient(
                    colors: [Self.screenCenter, Self.screenEdge],
                    center: .center,
                    startRadiusFraction: 0.09,
                    endRadiusFraction: 0.522
                )
            )
    }
}

private struct MorphExportWordsBlock: View {
    let plans: [WordAnimationPlan]
    let wordSpacings: [CGFloat]
    let layoutKey: Int
    let elapsedTime: TimeInterval
    let maxAvailableWidth: CGFloat

    var body: some View {
        MorphFlowLayout(
            lineSpacing: 30,
            wordSpacings: wordSpacings,
            layoutKey: layoutKey
        ) {
            ForEach(plans, id: \.wordIndex) { plan in
                MorphUnifiedWordView(
                    plan: plan,
                    elapsedTime: elapsedTime,
                    isSelectedInWordMode: false,
                    showWordSelectionHighlight: false,
                    onWhiteCanvas: true,
                    maxAvailableWidth: maxAvailableWidth
                )
            }
        }
        .padding(.vertical, 20)
    }
}

// MARK: - Exportador Offscreen (UIHostingController + drawHierarchy + AVAssetWriter, 1080×1080 @ 30fps, Mudo)

enum MorphVideoExportError: LocalizedError {
    case noActiveWindowScene
    case failedToStartWriter(String)
    case failedToCreatePixelBuffer
    case failedToRenderFrame
    case failedToFinishWriter(String)

    var errorDescription: String? {
        switch self {
        case .noActiveWindowScene:
            return "Não foi possível preparar a tela auxiliar de exportação."
        case .failedToStartWriter(let detail):
            return "Não foi possível iniciar o arquivo de vídeo (\(detail))."
        case .failedToCreatePixelBuffer:
            return "Não foi possível alocar memória para renderizar o vídeo."
        case .failedToRenderFrame:
            return "Falha ao renderizar um quadro do vídeo."
        case .failedToFinishWriter(let detail):
            return "Não foi possível finalizar o vídeo (\(detail))."
        }
    }
}

@MainActor
enum MorphVideoExporter {
    static let outputPixelSide: Int = 1080
    static let renderScale: CGFloat = 2.0
    static let framesPerSecond: Int32 = 30
    static let videoBitRate: Int = 8_000_000

    /// Planos de exemplo usados na prévia visual do pop-up de escolha ("Com moldura" vs "Sem moldura").
    static func makePlaceholderPlans() -> [WordAnimationPlan] {
        let tokens = ["O", "texto", "ganha", "vida"]
        var s0 = ParameterScores()
        var s1 = ParameterScores(); s1[.dominio] = 2; s1[.tom] = -2
        var s2 = ParameterScores(); s2[.calor] = 3; s2[.valencia] = 3
        var s3 = ParameterScores(); s3[.fluidez] = 3; s3[.dominio] = 2; s3[.luz] = 2
        s0[.tom] = -2
        return WordEffectResolver.resolvePhrase(
            tokens: tokens,
            scoresPerWord: [s0, s1, s2, s3],
            phraseSeed: 42
        )
    }

    /// Resolve os planos do documento salvo (Opção C congelada, lote da IA ou texto puro sem efeitos).
    static func resolvePlans(for document: SavedMorphDocument) -> [WordAnimationPlan] {
        let tokens = tokenize(document.text)
        let trimmed = document.text.trimmingCharacters(in: .whitespacesAndNewlines)

        if let saved = document.interpretation, saved.interpretedText == trimmed {
            if !saved.frozenPlans.isEmpty {
                let rebuilt = saved.frozenPlans.map { $0.toWordAnimationPlan() }
                if rebuilt.count == tokens.count && zip(rebuilt, tokens).allSatisfy({ $0.word == $1 }) {
                    return rebuilt
                }
            }
            if !saved.lote.isEmpty {
                let tempInterpretador = Interpretador()
                tempInterpretador.restaurarLote(
                    lote: saved.lote,
                    textoDoLote: saved.interpretedText,
                    modo: saved.modo,
                    estrutura: saved.estrutura,
                    comEvidencia: saved.comEvidencia,
                    deterministico: saved.deterministico,
                    provedor: saved.provedor,
                    modelo: saved.modelo
                )
                let scores = tempInterpretador.wordParameterScores(tokens: tokens, filtros: saved.filtros)
                return WordEffectResolver.resolvePhrase(
                    tokens: tokens,
                    scoresPerWord: scores,
                    phraseSeed: saved.phraseSeed
                )
            }
        }

        // Texto sem efeitos/interpretação: preserva aparência limpa sem disparar gatilhos artificiais.
        let neutralTypography = FontRegistrationManager.shared.resolveTypography(
            tomScore: 0,
            volumeScore: 0,
            dominioScore: 0
        )
        let neutralScores = ParameterScores()
        return tokens.enumerated().map { index, word in
            WordAnimationPlan(
                wordIndex: index,
                word: word,
                scores: neutralScores,
                typography: neutralTypography,
                staticStructure: nil,
                surface: nil,
                entrance: nil,
                continuous: nil,
                overlay: nil,
                speedMultiplier: 1.0,
                isEcoMode: false
            )
        }
    }

    /// Duração automática: maior duração de entrada + 4s a 8s de loop proporcional ao tamanho do texto.
    static func recommendedDuration(for plans: [WordAnimationPlan]) -> Double {
        let maxEntrance = plans.map(\.entranceTotalDuration).max() ?? 0
        let wordCount = max(1, plans.count)
        let progress = min(1.0, max(0.0, Double(wordCount - 3) / 22.0))
        let loopDuration = 4.0 + progress * 4.0
        return maxEntrance + loopDuration
    }

    static func sanitizedFileName(from title: String) -> String {
        let folded = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " _-"))
        let cleaned = String(folded.unicodeScalars.filter { allowed.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let limited = String(cleaned.prefix(40)).trimmingCharacters(in: .whitespacesAndNewlines)
        return limited.isEmpty ? "Morph" : limited
    }

    static func export(
        document: SavedMorphDocument,
        title: String,
        style: MorphVideoExportStyle,
        crtVisual: MorphExportCRTVisual,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws -> URL {
        guard let windowScene = activeWindowScene() else {
            throw MorphVideoExportError.noActiveWindowScene
        }

        let plans = resolvePlans(for: document)
        let wordSpacings = MorphWordsCanvasView.computeWordSpacings(plans: plans)
        let layoutKey = MorphWordsCanvasView.computeLayoutKey(plans: plans)
        let duration = recommendedDuration(for: plans)
        let totalFrames = max(1, Int((duration * Double(framesPerSecond)).rounded()))
        let safeSize = MorphVideoExportStageView.safeContentSize(for: style)

        // Janela auxiliar atrás da janela principal para permitir o passe GPU Metal sem aparecer na tela.
        let containerVC = UIViewController()
        containerVC.view.backgroundColor = .clear
        containerVC.view.clipsToBounds = false

        let offscreenWindow = UIWindow(windowScene: windowScene)
        offscreenWindow.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue - 100)
        offscreenWindow.isUserInteractionEnabled = false
        offscreenWindow.clipsToBounds = false
        offscreenWindow.backgroundColor = .clear
        offscreenWindow.rootViewController = containerVC
        offscreenWindow.isHidden = false

        defer {
            offscreenWindow.isHidden = true
            offscreenWindow.rootViewController = nil
        }

        let contentScale = computeFitScale(
            plans: plans,
            wordSpacings: wordSpacings,
            layoutKey: layoutKey,
            safeSize: safeSize,
            containerVC: containerVC
        )

        func makeStage(at elapsed: TimeInterval) -> MorphVideoExportStageView {
            MorphVideoExportStageView(
                plans: plans,
                wordSpacings: wordSpacings,
                layoutKey: layoutKey,
                elapsedTime: elapsed,
                style: style,
                crtVisual: crtVisual,
                contentScale: contentScale
            )
        }

        let hosting = UIHostingController(rootView: makeStage(at: 0))
        hosting.safeAreaRegions = []
        hosting.view.backgroundColor = .clear
        hosting.view.translatesAutoresizingMaskIntoConstraints = true
        hosting.view.autoresizingMask = []
        hosting.view.frame = CGRect(origin: .zero, size: MorphVideoExportStageView.logicalSize)

        containerVC.addChild(hosting)
        containerVC.view.addSubview(hosting.view)
        hosting.didMove(toParent: containerVC)
        hosting.view.setNeedsLayout()
        hosting.view.layoutIfNeeded()

        defer {
            hosting.willMove(toParent: nil)
            hosting.view.removeFromSuperview()
            hosting.removeFromParent()
        }

        let baseName = sanitizedFileName(from: title)
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(baseName)-\(UUID().uuidString.prefix(6)).mp4")
        try? FileManager.default.removeItem(at: outputURL)

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outputPixelSide,
            AVVideoHeightKey: outputPixelSide,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: videoBitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: Int(framesPerSecond)
            ]
        ]

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false

        let pixelBufferAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: outputPixelSide,
            kCVPixelBufferHeightKey as String: outputPixelSide,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferCGImageCompatibilityKey as String: true
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: pixelBufferAttrs
        )

        guard writer.canAdd(videoInput) else {
            throw MorphVideoExportError.failedToStartWriter("não foi possível adicionar trilha de vídeo")
        }
        writer.add(videoInput)

        guard writer.startWriting() else {
            let msg = writer.error?.localizedDescription ?? "erro desconhecido"
            throw MorphVideoExportError.failedToStartWriter(msg)
        }
        writer.startSession(atSourceTime: .zero)

        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = renderScale
        rendererFormat.opaque = true
        let imageRenderer = UIGraphicsImageRenderer(size: MorphVideoExportStageView.logicalSize, format: rendererFormat)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let targetBounds = CGRect(origin: .zero, size: MorphVideoExportStageView.logicalSize)
        let pixelRect = CGRect(x: 0, y: 0, width: outputPixelSide, height: outputPixelSide)

        do {
            for frameIndex in 0..<totalFrames {
                try Task.checkCancellation()

                while !videoInput.isReadyForMoreMediaData {
                    try Task.checkCancellation()
                    try await Task.sleep(for: .milliseconds(5))
                }

                let elapsed = Double(frameIndex) / Double(framesPerSecond)
                hosting.rootView = makeStage(at: elapsed)
                hosting.view.setNeedsLayout()
                hosting.view.layoutIfNeeded()

                let pixelBuffer = try capturePixelBuffer(
                    hostView: hosting.view,
                    targetBounds: targetBounds,
                    pixelRect: pixelRect,
                    imageRenderer: imageRenderer,
                    adaptor: adaptor,
                    colorSpace: colorSpace,
                    bitmapInfo: bitmapInfo
                )

                let presentationTime = CMTime(value: CMTimeValue(frameIndex), timescale: framesPerSecond)
                guard adaptor.append(pixelBuffer, withPresentationTime: presentationTime) else {
                    let msg = writer.error?.localizedDescription ?? "falha ao anexar quadro"
                    throw MorphVideoExportError.failedToFinishWriter(msg)
                }

                onProgress(Double(frameIndex + 1) / Double(totalFrames))
                await Task.yield()
            }

            videoInput.markAsFinished()
            await writer.finishWriting()

            guard writer.status == .completed else {
                let msg = writer.error?.localizedDescription ?? "status \(writer.status.rawValue)"
                throw MorphVideoExportError.failedToFinishWriter(msg)
            }
            return outputURL
        } catch {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
    }

    // MARK: - Helpers Internos

    private static func tokenize(_ text: String) -> [String] {
        let split = text
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .map(String.init)
            .filter { !$0.isEmpty }
        return split.isEmpty ? ["Morph"] : split
    }

    private static func activeWindowScene() -> UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    /// Calcula a maior escala (≤ 1.0) em que o texto inteiro cabe na área segura usando largura virtual proporcional.
    private static func computeFitScale(
        plans: [WordAnimationPlan],
        wordSpacings: [CGFloat],
        layoutKey: Int,
        safeSize: CGSize,
        containerVC: UIViewController
    ) -> CGFloat {
        let probe = UIHostingController(
            rootView: MorphExportWordsBlock(
                plans: plans,
                wordSpacings: wordSpacings,
                layoutKey: layoutKey,
                elapsedTime: 10.0,
                maxAvailableWidth: safeSize.width
            )
        )
        probe.safeAreaRegions = []
        probe.view.backgroundColor = .clear
        containerVC.addChild(probe)
        containerVC.view.addSubview(probe.view)
        probe.didMove(toParent: containerVC)
        defer {
            probe.willMove(toParent: nil)
            probe.view.removeFromSuperview()
            probe.removeFromParent()
        }

        func measureHeight(atScale scale: CGFloat) -> CGFloat {
            let virtualW = safeSize.width / max(0.08, scale)
            probe.rootView = MorphExportWordsBlock(
                plans: plans,
                wordSpacings: wordSpacings,
                layoutKey: layoutKey,
                elapsedTime: 10.0,
                maxAvailableWidth: virtualW
            )
            probe.view.setNeedsLayout()
            let measured = probe.sizeThatFits(in: CGSize(width: virtualW, height: .greatestFiniteMagnitude))
            return measured.height
        }

        let heightAtFull = measureHeight(atScale: 1.0)
        if heightAtFull <= safeSize.height {
            return 1.0
        }

        var low: CGFloat = 0.14
        var high: CGFloat = 1.0
        var best: CGFloat = low

        for _ in 0..<7 {
            let mid = (low + high) * 0.5
            let h = measureHeight(atScale: mid)
            if h * mid <= safeSize.height {
                best = mid
                low = mid
            } else {
                high = mid
            }
        }

        let finalHeight = measureHeight(atScale: best)
        if finalHeight * best > safeSize.height && finalHeight > 0 {
            best = max(0.08, min(best, safeSize.height / finalHeight))
        }
        return best
    }

    private static func capturePixelBuffer(
        hostView: UIView,
        targetBounds: CGRect,
        pixelRect: CGRect,
        imageRenderer: UIGraphicsImageRenderer,
        adaptor: AVAssetWriterInputPixelBufferAdaptor,
        colorSpace: CGColorSpace,
        bitmapInfo: UInt32
    ) throws -> CVPixelBuffer {
        guard let pool = adaptor.pixelBufferPool else {
            throw MorphVideoExportError.failedToCreatePixelBuffer
        }

        var bufferOut: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &bufferOut)
        guard status == kCVReturnSuccess, let pixelBuffer = bufferOut else {
            throw MorphVideoExportError.failedToCreatePixelBuffer
        }

        var renderedOK = false
        autoreleasepool {
            let image = imageRenderer.image { _ in
                _ = hostView.drawHierarchy(in: targetBounds, afterScreenUpdates: true)
            }
            guard let cgImage = image.cgImage else { return }

            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

            guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer),
                  let ctx = CGContext(
                      data: baseAddress,
                      width: outputPixelSide,
                      height: outputPixelSide,
                      bitsPerComponent: 8,
                      bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return
            }

            ctx.interpolationQuality = .high
            ctx.draw(cgImage, in: pixelRect)
            renderedOK = true
        }

        guard renderedOK else {
            throw MorphVideoExportError.failedToRenderFrame
        }
        return pixelBuffer
    }
}

#if DEBUG
extension MorphVideoExporter {
    static func runSelfCheck() {
        // 1. Texto sem efeitos deve gerar planos neutros válidos sem gatilhos artificiais
        let plainDoc = SavedMorphDocument(text: "Coração fogo texto puro", interpretation: nil)
        let plainPlans = resolvePlans(for: plainDoc)
        assert(plainPlans.count == 4, "Texto sem interpretação deve gerar 1 plano por palavra")
        assert(plainPlans.allSatisfy { $0.allActiveSlots.isEmpty }, "Texto sem efeitos não deve receber efeitos artificiais")

        // 2. Duração automática escala entre ~4s e ~8s + entrada
        let shortDuration = recommendedDuration(for: plainPlans)
        assert(shortDuration >= 4.0 && shortDuration <= 4.5, "Texto curto sem entrada deve durar ~4s")

        let longWords = (1...30).map { "palavra\($0)" }.joined(separator: " ")
        let longPlans = resolvePlans(for: SavedMorphDocument(text: longWords, interpretation: nil))
        let longDuration = recommendedDuration(for: longPlans)
        assert(abs(longDuration - 8.0) < 0.01, "Texto longo sem entrada deve atingir teto de 8s de loop")

        let animatedPlans = makePlaceholderPlans()
        let animatedDuration = recommendedDuration(for: animatedPlans)
        let maxEntrance = animatedPlans.map(\.entranceTotalDuration).max() ?? 0
        assert(animatedDuration >= maxEntrance + 4.0, "Duração deve somar entranceTotalDuration ao loop")

        // 3. Sanitização de nome de arquivo para exportação .mp4
        assert(sanitizedFileName(from: "a/b:c\nd") == "a-b-c d", "Caracteres inválidos de caminho devem ser sanitizados")
        assert(sanitizedFileName(from: "   ") == "Morph", "Título vazio deve usar fallback seguro")
    }
}
#endif
