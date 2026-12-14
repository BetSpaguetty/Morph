import SwiftUI
import UIKit

/// Pop-up de escolha do estilo de exportação de vídeo com prévia visual lado a lado.
struct VideoExportOptionsSheet: View {
    let fileTitle: String
    let crtVisual: MorphExportCRTVisual
    let onCancel: () -> Void
    let onConfirm: (MorphVideoExportStyle) -> Void

    @State private var selectedStyle: MorphVideoExportStyle = .withFrame
    @State private var placeholderPlans: [WordAnimationPlan] = MorphVideoExporter.makePlaceholderPlans()
    @State private var placeholderSpacings: [CGFloat] = []
    @State private var placeholderLayoutKey: Int = 0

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
        NavigationStack {
            GeometryReader { geo in
                let previewSide = min(
                    220,
                    max(112, min((geo.size.width - 64) * 0.46, geo.size.height - 148))
                )

                ScrollView {
                    VStack(spacing: 14) {
                        Text("Escolha o formato para exportar “\(fileTitle)” (1080×1080 · 30 fps)")
                            .font(FontRegistrationManager.chicago(size: 13))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .padding(.horizontal, 12)

                        HStack(spacing: 16) {
                            ForEach(MorphVideoExportStyle.allCases) { style in
                                styleOptionCard(style: style, previewSide: previewSide)
                            }
                        }
                        .frame(maxWidth: .infinity)

                        Button {
                            onConfirm(selectedStyle)
                        } label: {
                            Label("Exportar vídeo", systemImage: "square.and.arrow.up")
                                .font(FontRegistrationManager.chicago(size: 15))
                                .frame(maxWidth: 280)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, minHeight: geo.size.height - 16)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }
            .navigationTitle("Exportar Vídeo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar", action: onCancel)
                        .font(FontRegistrationManager.chicago(size: 14))
                }
            }
        }
    }

    private func styleOptionCard(style: MorphVideoExportStyle, previewSide: CGFloat) -> some View {
        let isSelected = selectedStyle == style
        let miniScale = previewSide / MorphVideoExportStageView.logicalSide

        return Button {
            selectedStyle = style
        } label: {
            VStack(spacing: 8) {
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
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.35), lineWidth: isSelected ? 3 : 1)
                )

                HStack(spacing: 5) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    Text(style.title)
                        .font(FontRegistrationManager.chicago(size: 14))
                        .foregroundStyle(.primary)
                }

                Text(style.subtitle)
                    .font(FontRegistrationManager.chicago(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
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
