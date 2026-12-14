import SwiftUI

struct FilesView: View {
    @Environment(MorphRouter.self) private var router
    @Environment(SavedFilesStore.self) private var savedFilesStore
    @Environment(CRTBarrelConfig.self) private var crtConfig: CRTBarrelConfig?
    @Environment(SineTonePlayer.self) private var tonePlayer: SineTonePlayer?

    @State private var scrollOffset: CGFloat = 0
    @State private var dragStartOffset: CGFloat? = nil
    @State private var viewportHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var filePendingRename: SavedMorphFile? = nil
    @State private var renameDraft: String = ""
    @State private var filePendingDeletion: SavedMorphFile? = nil
    @State private var filePendingExport: SavedMorphFile? = nil
    @State private var exportProgress: Double? = nil
    @State private var exportingTitle: String = ""
    @State private var exportTask: Task<Void, Never>? = nil
    @State private var exportedVideo: ExportedVideoShareItem? = nil
    @State private var lastExportedURL: URL? = nil
    @State private var fileErrorMessage: String? = nil

    private struct ExportedVideoShareItem: Identifiable {
        let id = UUID()
        let url: URL
    }

    private static let rowSpacingBase: CGFloat = 8
    private static let actionButtonWidthBase: CGFloat = 32
    private static let actionsSpacingBase: CGFloat = 2
    private static var trailingActionsWidthBase: CGFloat {
        rowSpacingBase + actionButtonWidthBase * 3 + actionsSpacingBase * 2
    }

    var body: some View {
        GeometryReader { geometry in
            let metrics = RetroFrameMetrics(containerSize: geometry.size)

            ZStack {
                VStack(spacing: 0) {
                    header(metrics: metrics)
                        .zIndex(1)

                    savedFilesList(metrics: metrics)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if let progress = exportProgress {
                    exportProgressOverlay(progress: progress, scale: metrics.headerScale)
                        .zIndex(2)
                        .transition(.opacity)
                }
            }
            .clipShape(RoundedRectangle(cornerSize: metrics.cornerSize, style: .circular))
            .overlay {
                RetroFolderFrameShape()
                    .stroke(
                        RetroTerminalStyle.ink,
                        style: StrokeStyle(
                            lineWidth: metrics.lineWidth,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, metrics.horizontalOuterPadding)
            .padding(.vertical, metrics.verticalOuterPadding)
        }
        .sheet(item: $filePendingExport) { file in
            VideoExportOptionsSheet(
                fileTitle: file.displayTitle,
                crtVisual: MorphExportCRTVisual(config: crtConfig),
                onCancel: {
                    filePendingExport = nil
                },
                onConfirm: { style in
                    filePendingExport = nil
                    iniciarExportacao(file, style: style)
                }
            )
        }
        .sheet(item: $exportedVideo, onDismiss: limparVideoTemporario) { item in
            ActivityShareSheet(items: [item.url])
                .ignoresSafeArea()
        }
        .alert("Renomear arquivo", isPresented: Binding(
            get: { filePendingRename != nil },
            set: { if !$0 { filePendingRename = nil } }
        )) {
            TextField("Nome do arquivo", text: $renameDraft)
            Button("Salvar") {
                if let file = filePendingRename {
                    confirmarRenomeacao(file)
                }
            }
            Button("Cancelar", role: .cancel) {
                filePendingRename = nil
            }
        } message: {
            Text("Digite o novo nome para o arquivo.")
        }
        .alert("Excluir arquivo?", isPresented: Binding(
            get: { filePendingDeletion != nil },
            set: { if !$0 { filePendingDeletion = nil } }
        )) {
            Button("Excluir", role: .destructive) {
                if let file = filePendingDeletion {
                    confirmarExclusao(file)
                }
            }
            Button("Cancelar", role: .cancel) {
                filePendingDeletion = nil
            }
        } message: {
            Text("Deseja excluir \(filePendingDeletion?.displayTitle ?? "")? Esta ação não pode ser desfeita.")
        }
        .alert("Arquivo", isPresented: Binding(
            get: { fileErrorMessage != nil },
            set: { if !$0 { fileErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { fileErrorMessage = nil }
        } message: {
            Text(fileErrorMessage ?? "")
        }
        .onAppear {
            savedFilesStore.reload()
            scrollOffset = 0
            dragStartOffset = nil
        }
        .onDisappear {
            cancelarExportacao()
            limparVideoTemporario()
        }
    }

    private func header(metrics: RetroFrameMetrics) -> some View {
        let scale = metrics.headerScale
        let iconSize = 20 * scale
        let buttonPadX = 6 * scale

        return HStack(spacing: 8 * scale) {
            Button {
                router.popToRoot()
            } label: {
                Image(systemName: "arrow.backward.circle")
                    .font(.system(size: iconSize, weight: .semibold))
                    .frame(width: iconSize, height: iconSize)
                    .padding(.horizontal, buttonPadX)
                    .frame(height: metrics.headerHeight)
                    .contentShape(Rectangle())
                    .crtHitAdjusted()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Voltar ao início")

            Text("SAVED")
                .font(FontRegistrationManager.chicago(size: 32 * scale).bold())
                .tracking(1.2 * scale)
                .foregroundStyle(RetroTerminalStyle.ink)

            Spacer(minLength: 12 * scale)

            HStack(spacing: 10 * scale) {
                DeviceClockView(scale: scale)
                DeviceBatteryView(scale: scale)
            }
        }
        .padding(.leading, max(0, metrics.headerContentInsetX - buttonPadX))
        .padding(.trailing, metrics.headerContentInsetX)
        .frame(height: metrics.headerHeight)
        .padding(.top, 20 * metrics.headerScale)
    }

    private func savedFilesList(metrics: RetroFrameMetrics) -> some View {
        let maxScroll = max(0, contentHeight - viewportHeight)
        let clampedOffset = min(maxScroll, max(0, scrollOffset))

        return VStack(spacing: 0) {
            HStack {
                Text("Name")
                    .font(FontRegistrationManager.chicago(size: 24 * metrics.headerScale).bold())
                Spacer()
                Text("date")
                    .font(FontRegistrationManager.chicago(size: 24 * metrics.headerScale).bold())
                    .padding(.trailing, Self.trailingActionsWidthBase * metrics.headerScale)
            }
            .foregroundStyle(RetroTerminalStyle.ink)
            .padding(.leading, 6 * metrics.headerScale)
            .padding(.bottom, 10 * metrics.headerScale)

            separator

            ZStack(alignment: .top) {
                Color.clear

                VStack(spacing: 0) {
                    if savedFilesStore.files.isEmpty {
                        Text("No saved files found")
                            .font(FontRegistrationManager.chicago(size: 13 * metrics.headerScale))
                            .foregroundStyle(RetroTerminalStyle.ink.opacity(0.75))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 6 * metrics.headerScale)
                    } else {
                        ForEach(savedFilesStore.files) { file in
                            SavedFileRow(
                                file: file,
                                scale: metrics.headerScale,
                                rowSpacing: Self.rowSpacingBase * metrics.headerScale,
                                actionButtonWidth: Self.actionButtonWidthBase * metrics.headerScale,
                                actionsSpacing: Self.actionsSpacingBase * metrics.headerScale,
                                onSelect: {
                                    guard exportProgress == nil else { return }
                                    let openFile = {
                                        guard router.current == .files else { return }
                                        router.push(.editor(fileID: file.id))
                                    }
                                    if let tonePlayer {
                                        tonePlayer.duckAndPerform(hold: 0.40, action: openFile)
                                    } else {
                                        openFile()
                                    }
                                },
                                onShare: {
                                    guard exportProgress == nil else { return }
                                    let openExport = {
                                        filePendingExport = file
                                    }
                                    if let tonePlayer {
                                        tonePlayer.duckAndPerform(hold: 0.38, action: openExport)
                                    } else {
                                        openExport()
                                    }
                                },
                                onRename: {
                                    guard exportProgress == nil else { return }
                                    let startRename = {
                                        renameDraft = file.displayTitle
                                        filePendingRename = file
                                    }
                                    if let tonePlayer {
                                        tonePlayer.duckAndPerform(hold: 0.42, action: startRename)
                                    } else {
                                        startRename()
                                    }
                                },
                                onDelete: {
                                    guard exportProgress == nil else { return }
                                    filePendingDeletion = file
                                }
                            )
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    if abs(contentHeight - height) > 0.5 {
                        contentHeight = height
                        let nextMaxScroll = max(0, height - viewportHeight)
                        if scrollOffset > nextMaxScroll {
                            scrollOffset = nextMaxScroll
                        }
                    }
                }
                .offset(y: -clampedOffset)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                if abs(viewportHeight - height) > 0.5 {
                    viewportHeight = height
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8)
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
        }
        .padding(.horizontal, metrics.headerContentInsetX)
        .padding(.top, 14 * metrics.headerScale)
        .padding(.bottom, 18 * metrics.headerScale)
    }

    private var separator: some View {
        Rectangle()
            .fill(RetroTerminalStyle.ink.opacity(0.48))
            .frame(height: 1.5)
    }

    private func exportProgressOverlay(progress: Double, scale: CGFloat) -> some View {
        ZStack {
            Color.black.opacity(0.24)
                .contentShape(Rectangle())

            VStack(spacing: 12 * scale) {
                Text("Gerando vídeo… \(Int((min(1, max(0, progress)) * 100).rounded()))%")
                    .font(FontRegistrationManager.chicago(size: 16 * scale).bold())
                    .foregroundStyle(RetroTerminalStyle.ink)
                    .monospacedDigit()

                if !exportingTitle.isEmpty {
                    Text(exportingTitle)
                        .font(FontRegistrationManager.chicago(size: 12 * scale))
                        .foregroundStyle(RetroTerminalStyle.ink.opacity(0.78))
                        .lineLimit(1)
                }

                ProgressView(value: min(1, max(0, progress)))
                    .tint(RetroTerminalStyle.ink)
                    .frame(maxWidth: 220 * scale)

                Button {
                    cancelarExportacao()
                } label: {
                    Text("Cancelar")
                        .font(FontRegistrationManager.chicago(size: 13 * scale))
                        .foregroundStyle(RetroTerminalStyle.ink)
                        .padding(.horizontal, 14 * scale)
                        .padding(.vertical, 6 * scale)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                                .stroke(RetroTerminalStyle.ink, lineWidth: 1.5)
                        )
                        .contentShape(Rectangle())
                        .crtHitAdjusted()
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 22 * scale)
            .padding(.vertical, 18 * scale)
            .background(
                RoundedRectangle(cornerRadius: 12 * scale, style: .continuous)
                    .fill(Color(red: 238.0 / 255, green: 230.0 / 255, blue: 184.0 / 255).opacity(0.96))
                    .stroke(RetroTerminalStyle.ink, lineWidth: max(1.5, 2 * scale))
            )
            .padding(.horizontal, 24 * scale)
        }
    }

    private func iniciarExportacao(_ file: SavedMorphFile, style: MorphVideoExportStyle) {
        let document: SavedMorphDocument
        do {
            document = try savedFilesStore.document(for: file.id)
        } catch {
            fileErrorMessage = "Não foi possível ler o arquivo para exportar: \(error.localizedDescription)"
            return
        }

        limparVideoTemporario()
        cancelarExportacao()

        let title = file.displayTitle
        let crtVisual = MorphExportCRTVisual(config: crtConfig)
        exportingTitle = title
        exportProgress = 0.0

        exportTask = Task {
            do {
                // Aguarda o fechamento da sheet de opções antes de iniciar a captura offscreen.
                try await Task.sleep(for: .milliseconds(180))
                let url = try await MorphVideoExporter.export(
                    document: document,
                    title: title,
                    style: style,
                    crtVisual: crtVisual,
                    onProgress: { value in
                        exportProgress = value
                    }
                )
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                exportProgress = nil
                exportTask = nil
                lastExportedURL = url

                let presentShare = {
                    exportedVideo = ExportedVideoShareItem(url: url)
                }
                if let tonePlayer {
                    tonePlayer.duckAndPerform(hold: 0.35, action: presentShare)
                } else {
                    presentShare()
                }
            } catch is CancellationError {
                exportProgress = nil
                exportTask = nil
            } catch {
                exportProgress = nil
                exportTask = nil
                fileErrorMessage = "Não foi possível exportar o vídeo: \(error.localizedDescription)"
            }
        }
    }

    private func cancelarExportacao() {
        exportTask?.cancel()
        exportTask = nil
        exportProgress = nil
    }

    private func limparVideoTemporario() {
        if let url = lastExportedURL {
            try? FileManager.default.removeItem(at: url)
            lastExportedURL = nil
        }
    }

    private func confirmarRenomeacao(_ file: SavedMorphFile) {
        let novoNome = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        filePendingRename = nil
        guard !novoNome.isEmpty else {
            fileErrorMessage = "Digite um nome para o arquivo."
            return
        }
        do {
            try savedFilesStore.rename(id: file.id, to: novoNome)
        } catch {
            fileErrorMessage = "Não foi possível renomear o arquivo: \(error.localizedDescription)"
        }
    }

    private func confirmarExclusao(_ file: SavedMorphFile) {
        filePendingDeletion = nil
        do {
            try savedFilesStore.delete(id: file.id)
        } catch {
            fileErrorMessage = "Não foi possível excluir o arquivo: \(error.localizedDescription)"
        }
    }
}

/// Linha selecionável que representa um arquivo persistido no aplicativo.
private struct SavedFileRow: View {
    let file: SavedMorphFile
    let scale: CGFloat
    let rowSpacing: CGFloat
    let actionButtonWidth: CGFloat
    let actionsSpacing: CGFloat
    let onSelect: () -> Void
    let onShare: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: rowSpacing) {
                Button(action: onSelect) {
                    HStack {
                        Text(file.displayTitle)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 12 * scale)
                        Text(dateLabel)
                            .monospacedDigit()
                    }
                    .font(FontRegistrationManager.chicago(size: 16 * scale))
                    .foregroundStyle(RetroTerminalStyle.ink)
                    .padding(.leading, 6 * scale)
                    .padding(.vertical, 10 * scale)
                    .contentShape(Rectangle())
                    .crtHitAdjusted()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(file.displayTitle), salvo em \(dateLabel)")

                HStack(spacing: actionsSpacing) {
                    Button(action: onShare) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 15 * scale, weight: .semibold))
                            .foregroundStyle(RetroTerminalStyle.ink)
                            .frame(width: actionButtonWidth, height: 36 * scale)
                            .contentShape(Rectangle())
                            .crtHitAdjusted()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Compartilhar vídeo de \(file.displayTitle)")

                    Button(action: onRename) {
                        Image(systemName: "pencil")
                            .font(.system(size: 15 * scale, weight: .semibold))
                            .foregroundStyle(RetroTerminalStyle.ink)
                            .frame(width: actionButtonWidth, height: 36 * scale)
                            .contentShape(Rectangle())
                            .crtHitAdjusted()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Renomear \(file.displayTitle)")

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 15 * scale, weight: .semibold))
                            .foregroundStyle(RetroTerminalStyle.ink)
                            .frame(width: actionButtonWidth, height: 36 * scale)
                            .contentShape(Rectangle())
                            .crtHitAdjusted()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Excluir \(file.displayTitle)")
                }
            }

            Rectangle()
                .fill(RetroTerminalStyle.ink.opacity(0.48))
                .frame(height: 1.5)
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.dateFormat = "dd/MM"
        return formatter
    }()

    private var dateLabel: String {
        Self.dateFormatter.string(from: file.savedAt)
    }
}

#Preview {
    FilesView()
        .environment(MorphRouter())
        .environment(SavedFilesStore())
}
