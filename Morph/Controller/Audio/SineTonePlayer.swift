import AVFoundation
import Observation
import OSLog

private nonisolated let audioLog = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "Morph",
    category: "SineToneAudio"
)

// MARK: - Gerador de WAV PCM 16-bit Mono Perfeitamente Sem Emendas (130 ciclos exatos em 1,0 s)

private nonisolated enum SeamlessSineWaveBuilder {
    static let sampleRate: Int = 48_000
    static let frequency: Double = 130.0
    /// Pico normalizado dentro do WAV para máxima relação sinal-ruído (>94 dB em 16-bit);
    /// o volume final sutil é controlado em ponto flutuante por `AVAudioPlayer.setVolume(_:fadeDuration:)`.
    static let wavPeakAmplitude: Double = 0.80

    static func makeOneSecondMonoWAV() -> Data {
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let frameCount = sampleRate // 1.0 s exato -> 130.0 ciclos inteiros em 48 kHz (zero emenda no loop)
        let bytesPerSample = Int(bitsPerSample / 8)
        let dataByteCount = UInt32(frameCount * Int(channels) * bytesPerSample)
        let riffChunkSize = 36 + dataByteCount
        let byteRate = UInt32(sampleRate * Int(channels) * bytesPerSample)
        let blockAlign = UInt16(Int(channels) * bytesPerSample)

        var data = Data(capacity: 44 + Int(dataByteCount))
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        appendLE(&data, riffChunkSize)
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        appendLE(&data, UInt32(16))                       // PCM chunk size
        appendLE(&data, UInt16(1))                        // Linear PCM
        appendLE(&data, channels)
        appendLE(&data, UInt32(sampleRate))
        appendLE(&data, byteRate)
        appendLE(&data, blockAlign)
        appendLE(&data, bitsPerSample)
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        appendLE(&data, dataByteCount)

        let scale = wavPeakAmplitude * Double(Int16.max)
        let phaseStep = 2.0 * Double.pi * frequency / Double(sampleRate)
        for frame in 0..<frameCount {
            let value = sin(phaseStep * Double(frame)) * scale
            let sample = Int16(max(Double(Int16.min), min(Double(Int16.max), value.rounded())))
            appendLE(&data, sample)
        }
        return data
    }

    private static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}

// MARK: - Reprodutor Senoidal via AVAudioPlayer (Buffering Profundo no mediaserverd + Ducking em Transições)

@MainActor
@Observable
final class SineTonePlayer {
    nonisolated struct HealthSnapshot: Equatable, Sendable {
        var isRunning: Bool = false
        var activeBufferMs: Double = 0
        var sampleRateHz: Double = Double(SeamlessSineWaveBuilder.sampleRate)
        var protectedTransitionsCount: Int = 0
        var recoveryCount: Int = 0
    }

    /// Volume efetivo sutil: 0.80 (WAV) × 0.05 (volume mono) = 0.040 mono (~0.028/canal após pan law -3 dB).
    private nonisolated static let targetVolume: Float = 0.05
    private nonisolated static let preferredBufferSeconds: TimeInterval = 0.050
    private nonisolated static let startFadeSeconds: TimeInterval = 0.08
    private nonisolated static let stopFadeSeconds: TimeInterval = 0.03
    private nonisolated static let duckFadeOutSeconds: TimeInterval = 0.025
    private nonisolated static let duckActionLeadSeconds: TimeInterval = 0.032
    private nonisolated static let duckFadeInSeconds: TimeInterval = 0.22

    private(set) var health = HealthSnapshot()

    @ObservationIgnored private let audioQueue = DispatchQueue(label: "morph.audio.sineTone", qos: .userInitiated)
    @ObservationIgnored private let core = AudioCore()
    @ObservationIgnored private nonisolated(unsafe) var notificationTokens: [NSObjectProtocol] = []
    @ObservationIgnored private var desiredByApp = false
    @ObservationIgnored private var suppressionReasons: Set<String> = []
    @ObservationIgnored private var pendingResumeTask: Task<Void, Never>?

    init() {
        registerNotifications()
    }

    deinit {
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        let core = self.core
        audioQueue.async {
            core.teardownImmediately(deactivateSession: false)
        }
    }

    func start() {
        desiredByApp = true
        applyEffectivePlaybackState()
    }

    func stop() {
        desiredByApp = false
        applyEffectivePlaybackState()
    }

    /// Silencia o tom enquanto um fluxo específico (ex.: tela de arquivos/exportação) estiver ativo,
    /// sem sobrescrever a preferência do usuário nem conflitar com mudanças de `scenePhase`.
    func setSuppressed(_ suppressed: Bool, reason: String, resumeDelay: TimeInterval = 0) {
        if suppressed {
            suppressionReasons.insert(reason)
        } else {
            suppressionReasons.remove(reason)
        }
        applyEffectivePlaybackState(resumeDelay: suppressed ? 0 : resumeDelay)
    }

    private func applyEffectivePlaybackState(resumeDelay: TimeInterval = 0) {
        pendingResumeTask?.cancel()
        pendingResumeTask = nil

        let shouldPlay = desiredByApp && suppressionReasons.isEmpty
        if shouldPlay {
            if resumeDelay > 0 {
                let delayMs = Int((resumeDelay * 1000.0).rounded())
                pendingResumeTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    guard !Task.isCancelled, let self, self.desiredByApp, self.suppressionReasons.isEmpty else { return }
                    self.startAudioCore()
                }
            } else {
                startAudioCore()
            }
        } else {
            stopAudioCore()
        }
    }

    private func startAudioCore() {
        let core = self.core
        audioQueue.async { [weak self] in
            let snap = core.startOrResume()
            Task { @MainActor [weak self] in
                self?.health = snap
            }
        }
    }

    private func stopAudioCore() {
        let core = self.core
        let queue = self.audioQueue
        queue.async { [weak self] in
            let stopGen = core.beginFadeOut()
            queue.asyncAfter(deadline: .now() + SineTonePlayer.stopFadeSeconds + 0.015) { [weak self] in
                let snap = core.completeStopIfMatching(generation: stopGen)
                Task { @MainActor [weak self] in
                    self?.health = snap
                }
            }
        }
    }

    /// Atenua o som suavemente para 0 em 25 ms antes de uma transição fria de UIKit/XPC
    /// (Create, subir/descer teclado, abrir arquivo salvo/Ajustes), executa a ação já em silêncio
    /// e retorna suavemente após a janela de assentamento — eliminando chiados de hardware/mediaserverd.
    func duckAndPerform(hold: TimeInterval = 0.40, action: @escaping () -> Void) {
        guard health.isRunning else {
            action()
            return
        }

        let core = self.core
        let queue = self.audioQueue
        let clampedHold = max(0.12, hold)

        queue.async { [weak self] in
            guard let (duckGen, snap) = core.beginDuck() else { return }
            Task { @MainActor [weak self] in
                self?.health = snap
            }
            queue.asyncAfter(deadline: .now() + SineTonePlayer.duckFadeOutSeconds + clampedHold) { [weak self] in
                let restored = core.endDuckIfMatching(generation: duckGen)
                Task { @MainActor [weak self] in
                    self?.health = restored
                }
            }
        }

        let leadMs = Int((Self.duckActionLeadSeconds * 1000.0).rounded())
        Task {
            try? await Task.sleep(for: .milliseconds(leadMs))
            action()
        }
    }

    func refreshHealth() {
        let core = self.core
        audioQueue.async { [weak self] in
            let snap = core.currentSnapshot()
            Task { @MainActor [weak self] in
                self?.health = snap
            }
        }
    }

    // MARK: - Observadores de Interrupção / Rota / Reset do mediaserverd

    private func registerNotifications() {
        let center = NotificationCenter.default
        let core = self.core
        let queue = self.audioQueue

        #if os(iOS)
        notificationTokens.append(
            center.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                queue: nil
            ) { [weak self] note in
                let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
                queue.async { [weak self] in
                    let snap = core.handleInterruption(typeRaw: typeRaw, optionsRaw: optionsRaw)
                    Task { @MainActor [weak self] in
                        self?.health = snap
                    }
                }
            }
        )

        notificationTokens.append(
            center.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: AVAudioSession.sharedInstance(),
                queue: nil
            ) { [weak self] _ in
                queue.async { [weak self] in
                    let snap = core.handleRouteChange()
                    Task { @MainActor [weak self] in
                        self?.health = snap
                    }
                }
            }
        )

        notificationTokens.append(
            center.addObserver(
                forName: AVAudioSession.mediaServicesWereResetNotification,
                object: AVAudioSession.sharedInstance(),
                queue: nil
            ) { [weak self] _ in
                queue.async { [weak self] in
                    let snap = core.handleMediaServicesReset()
                    Task { @MainActor [weak self] in
                        self?.health = snap
                    }
                }
            }
        )
        #endif
    }

    // MARK: - Núcleo Serializado em `audioQueue` (Zero Código Real-Time na Thread de Áudio do App)

    private nonisolated final class AudioCore: @unchecked Sendable {
        private var seamlessWavData: Data?
        private var player: AVAudioPlayer?
        private var isDesiredRunning = false
        private var isInterrupted = false
        private var lifecycleGeneration: Int = 0
        private var duckGeneration: Int = 0
        private var activeBufferMs: Double = 0
        private var protectedTransitionsCount: Int = 0
        private var recoveryCount: Int = 0

        func startOrResume() -> HealthSnapshot {
            isDesiredRunning = true
            isInterrupted = false
            lifecycleGeneration &+= 1
            duckGeneration &+= 1

            if let player, player.isPlaying {
                player.setVolume(SineTonePlayer.targetVolume, fadeDuration: SineTonePlayer.startFadeSeconds)
                return currentSnapshot()
            }

            rebuildAndStartPlayer()
            return currentSnapshot()
        }

        func beginFadeOut() -> Int {
            isDesiredRunning = false
            isInterrupted = false
            lifecycleGeneration &+= 1
            duckGeneration &+= 1
            player?.setVolume(0, fadeDuration: SineTonePlayer.stopFadeSeconds)
            return lifecycleGeneration
        }

        func completeStopIfMatching(generation expectedGen: Int) -> HealthSnapshot {
            guard lifecycleGeneration == expectedGen, !isDesiredRunning else {
                return currentSnapshot()
            }
            teardownImmediately(deactivateSession: true)
            return currentSnapshot()
        }

        func beginDuck() -> (Int, HealthSnapshot)? {
            guard isDesiredRunning, !isInterrupted, let player, player.isPlaying else { return nil }
            duckGeneration &+= 1
            protectedTransitionsCount += 1
            player.setVolume(0, fadeDuration: SineTonePlayer.duckFadeOutSeconds)
            return (duckGeneration, currentSnapshot())
        }

        func endDuckIfMatching(generation expectedDuckGen: Int) -> HealthSnapshot {
            guard duckGeneration == expectedDuckGen, isDesiredRunning, !isInterrupted else {
                return currentSnapshot()
            }
            if let player, player.isPlaying {
                player.setVolume(SineTonePlayer.targetVolume, fadeDuration: SineTonePlayer.duckFadeInSeconds)
            } else {
                recoveryCount += 1
                rebuildAndStartPlayer()
            }
            return currentSnapshot()
        }

        func handleInterruption(typeRaw: UInt?, optionsRaw: UInt?) -> HealthSnapshot {
            #if os(iOS)
            guard let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else {
                return currentSnapshot()
            }
            switch type {
            case .began:
                isInterrupted = true
                duckGeneration &+= 1
                player?.setVolume(0, fadeDuration: 0.02)
                player?.pause()
                audioLog.notice("Sessão de áudio interrompida; tom pausado suavemente.")
            case .ended:
                isInterrupted = false
                let shouldResume = optionsRaw.map { AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) } ?? true
                if isDesiredRunning && shouldResume {
                    recoveryCount += 1
                    rebuildAndStartPlayer()
                }
            @unknown default:
                break
            }
            #endif
            return currentSnapshot()
        }

        func handleRouteChange() -> HealthSnapshot {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            activeBufferMs = session.ioBufferDuration * 1000.0
            if isDesiredRunning && !isInterrupted && (player?.isPlaying != true) {
                recoveryCount += 1
                rebuildAndStartPlayer()
            }
            #endif
            return currentSnapshot()
        }

        func handleMediaServicesReset() -> HealthSnapshot {
            teardownImmediately(deactivateSession: false)
            guard isDesiredRunning else { return currentSnapshot() }
            recoveryCount += 1
            audioLog.notice("mediaserverd reiniciado; recriando AVAudioPlayer.")
            rebuildAndStartPlayer()
            return currentSnapshot()
        }

        func currentSnapshot() -> HealthSnapshot {
            HealthSnapshot(
                isRunning: (player?.isPlaying ?? false) && isDesiredRunning,
                activeBufferMs: activeBufferMs,
                sampleRateHz: Double(SeamlessSineWaveBuilder.sampleRate),
                protectedTransitionsCount: protectedTransitionsCount,
                recoveryCount: recoveryCount
            )
        }

        func teardownImmediately(deactivateSession: Bool) {
            player?.stop()
            player = nil

            #if os(iOS)
            if deactivateSession {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
            #endif
        }

        private func rebuildAndStartPlayer() {
            teardownImmediately(deactivateSession: false)

            do {
                #if os(iOS)
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                try? session.setPreferredIOBufferDuration(SineTonePlayer.preferredBufferSeconds)
                try session.setActive(true)
                try? session.setPreferredIOBufferDuration(SineTonePlayer.preferredBufferSeconds)
                activeBufferMs = session.ioBufferDuration * 1000.0
                #else
                activeBufferMs = SineTonePlayer.preferredBufferSeconds * 1000.0
                #endif

                let wavData: Data
                if let cached = seamlessWavData {
                    wavData = cached
                } else {
                    let generated = SeamlessSineWaveBuilder.makeOneSecondMonoWAV()
                    seamlessWavData = generated
                    wavData = generated
                }

                let newPlayer = try AVAudioPlayer(data: wavData, fileTypeHint: AVFileType.wav.rawValue)
                newPlayer.numberOfLoops = -1
                newPlayer.volume = 0
                newPlayer.prepareToPlay()
                newPlayer.play()
                newPlayer.setVolume(SineTonePlayer.targetVolume, fadeDuration: SineTonePlayer.startFadeSeconds)

                player = newPlayer
                audioLog.info(
                    "AVAudioPlayer 130 Hz mono ativo (buffer: \(self.activeBufferMs, format: .fixed(precision: 1)) ms, volume: \(SineTonePlayer.targetVolume, format: .fixed(precision: 3)))."
                )
            } catch {
                audioLog.error("Falha ao iniciar AVAudioPlayer 130 Hz: \(error.localizedDescription, privacy: .public)")
                teardownImmediately(deactivateSession: false)
            }
        }
    }

    // MARK: - Auto-verificação do Loop WAV Sem Emendas (DEBUG)

    #if DEBUG
    nonisolated static func runSelfCheck() {
        let wav = SeamlessSineWaveBuilder.makeOneSecondMonoWAV()
        let expectedBytes = 44 + SeamlessSineWaveBuilder.sampleRate * 2
        assert(wav.count == expectedBytes, "Tamanho do WAV inválido: \(wav.count)")
        assert(String(decoding: wav[0..<4], as: UTF8.self) == "RIFF")
        assert(String(decoding: wav[8..<12], as: UTF8.self) == "WAVE")

        func sample(at index: Int) -> Int16 {
            let offset = 44 + index * 2
            let lo = UInt16(wav[offset])
            let hi = UInt16(wav[offset + 1]) << 8
            return Int16(bitPattern: lo | hi)
        }

        // Início em zero e simetria exata na emenda do último frame para o frame 0 (zero estalo no loop)
        let s0 = sample(at: 0)
        let s1 = sample(at: 1)
        let sLast = sample(at: SeamlessSineWaveBuilder.sampleRate - 1)
        assert(s0 == 0, "Primeira amostra deve iniciar em zero")
        assert(abs(Int(sLast) + Int(s1)) <= 1, "Emenda de loop deve ser perfeitamente simétrica (sLast=\(sLast), s1=\(s1))")

        let loaded = try? AVAudioPlayer(data: wav, fileTypeHint: AVFileType.wav.rawValue)
        assert(loaded != nil, "AVAudioPlayer deve aceitar o WAV gerado em memória")
        if let loaded {
            assert(abs(loaded.duration - 1.0) < 0.01, "Duração do loop deve ser exatamente 1.0 s")
            assert(loaded.numberOfChannels == 1, "WAV deve ser mono (1 canal)")
        }
    }
    #endif
}
