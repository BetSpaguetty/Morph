import SwiftUI

// MARK: - Canvas Editável: Palavra Ativa Simples + Demais Palavras Animadas

struct MorphEditableWordsView: View {
    let document: MorphEditorDocument
    let plans: [WordAnimationPlan]
    let wordSpacings: [CGFloat]
    let activeWord: MorphEditorDocument.ActiveWord?
    let insertion: MorphEditorDocument.CaretInsertion?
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

    private enum Slot: Identifiable {
        case word(MorphEditorWord)
        case insertion(paragraphIndex: Int)

        var id: String {
            switch self {
            case .word(let word): return "w\(word.wordIndex)"
            case .insertion(let paragraphIndex): return "i\(paragraphIndex)"
            }
        }
    }

    @ViewBuilder
    private func paragraphView(_ paragraph: MorphEditorParagraph) -> some View {
        let slots = slotsForParagraph(paragraph)
        let paragraphPlans = plansForParagraph(paragraph)
        let spacings = spacingsForSlots(slots, paragraph: paragraph)
        let key = layoutKey(paragraph: paragraph, plans: paragraphPlans, slots: slots)

        MorphFlowLayout(lineSpacing: 30, wordSpacings: spacings, layoutKey: key,
                        centersRows: false, centersVertically: false) {
            ForEach(slots) { slot in
                slotView(slot, paragraph: paragraph)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func slotView(_ slot: Slot, paragraph: MorphEditorParagraph) -> some View {
        switch slot {
        case .word(let word):
            wordView(word, paragraph: paragraph)
        case .insertion(let paragraphIndex):
            InsertionCaretSlot(fontSize: insertionFontSize(paragraph: paragraph))
                .id("insertion-\(paragraphIndex)")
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
            .morphEditorAnchorFrame()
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

    private func slotsForParagraph(_ paragraph: MorphEditorParagraph) -> [Slot] {
        var slots = paragraph.words.map { Slot.word($0) }
        if let insertion, insertion.paragraphIndex == paragraph.id {
            let index = min(max(insertion.wordInsertionIndex, 0), slots.count)
            slots.insert(.insertion(paragraphIndex: paragraph.id), at: index)
        }
        return slots
    }

    private func plan(for word: MorphEditorWord) -> WordAnimationPlan? {
        guard word.wordIndex >= 0, word.wordIndex < plans.count else { return nil }
        return plans[word.wordIndex]
    }

    private func plansForParagraph(_ paragraph: MorphEditorParagraph) -> [WordAnimationPlan] {
        paragraph.words.compactMap { plan(for: $0) }
    }

    private func wordSpacing(for word: MorphEditorWord) -> CGFloat {
        guard word.wordIndex >= 0, word.wordIndex < wordSpacings.count else { return 14 }
        return wordSpacings[word.wordIndex]
    }

    private func spacingsForSlots(_ slots: [Slot], paragraph: MorphEditorParagraph) -> [CGFloat] {
        slots.map { slot in
            switch slot {
            case .word(let word): return wordSpacing(for: word)
            case .insertion: return 0
            }
        }
    }

    private func insertionFontSize(paragraph: MorphEditorParagraph) -> CGFloat {
        guard let insertion, insertion.paragraphIndex == paragraph.id else { return 34 }
        let words = paragraph.words
        if insertion.wordInsertionIndex > 0,
           insertion.wordInsertionIndex - 1 < words.count,
           let plan = plan(for: words[insertion.wordInsertionIndex - 1]) {
            return plan.typography.fontSize
        }
        if insertion.wordInsertionIndex < words.count,
           let plan = plan(for: words[insertion.wordInsertionIndex]) {
            return plan.typography.fontSize
        }
        return 34
    }

    private func layoutKey(paragraph: MorphEditorParagraph,
                           plans: [WordAnimationPlan],
                           slots: [Slot]) -> Int {
        var key = MorphWordsCanvasView.computeLayoutKey(plans: plans)
        if let activeWord, paragraph.words.contains(where: { $0.id == activeWord.word.id }) {
            key = key &* 31
                &+ MorphDeterministicHash.stableStringID(activeWord.word.text)
                &+ activeWord.offset &* 7
        }
        if let insertion, insertion.paragraphIndex == paragraph.id {
            key = key &* 31 &+ insertion.wordInsertionIndex &* 13 &+ 17
        }
        key = key &* 31 &+ slots.count
        return key
    }
}

// MARK: - Slot Editável

private struct ActiveWordSlotView: View {
    let text: String
    let plan: WordAnimationPlan?
    let caretOffset: Int
    let showsCaret: Bool
    let maxAvailableWidth: CGFloat

    private var typography: ResolvedTypography? { plan?.typography }
    private var fontSize: CGFloat { typography?.fontSize ?? 34 }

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
            // Padding fixo (sem overhang de efeitos): a palavra ativa é texto puro + caret,
            // então reservar espaço de efeitos fazia a altura variar a cada tecla e tremer a linha.
            .padding(.horizontal, 3)
            .padding(.vertical, 2)
        }
    }
}

private struct InsertionCaretSlot: View {
    let fontSize: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.55)) { context in
            let visible = Int(context.date.timeIntervalSinceReferenceDate / 0.55) % 2 == 0
            BlinkingEditorCaret(fontSize: fontSize, visible: visible)
                .frame(width: 0, height: fontSize * 1.2, alignment: .leading)
        }
        .morphEditorAnchorFrame()
    }
}

private struct BlinkingEditorCaret: View {
    var fontSize: CGFloat
    var visible: Bool = true

    var body: some View {
        let height = fontSize * 1.06
        let width = height * (11.0 / 41.0)

        Image("caret_morph")
            .resizable()
            .interpolation(.high)
            .frame(width: width, height: height)
            .opacity(visible ? 1 : 0)
    }
}

// MARK: - Scroll 100% SwiftUI (o layerEffect do CRT não renderiza UIScrollView)

enum MorphEditorScrollSpace {
    static let content = "MorphEditorScrollContent"
}

struct MorphEditorAnchorFrameKey: PreferenceKey {
    static var defaultValue: CGRect? = nil

    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if let next = nextValue() {
            value = next
        }
    }
}

extension View {
    func morphEditorAnchorFrame() -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: MorphEditorAnchorFrameKey.self,
                    value: proxy.frame(in: .named(MorphEditorScrollSpace.content))
                )
            }
        )
    }
}

struct MorphEditableScrollContainer<Content: View>: View {
    let viewportSize: CGSize
    let isKeyboardVisible: Bool
    let content: Content

    @State private var scrollOffset: CGFloat = 0
    @State private var dragStartOffset: CGFloat?
    @State private var contentHeight: CGFloat = 0
    @State private var anchorFrame: CGRect?
    @State private var isDragging = false
    @State private var lastAnchorMidY: CGFloat?
    @State private var lineCenterMidY: CGFloat?

    init(viewportSize: CGSize,
         isKeyboardVisible: Bool,
         @ViewBuilder content: () -> Content) {
        self.viewportSize = viewportSize
        self.isKeyboardVisible = isKeyboardVisible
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

                Spacer(minLength: isKeyboardVisible ? max(40, viewportSize.height * 0.5) : 40)
            }
            .frame(minHeight: viewportSize.height)
            .fixedSize(horizontal: false, vertical: true)
            .coordinateSpace(name: MorphEditorScrollSpace.content)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                guard abs(contentHeight - height) > 0.5 else { return }
                contentHeight = height
                let newMax = max(0, height - viewportSize.height)
                if scrollOffset > newMax {
                    scrollOffset = newMax
                }
                DispatchQueue.main.async { handleAnchorFrame() }
            }
            .onPreferenceChange(MorphEditorAnchorFrameKey.self) { frame in
                guard let frame else {
                    anchorFrame = nil
                    lastAnchorMidY = nil
                    lineCenterMidY = nil
                    return
                }
                anchorFrame = frame
                DispatchQueue.main.async { handleAnchorFrame() }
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
                    lineCenterMidY = nil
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
        .onChange(of: viewportSize) { _, _ in
            DispatchQueue.main.async { handleAnchorFrame() }
        }
    }

    /// Um salto real de linha move o centro da âncora em, no mínimo, o `lineSpacing` (30pt),
    /// enquanto variações de fonte/nota causam deslocamentos bem menores. Assim o limiar alto
    /// evita tratar micro-oscilações como quebra de linha.
    private let lineChangeThreshold: CGFloat = 32
    /// Zona morta para não animar o scroll em ajustes imperceptíveis.
    private let scrollDeadband: CGFloat = 8

    private func handleAnchorFrame() {
        guard !isDragging, let frame = anchorFrame else { return }
        let midY = frame.midY

        if let previousMidY = lastAnchorMidY, abs(midY - previousMidY) > lineChangeThreshold {
            lineCenterMidY = midY
        }
        lastAnchorMidY = midY

        if let centerMidY = lineCenterMidY {
            centerOnAnchor(midY: centerMidY)
        } else {
            revealAnchorIfNeeded(frame)
        }
    }

    private func centerOnAnchor(midY: CGFloat) {
        let maxScroll = max(0, contentHeight - viewportSize.height)
        guard maxScroll > 0 else {
            if scrollOffset != 0 { scrollOffset = 0 }
            return
        }

        let target = midY - viewportSize.height * 0.5
        let clamped = min(maxScroll, max(0, target))
        guard abs(clamped - scrollOffset) > scrollDeadband else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            scrollOffset = clamped
        }
    }

    private func revealAnchorIfNeeded(_ frame: CGRect) {
        let maxScroll = max(0, contentHeight - viewportSize.height)
        guard maxScroll > 0 else {
            if scrollOffset != 0 { scrollOffset = 0 }
            return
        }

        let padding: CGFloat = 36
        var target = scrollOffset
        if frame.maxY + padding > scrollOffset + viewportSize.height {
            target = frame.maxY + padding - viewportSize.height
        } else if frame.minY - padding < scrollOffset {
            target = frame.minY - padding
        }

        let clamped = min(maxScroll, max(0, target))
        guard abs(clamped - scrollOffset) > 1 else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            scrollOffset = clamped
        }
    }
}
