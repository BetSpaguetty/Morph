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

    /// Palavra ativa a partir do offset UTF-16 do caret. O caret só fica dentro
    /// do parágrafo atual; em linhas vazias não há palavra ativa.
    func activeWord(at caret: Int) -> ActiveWord? {
        guard !words.isEmpty else { return nil }
        let clamped = max(0, min(caret, textLength))
        let paragraph = paragraphs[paragraphIndex(at: clamped)]
        guard !paragraph.words.isEmpty else { return nil }

        if let word = paragraph.words.first(where: {
            $0.range.lowerBound <= clamped && clamped <= $0.range.upperBound
        }) {
            let offset = max(0, min(clamped - word.range.lowerBound,
                                   word.text.utf16.count))
            return ActiveWord(word: word, offset: offset)
        }

        if let previous = paragraph.words.last(where: { $0.range.upperBound <= clamped }) {
            return ActiveWord(word: previous, offset: previous.text.utf16.count)
        }

        if let next = paragraph.words.first(where: { $0.range.lowerBound >= clamped }) {
            return ActiveWord(word: next, offset: 0)
        }

        return nil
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
