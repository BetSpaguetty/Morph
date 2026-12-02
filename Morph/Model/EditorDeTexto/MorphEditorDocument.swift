import Foundation

// MARK: - Modelo do Texto Tokenizado para o Editor Híbrido

struct MorphEditorWord: Identifiable, Equatable, Sendable {
    let id: Int
    let wordIndex: Int
    let range: Range<Int>
    let text: String
}

struct MorphEditorParagraph: Identifiable, Equatable, Sendable {
    let id: Int
    let words: [MorphEditorWord]
    let range: Range<Int>
}

struct MorphEditorDocument: Equatable, Sendable {
    let words: [MorphEditorWord]
    let paragraphs: [MorphEditorParagraph]
    let textLength: Int

    var wordTokens: [String] { words.map(\.text) }

    struct ActiveWord: Equatable, Sendable {
        let word: MorphEditorWord
        let offset: Int
    }

    struct CaretInsertion: Equatable, Sendable {
        let paragraphIndex: Int
        let wordInsertionIndex: Int
        let caret: Int
    }

    enum CaretState: Equatable, Sendable {
        case editing(ActiveWord)
        case insertion(CaretInsertion)

        var activeWord: ActiveWord? {
            if case .editing(let activeWord) = self { return activeWord }
            return nil
        }

        var insertion: CaretInsertion? {
            if case .insertion(let insertion) = self { return insertion }
            return nil
        }
    }

    private static let terminalPunctuation = Set<Character>([".", "!", "?", "…"])

    /// Decide se o caret está a editar uma palavra ou a inserir texto num espaço.
    /// Espaços e pontuação final desprendem o caret da palavra anterior.
    func caretState(at caret: Int) -> CaretState {
        let clamped = max(0, min(caret, textLength))
        let paragraphIndex = self.paragraphIndex(at: clamped)
        let paragraph = paragraphs[paragraphIndex]

        guard !paragraph.words.isEmpty else {
            return .insertion(CaretInsertion(paragraphIndex: paragraphIndex,
                                             wordInsertionIndex: 0,
                                             caret: clamped))
        }

        if let index = paragraph.words.firstIndex(where: {
            $0.range.lowerBound <= clamped && clamped <= $0.range.upperBound
        }) {
            let word = paragraph.words[index]
            let isAtEnd = clamped == word.range.upperBound
            let endsSentence = word.text.last.map { Self.terminalPunctuation.contains($0) } ?? false

            if isAtEnd && endsSentence {
                return .insertion(CaretInsertion(paragraphIndex: paragraphIndex,
                                                 wordInsertionIndex: index + 1,
                                                 caret: clamped))
            }

            let offset = max(0, min(clamped - word.range.lowerBound,
                                   word.text.utf16.count))
            return .editing(ActiveWord(word: word, offset: offset))
        }

        let insertionIndex = paragraph.words.reduce(0) { partial, word in
            partial + (word.range.upperBound <= clamped ? 1 : 0)
        }
        return .insertion(CaretInsertion(paragraphIndex: paragraphIndex,
                                         wordInsertionIndex: insertionIndex,
                                         caret: clamped))
    }

    /// Compatibilidade: devolve apenas quando o caret está dentro de uma palavra.
    func activeWord(at caret: Int) -> ActiveWord? {
        caretState(at: caret).activeWord
    }

    /// Índice do parágrafo onde o caret está, usado para desenhar o caret
    /// em textos vazios e em linhas recém-criadas.
    func paragraphIndex(at caret: Int) -> Int {
        let clamped = max(0, min(caret, textLength))
        if let index = paragraphs.firstIndex(where: {
            clamped >= $0.range.lowerBound && clamped <= $0.range.upperBound
        }) {
            return index
        }
        return max(0, paragraphs.count - 1)
    }
}

enum MorphEditorTokenizer {
    static func tokenize(_ text: String) -> MorphEditorDocument {
        var paragraphs: [MorphEditorParagraph] = []
        var currentWords: [MorphEditorWord] = []
        var paragraphStart = 0
        var wordStart: String.Index?
        var wordIndex = 0
        var i = text.startIndex

        func flushWord(at end: String.Index) {
            guard let start = wordStart else { return }
            let range = start.utf16Offset(in: text)..<end.utf16Offset(in: text)
            guard range.lowerBound < range.upperBound else {
                wordStart = nil
                return
            }
            let token = String(text[start..<end])
            currentWords.append(
                MorphEditorWord(id: wordIndex, wordIndex: wordIndex,
                                range: range, text: token)
            )
            wordIndex += 1
            wordStart = nil
        }

        while i < text.endIndex {
            let character = text[i]
            if character == "\n" {
                flushWord(at: i)
                let position = i.utf16Offset(in: text)
                paragraphs.append(
                    MorphEditorParagraph(id: paragraphs.count,
                                         words: currentWords,
                                         range: paragraphStart..<position)
                )
                currentWords = []
                paragraphStart = position + 1
            } else if character.isWhitespace {
                flushWord(at: i)
            } else if wordStart == nil {
                wordStart = i
            }
            i = text.index(after: i)
        }

        flushWord(at: text.endIndex)
        let end = text.utf16.count
        paragraphs.append(
            MorphEditorParagraph(id: paragraphs.count, words: currentWords,
                                 range: paragraphStart..<end)
        )

        return MorphEditorDocument(words: paragraphs.flatMap(\.words),
                                   paragraphs: paragraphs,
                                   textLength: end)
    }
}
