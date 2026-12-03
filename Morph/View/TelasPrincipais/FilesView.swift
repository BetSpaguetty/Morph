import SwiftUI

struct FilesView: View {
    @Environment(MorphRouter.self) private var router
    @Environment(SavedFilesStore.self) private var savedFilesStore
    @Environment(SineTonePlayer.self) private var tonePlayer: SineTonePlayer?

    @State private var scrollOffset: CGFloat = 0
    @State private var dragStartOffset: CGFloat? = nil
    @State private var viewportHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var filePendingDeletion: SavedMorphFile? = nil
    @State private var deleteErrorMessage: String? = nil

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
            Text("Deseja excluir \(filePendingDeletion?.name ?? "")? Esta ação não pode ser desfeita.")
        }
        .alert("Arquivo", isPresented: Binding(
            get: { deleteErrorMessage != nil },
            set: { if !$0 { deleteErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { deleteErrorMessage = nil }
        } message: {
            Text(deleteErrorMessage ?? "")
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
                    .padding(.trailing, 44 * metrics.headerScale)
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

    private func confirmarExclusao(_ file: SavedMorphFile) {
        filePendingDeletion = nil
        do {
            try savedFilesStore.delete(id: file.id)
        } catch {
            deleteErrorMessage = "Não foi possível excluir o arquivo: \(error.localizedDescription)"
        }
    }
}

/// Linha selecionável que representa um arquivo persistido no aplicativo.
private struct SavedFileRow: View {
    let file: SavedMorphFile
    let scale: CGFloat
    let onSelect: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8 * scale) {
                Button(action: onSelect) {
                    HStack {
                        Text(file.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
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
                .accessibilityLabel("\(file.name), salvo em \(dateLabel)")

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 16 * scale, weight: .semibold))
                        .foregroundStyle(RetroTerminalStyle.ink)
                        .frame(width: 36 * scale, height: 36 * scale)
                        .contentShape(Rectangle())
                        .crtHitAdjusted()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Excluir \(file.name)")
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
