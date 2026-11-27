import SwiftUI

// MARK: - Canvas Editável: Palavra Ativa Simples + Demais Palavras Animadas

struct MorphEditableWordsView: View {
    let document: MorphEditorDocument
    let plans: [WordAnimationPlan]
    let wordSpacings: [CGFloat]
    let activeWord: MorphEditorDocument.ActiveWord?
    let activeParagraphIndex: Int
    let isFocused: Bool
    let revealDates: [Int: Date]
    let stageReferenceDate: Date
    let maxAvailableWidth: CGFloat
    let onActivateWord: (MorphEditorWord) -> Void

    private let paragraphSpacing: CGFloat = 24

    var body: some View {
        VStack(spacing: paragraphSpacing) {
            ForEach(document.paragraphs) { paragraph in
                paragraphView(paragraph)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func paragraphView(_ paragraph: MorphEditorParagraph) -> some View {
        if paragraph.words.isEmpty {
            emptyParagraphView(paragraph)
        } else {
            let paragraphPlans = plansForParagraph(paragraph)
            let spacings = spacingsForParagraph(paragraph)
            let key = layoutKey(paragraph: paragraph, plans: paragraphPlans)

            MorphFlowLayout(lineSpacing: 30, wordSpacings: spacings, layoutKey: key,
                            centersRows: false) {
                ForEach(paragraph.words) { word in
                    wordView(word, paragraph: paragraph)
                        .id(word.wordIndex)
                        .morphEditorWordFrame(word.wordIndex)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func wordView(_ word: MorphEditorWord, paragraph: MorphEditorParagraph) -> some View {
        if let activeWord, activeWord.word.id == word.id {
            ActiveWordSlotView(
                text: word.text,
                plan: plan(for: word),
                caretOffset: activeWord.offset,
                showsCaret: isFocused,
                maxAvailableWidth: maxAvailableWidth
            )
        } else if let plan = plan(for: word) {
            MorphWordClockView(
                plan: plan,
                stageReferenceDate: revealDates[word.wordIndex] ?? stageReferenceDate,
                isPaused: false,
                isSelectedInWordMode: false,
                showWordSelectionHighlight: false,
                onWhiteCanvas: true,
                maxAvailableWidth: maxAvailableWidth
            )
            .equatable()
            .contentShape(Rectangle())
            .onTapGesture { onActivateWord(word) }
        } else {
            Text(word.text)
                .font(.system(size: 34, weight: .regular, design: .monospaced))
                .foregroundStyle(RetroTerminalStyle.ink)
                .contentShape(Rectangle())
                .onTapGesture { onActivateWord(word) }
        }
    }

    @ViewBuilder
    private func emptyParagraphView(_ paragraph: MorphEditorParagraph) -> some View {
        HStack(spacing: 0) {
            if isFocused, activeWord == nil, activeParagraphIndex == paragraph.id {
                BlinkingEditorCaret(fontSize: 34)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        .padding(.horizontal, 3)
    }

    private func plan(for word: MorphEditorWord) -> WordAnimationPlan? {
        guard word.wordIndex >= 0, word.wordIndex < plans.count else { return nil }
        return plans[word.wordIndex]
    }

    private func plansForParagraph(_ paragraph: MorphEditorParagraph) -> [WordAnimationPlan] {
        paragraph.words.compactMap { plan(for: $0) }
    }

    private func spacingsForParagraph(_ paragraph: MorphEditorParagraph) -> [CGFloat] {
        guard let first = paragraph.words.first?.wordIndex,
              let last = paragraph.words.last?.wordIndex,
              first >= 0, last < wordSpacings.count else {
            return paragraph.words.map { _ in 14 }
        }
        let range = first...last
        let slice = Array(wordSpacings[range])
        return slice.count == paragraph.words.count ? slice : paragraph.words.map { _ in 14 }
    }

    private func layoutKey(paragraph: MorphEditorParagraph,
                           plans: [WordAnimationPlan]) -> Int {
        var key = MorphWordsCanvasView.computeLayoutKey(plans: plans)
        if let activeWord, paragraph.words.contains(where: { $0.id == activeWord.word.id }) {
            key = key &* 31
                &+ MorphDeterministicHash.stableStringID(activeWord.word.text)
                &+ activeWord.offset &* 7
        }
        return key
    }
}

// MARK: - Slot Editável (mesma tipografia e caixa aproximada do plano)

private struct ActiveWordSlotView: View {
    let text: String
    let plan: WordAnimationPlan?
    let caretOffset: Int
    let showsCaret: Bool
    let maxAvailableWidth: CGFloat

    private var typography: ResolvedTypography? { plan?.typography }
    private var fontSize: CGFloat { typography?.fontSize ?? 34 }
    private var overhangH: CGFloat { plan?.horizontalVisualOverhang ?? 0 }
    private var overhangTop: CGFloat { plan?.verticalVisualOverhang.top ?? 0 }
    private var overhangBottom: CGFloat { plan?.verticalVisualOverhang.bottom ?? 0 }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.55)) { context in
            let visible = Int(context.date.timeIntervalSinceReferenceDate / 0.55) % 2 == 0
            let ns = text as NSString
            let location = max(0, min(caretOffset, ns.length))
            let prefix = ns.substring(to: location)
            let suffix = ns.substring(from: location)

            HStack(spacing: 0) {
                Text(prefix)
                BlinkingEditorCaret(fontSize: fontSize, visible: visible)
                    .opacity(showsCaret ? 1 : 0)
                Text(suffix)
            }
            .font(typography?.font ?? .system(size: 34, weight: .regular, design: .monospaced))
            .lineLimit(1)
            .fixedSize()
            .opacity(typography?.whisperOpacityMultiplier ?? 1)
            .padding(.leading, 3 + overhangH)
            .padding(.trailing, 3 + overhangH)
            .padding(.top, 2 + overhangTop)
            .padding(.bottom, 2 + overhangBottom)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(RetroTerminalStyle.ink.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(RetroTerminalStyle.ink.opacity(0.28),
                            style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            )
        }
    }
}

private struct BlinkingEditorCaret: View {
    var fontSize: CGFloat
    var visible: Bool = true

    var body: some View {
        RoundedRectangle(cornerRadius: max(1, fontSize * 0.035), style: .continuous)
            .fill(RetroTerminalStyle.ink)
            .frame(width: max(2, fontSize * 0.075), height: fontSize * 1.12)
            .opacity(visible ? 1 : 0)
    }
}

// MARK: - Scroll 100% SwiftUI (o layerEffect do CRT não renderiza UIScrollView)

enum MorphEditorScrollSpace {
    static let content = "MorphEditorScrollContent"
}

struct MorphEditorWordFramesKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]

    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    func morphEditorWordFrame(_ id: Int) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: MorphEditorWordFramesKey.self,
                    value: [id: proxy.frame(in: .named(MorphEditorScrollSpace.content))]
                )
            }
        )
    }
}

struct MorphEditableScrollContainer<Content: View>: View {
    let viewportSize: CGSize
    let activeWordID: Int?
    let content: Content

    @State private var scrollOffset: CGFloat = 0
    @State private var dragStartOffset: CGFloat?
    @State private var contentHeight: CGFloat = 0
    @State private var wordFrames: [Int: CGRect] = [:]
    @State private var isDragging = false

    init(viewportSize: CGSize, activeWordID: Int?, @ViewBuilder content: () -> Content) {
        self.viewportSize = viewportSize
        self.activeWordID = activeWordID
        self.content = content()
    }

    var body: some View {
        let maxScroll = max(0, contentHeight - viewportSize.height)
        let clampedOffset = min(maxScroll, max(0, scrollOffset))

        ZStack(alignment: .top) {
            Color.clear

            VStack(spacing: 0) {
                Spacer(minLength: max(24, viewportSize.height * 0.10))

                content
                    .padding(.horizontal, 28)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity, minHeight: viewportSize.height * 0.45)

                Spacer(minLength: 40)
            }
            .frame(minHeight: viewportSize.height)
            .fixedSize(horizontal: false, vertical: true)
            .coordinateSpace(name: MorphEditorScrollSpace.content)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                if abs(contentHeight - height) > 0.5 {
                    contentHeight = height
                    DispatchQueue.main.async { ensureActiveWordVisible() }
                }
            }
            .onPreferenceChange(MorphEditorWordFramesKey.self) { frames in
                wordFrames = frames
                DispatchQueue.main.async { ensureActiveWordVisible() }
            }
            .offset(y: -clampedOffset)
        }
        .frame(width: viewportSize.width, height: viewportSize.height, alignment: .top)
        .clipped()
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    isDragging = true
                    guard maxScroll > 0 else { return }
                    if dragStartOffset == nil {
                        dragStartOffset = clampedOffset
                    }
                    let base = dragStartOffset ?? 0
                    scrollOffset = min(maxScroll, max(0, base - value.translation.height))
                }
                .onEnded { _ in
                    isDragging = false
                    dragStartOffset = nil
                }
        )
        .onChange(of: activeWordID) { _, _ in
            DispatchQueue.main.async { ensureActiveWordVisible() }
        }
        .onChange(of: viewportSize) { _, _ in
            DispatchQueue.main.async { ensureActiveWordVisible() }
        }
    }

    private func ensureActiveWordVisible() {
        guard !isDragging, let id = activeWordID, let frame = wordFrames[id] else { return }
        let maxScroll = max(0, contentHeight - viewportSize.height)
        guard maxScroll > 0 else { scrollOffset = 0; return }

        let padding: CGFloat = 28
        let top = scrollOffset
        let bottom = scrollOffset + viewportSize.height
        var target = scrollOffset

        if frame.maxY + padding > bottom {
            target = frame.maxY + padding - viewportSize.height
        } else if frame.minY - padding < top {
            target = frame.minY - padding
        }

        let clamped = min(maxScroll, max(0, target))
        guard abs(clamped - scrollOffset) > 1 else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            scrollOffset = clamped
        }
    }
}
