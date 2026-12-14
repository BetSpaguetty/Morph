import SwiftUI

struct FilesView: View {
    @Environment(MorphRouter.self) private var router
    @Environment(SavedFilesStore.self) private var savedFilesStore
    @Environment(SineTonePlayer.self) private var tonePlayer: SineTonePlayer?

    @State private var scrollOffset: CGFloat = 0
    @State private var dragStartOffset: CGFloat? = nil
    @State private var viewportHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var filePendingRename: SavedMorphFile? = nil
    @State private var renameDraft: String = ""
    @State private var filePendingDeletion: SavedMorphFile? = nil
    @State private var fileErrorMessage: String? = nil

    private static let rowSpacingBase: CGFloat = 8
    private static let actionButtonWidthBase: CGFloat = 34
    private static let actionsSpacingBase: CGFloat = 4
    private static var trailingActionsWidthBase: CGFloat {
        rowSpacingBase + actionButtonWidthBase * 2 + actionsSpacingBase
    }

    var body: some View {
        GeometryReader { geometry in
            let metrics = RetroFrameMetrics(containerSize: geometry.size)

            VStack(spacing: 0) {
                header(metrics: metrics)
                    .zIndex(1)

                savedFilesList(metrics: metrics)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                                onRename: {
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
                    Button(action: onRename) {
                        Image(systemName: "pencil")
                            .font(.system(size: 16 * scale, weight: .semibold))
                            .foregroundStyle(RetroTerminalStyle.ink)
                            .frame(width: actionButtonWidth, height: 36 * scale)
                            .contentShape(Rectangle())
                            .crtHitAdjusted()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Renomear \(file.displayTitle)")

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 16 * scale, weight: .semibold))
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
