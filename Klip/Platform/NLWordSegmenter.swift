import Foundation
import NaturalLanguage

nonisolated struct NLWordSegmenter: WordSegmenter, Sendable {
    func segments(of text: String, script: Script) -> [String] {
        guard !text.isEmpty else { return [] }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(script == .thai ? .thai : .english)
        tokenizer.string = text

        var result: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let token = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !token.isEmpty {
                result.append(token)
            }
            return true
        }
        return result
    }
}
