import CoreFoundation
import Foundation

public enum TextNormalizer {
    private static let removableCharacters: CharacterSet = {
        var set = CharacterSet.whitespacesAndNewlines
        set.formUnion(.punctuationCharacters)
        set.formUnion(.symbols)
        set.insert(charactersIn: "「」『』（）()【】[]［］、。,.!?！？・〜ー―‐-—…：:;；\"'’‘`")
        return set
    }()

    public static func normalize(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        let transformed = (text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text).lowercased()

        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(transformed.unicodeScalars.count)
        for scalar in transformed.unicodeScalars {
            if !removableCharacters.contains(scalar) {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    public static func toPhoneticHiragana(_ text: String) -> String {
        guard !text.isEmpty else { return "" }

        let preprocessed = PronunciationDictionary.removeFillers(
            PronunciationDictionary.expandTechnicalTerms(text)
        )
        let working = preprocessed.isEmpty ? text : preprocessed

        let nsText = working as NSString
        let totalLength = nsText.length
        guard totalLength > 0 else { return "" }

        let range = CFRange(location: 0, length: totalLength)
        let locale = Locale(identifier: "ja_JP") as CFLocale
        guard let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            working as CFString,
            range,
            kCFStringTokenizerUnitWord,
            locale
        ) else {
            return normalize(katakanaToHiragana(working))
        }

        var buffer = ""
        buffer.reserveCapacity(text.count * 2)
        var cursor = 0

        while true {
            let tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
            if tokenType.isEmpty {
                break
            }

            let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            guard tokenRange.location != kCFNotFound,
                  tokenRange.location >= 0,
                  tokenRange.length >= 0,
                  tokenRange.location <= totalLength,
                  tokenRange.length <= totalLength - tokenRange.location else {
                break
            }

            if tokenRange.location < cursor {
                continue
            }

            if tokenRange.location > cursor {
                let gap = nsText.substring(with: NSRange(location: cursor, length: tokenRange.location - cursor))
                buffer.append(katakanaToHiragana(gap))
            }

            let surface = nsText.substring(with: NSRange(location: tokenRange.location, length: tokenRange.length))
            if containsKanji(surface),
               let latinRef = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription),
               let latin = latinRef as? String {
                let hiragana = latinToHiragana(latin)
                buffer.append(hiragana.isEmpty ? katakanaToHiragana(surface) : hiragana)
            } else {
                buffer.append(katakanaToHiragana(surface))
            }

            cursor = tokenRange.location + tokenRange.length
        }

        if cursor < totalLength {
            let tail = nsText.substring(with: NSRange(location: cursor, length: totalLength - cursor))
            buffer.append(katakanaToHiragana(tail))
        }

        return normalize(buffer)
    }

    public static func tokenize(_ text: String, language: ScriptLanguage) -> [String] {
        guard !text.isEmpty else { return [] }

        switch language {
        case .japanese:
            return tokenizeLosslessJapanese(text)
        case .english:
            return tokenizeLosslessEnglish(text)
        }
    }

    private static func tokenizeLosslessJapanese(_ text: String) -> [String] {
        let nsText = text as NSString
        let totalLength = nsText.length
        guard totalLength > 0 else { return [] }

        let range = CFRange(location: 0, length: totalLength)
        let locale = Locale(identifier: "ja_JP") as CFLocale
        guard let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            text as CFString,
            range,
            kCFStringTokenizerUnitWordBoundary,
            locale
        ) else {
            return [text]
        }

        var tokens: [String] = []
        var cursor = 0

        while true {
            let tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
            if tokenType.isEmpty { break }

            let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            guard tokenRange.location != kCFNotFound,
                  tokenRange.location >= 0,
                  tokenRange.length >= 0,
                  tokenRange.location <= totalLength,
                  tokenRange.length <= totalLength - tokenRange.location else {
                break
            }

            if tokenRange.location < cursor {
                continue
            }

            if tokenRange.location > cursor {
                let gap = nsText.substring(with: NSRange(location: cursor, length: tokenRange.location - cursor))
                if !gap.isEmpty { tokens.append(gap) }
            }

            let token = nsText.substring(with: NSRange(location: tokenRange.location, length: tokenRange.length))
            if !token.isEmpty {
                tokens.append(token)
            }
            cursor = tokenRange.location + tokenRange.length
        }

        if cursor < totalLength {
            let tail = nsText.substring(with: NSRange(location: cursor, length: totalLength - cursor))
            if !tail.isEmpty { tokens.append(tail) }
        }

        return tokens.isEmpty ? [text] : tokens
    }

    private static func tokenizeLosslessEnglish(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""

        enum CharClass {
            case word
            case whitespace
            case other
        }

        func classify(_ ch: Character) -> CharClass {
            if ch.isWhitespace { return .whitespace }
            if ch.isLetter || ch.isNumber || ch == "'" || ch == "’" || ch == "-" { return .word }
            return .other
        }

        var lastClass: CharClass?
        for ch in text {
            let cls = classify(ch)
            if let prev = lastClass, prev != cls {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
            }
            current.append(ch)
            lastClass = cls
        }
        if !current.isEmpty {
            result.append(current)
        }

        var merged: [String] = []
        var i = 0
        while i < result.count {
            if i + 1 < result.count,
               result[i + 1].allSatisfy(\.isWhitespace) {
                merged.append(result[i] + result[i + 1])
                i += 2
            } else {
                merged.append(result[i])
                i += 1
            }
        }
        return merged.isEmpty ? [text] : merged
    }

    private static func containsKanji(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || v == 0x3005 {
                return true
            }
        }
        return false
    }

    private static func latinToHiragana(_ latin: String) -> String {
        latin.applyingTransform(.latinToHiragana, reverse: false) ?? latin
    }

    private static func katakanaToHiragana(_ text: String) -> String {
        text.applyingTransform(.hiraganaToKatakana, reverse: true) ?? text
    }
}
