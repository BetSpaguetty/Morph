import SwiftUI
import UIKit

/// Pop-up compacto de escolha do estilo de exportação de vídeo com prévia visual lado a lado.
struct VideoExportOptionsSheet: View {
    let fileTitle: String
    let crtVisual: MorphExportCRTVisual
    let onCancel: () -> Void
    let onConfirm: (MorphVideoExportStyle) -> Void

    @State private var selectedStyle: MorphVideoExportStyle = .withFrame
    @State private var placeholderPlans: [WordAnimationPlan]
    @State private var placeholderSpacings: [CGFloat]
    @State private var placeholderLayoutKey: Int

    init(
        fileTitle: String,
        crtVisual: MorphExportCRTVisual,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping (MorphVideoExportStyle) -> Void
    ) {
        self.fileTitle = fileTitle
        self.crtVisual = crtVisual
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        let plans = MorphVideoExporter.makePlaceholderPlans()
        _placeholderPlans = State(initialValue: plans)
        _placeholderSpacings = State(initialValue: MorphWordsCanvasView.computeWordSpacings(plans: plans))
        _placeholderLayoutKey = State(initialValue: MorphWordsCanvasView.computeLayoutKey(plans: plans))
    }

    var body: some View {
        GeometryReader { geo in
            let isCompact = geo.size.height < 460
            let cardGap: CGFloat = isCompact ? 10 : 14
            let innerPadding: CGFloat = isCompact ? 12 : 16
            let cardPad: CGFloat = isCompact ? 7 : 9
            let desiredSide: CGFloat = isCompact
                ? min(114, max(82, geo.size.height - 228))
                : min(172, max(132, (geo.size.width - 140) * 0.24))
            let maxWidthSide = max(72, (geo.size.width - (innerPadding * 2 + cardGap + cardPad * 4 + 28)) * 0.5)
            let previewSide = min(maxWidthSide, desiredSide)
            let contentWidth = (previewSide + cardPad * 2) * 2 + cardGap

            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onCancel)

                VStack(spacing: isCompact ? 8 : 12) {
                    ZStack {
                        Text("Exportar Vídeo")
                            .font(FontRegistrationManager.chicago(size: isCompact ? 14 : 16).bold())
                            .foregroundStyle(.primary)

                        HStack {
                            Button("Cancelar", action: onCancel)
                                .font(FontRegistrationManager.chicago(size: isCompact ? 12 : 13))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    }

                    Text("“\(fileTitle)” · 1080×1080 · 30 fps")
                        .font(FontRegistrationManager.chicago(size: isCompact ? 11 : 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    HStack(spacing: cardGap) {
                        ForEach(MorphVideoExportStyle.allCases) { style in
                            styleOptionCard(
                                style: style,
                                previewSide: previewSide,
                                cardPad: cardPad,
                                isCompact: isCompact
                            )
                        }
                    }

                    Button {
                        onConfirm(selectedStyle)
                    } label: {
                        Label("Exportar vídeo", systemImage: "square.and.arrow.up")
                            .font(FontRegistrationManager.chicago(size: isCompact ? 13 : 14))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, isCompact ? 3 : 5)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(width: contentWidth)
                .padding(.horizontal, innerPadding)
                .padding(.vertical, innerPadding)
                .background(
                    RoundedRectangle(cornerRadius: isCompact ? 16 : 20, style: .continuous)
                        .fill(Color(uiColor: .systemBackground))
                        .shadow(color: .black.opacity(0.28), radius: 22, y: 10)
                )
                .fixedSize()
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func styleOptionCard(
        style: MorphVideoExportStyle,
        previewSide: CGFloat,
        cardPad: CGFloat,
        isCompact: Bool
    ) -> some View {
        let isSelected = selectedStyle == style
        let miniScale = previewSide / MorphVideoExportStageView.logicalSide

        return Button {
            selectedStyle = style
        } label: {
            VStack(spacing: isCompact ? 4 : 6) {
                MorphVideoExportStageView(
                    plans: placeholderPlans,
                    wordSpacings: placeholderSpacings,
                    layoutKey: placeholderLayoutKey,
                    elapsedTime: 1.8,
                    style: style,
                    crtVisual: crtVisual,
                    contentScale: 1.0
                )
                .scaleEffect(miniScale, anchor: .center)
                .frame(width: previewSide, height: previewSide)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.35), lineWidth: isSelected ? 2.5 : 1)
                )

                HStack(spacing: 4) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: isCompact ? 12 : 13, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    Text(style.title)
                        .font(FontRegistrationManager.chicago(size: isCompact ? 12 : 13))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                Text(style.subtitle)
                    .font(FontRegistrationManager.chicago(size: isCompact ? 9.5 : 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(cardPad)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06))
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(style.title), \(style.subtitle)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Folha nativa de compartilhamento do iOS para o arquivo `.mp4` exportado.
struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
