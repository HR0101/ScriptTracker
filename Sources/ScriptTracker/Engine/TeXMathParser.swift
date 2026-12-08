import Foundation
import CoreGraphics

public enum ScriptTextSegment: Equatable, Sendable {
    case text(String)
    case math(latex: String, isDisplay: Bool)
}

public enum MathTextStyle: Equatable, Sendable {
    case italic
    case upright
    case bold
    case blackboard
}

public enum MathAccentKind: Equatable, Sendable {
    case hat
    case bar
    case tilde
    case vec
    case dot
    case ddot
    case underline
}

public indirect enum MathNode: Equatable, Sendable {
    case symbol(String, style: MathTextStyle)
    case number(String)
    case operatorSymbol(String)
    case fraction(numerator: [MathNode], denominator: [MathNode])
    case sqrt(index: [MathNode]?, radicand: [MathNode])
    case script(base: [MathNode], sup: [MathNode]?, sub: [MathNode]?)
    case bigOperator(symbol: String, lower: [MathNode]?, upper: [MathNode]?)
    case accent(kind: MathAccentKind, body: [MathNode])
    case delimited(left: String, right: String, body: [MathNode])
    case matrix(rows: [[[MathNode]]], left: String, right: String)
    case space(CGFloat)
    case text(String)
}

public enum TeXMathParser {

    // MARK: - Segment Extraction ($...$, $$...$$, \(...\), \[...\])

    public static func extractSegments(from input: String) -> [ScriptTextSegment] {
        guard !input.isEmpty else { return [] }
        let chars = Array(input)
        let n = chars.count
        var segments: [ScriptTextSegment] = []
        var textBuffer = ""
        var i = 0

        func flushText() {
            if !textBuffer.isEmpty {
                segments.append(.text(textBuffer))
                textBuffer = ""
            }
        }

        while i < n {
            // Escaped \$ -> literal $
            if chars[i] == "\\", i + 1 < n, chars[i + 1] == "$" {
                textBuffer.append("$")
                i += 2
                continue
            }

            // Display math: $$...$$
            if chars[i] == "$", i + 1 < n, chars[i + 1] == "$" {
                if let closeIdx = findClosingDoubleDollar(in: chars, from: i + 2) {
                    let latex = String(chars[(i + 2)..<closeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !latex.isEmpty {
                        flushText()
                        segments.append(.math(latex: latex, isDisplay: true))
                        i = closeIdx + 2
                        continue
                    }
                }
            }

            // Display math: \[...\]
            if chars[i] == "\\", i + 1 < n, chars[i + 1] == "[" {
                if let closeIdx = findClosingBackslashPair(in: chars, from: i + 2, closing: "]") {
                    let latex = String(chars[(i + 2)..<closeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !latex.isEmpty {
                        flushText()
                        segments.append(.math(latex: latex, isDisplay: true))
                        i = closeIdx + 2
                        continue
                    }
                }
            }

            // Inline math: \(...\)
            if chars[i] == "\\", i + 1 < n, chars[i + 1] == "(" {
                if let closeIdx = findClosingBackslashPair(in: chars, from: i + 2, closing: ")") {
                    let latex = String(chars[(i + 2)..<closeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !latex.isEmpty {
                        flushText()
                        segments.append(.math(latex: latex, isDisplay: false))
                        i = closeIdx + 2
                        continue
                    }
                }
            }

            // Inline math: $...$
            if chars[i] == "$" {
                if let closeIdx = findClosingSingleDollar(in: chars, from: i + 1) {
                    let rawInner = String(chars[(i + 1)..<closeIdx])
                    let latex = rawInner.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !latex.isEmpty && !looksLikeCurrencySpan(rawInner) {
                        flushText()
                        segments.append(.math(latex: latex, isDisplay: false))
                        i = closeIdx + 1
                        continue
                    }
                }
            }

            textBuffer.append(chars[i])
            i += 1
        }

        flushText()
        return segments
    }

    public static func containsMath(_ text: String) -> Bool {
        extractSegments(from: text).contains {
            if case .math = $0 { return true }
            return false
        }
    }

    public static func mathRanges(in text: String) -> [NSRange] {
        guard !text.isEmpty else { return [] }
        let chars = Array(text)
        let n = chars.count
        var ranges: [NSRange] = []
        var utf16Offsets = [Int](repeating: 0, count: n + 1)
        for idx in 0..<n {
            utf16Offsets[idx + 1] = utf16Offsets[idx] + String(chars[idx]).utf16.count
        }

        var i = 0
        while i < n {
            if chars[i] == "\\", i + 1 < n, chars[i + 1] == "$" {
                i += 2
                continue
            }
            if chars[i] == "$", i + 1 < n, chars[i + 1] == "$",
               let closeIdx = findClosingDoubleDollar(in: chars, from: i + 2) {
                let start = utf16Offsets[i]
                let end = utf16Offsets[closeIdx + 2]
                ranges.append(NSRange(location: start, length: end - start))
                i = closeIdx + 2
                continue
            }
            if chars[i] == "\\", i + 1 < n, chars[i + 1] == "[",
               let closeIdx = findClosingBackslashPair(in: chars, from: i + 2, closing: "]") {
                let start = utf16Offsets[i]
                let end = utf16Offsets[closeIdx + 2]
                ranges.append(NSRange(location: start, length: end - start))
                i = closeIdx + 2
                continue
            }
            if chars[i] == "\\", i + 1 < n, chars[i + 1] == "(",
               let closeIdx = findClosingBackslashPair(in: chars, from: i + 2, closing: ")") {
                let start = utf16Offsets[i]
                let end = utf16Offsets[closeIdx + 2]
                ranges.append(NSRange(location: start, length: end - start))
                i = closeIdx + 2
                continue
            }
            if chars[i] == "$",
               let closeIdx = findClosingSingleDollar(in: chars, from: i + 1) {
                let rawInner = String(chars[(i + 1)..<closeIdx])
                if !rawInner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !looksLikeCurrencySpan(rawInner) {
                    let start = utf16Offsets[i]
                    let end = utf16Offsets[closeIdx + 1]
                    ranges.append(NSRange(location: start, length: end - start))
                    i = closeIdx + 1
                    continue
                }
            }
            i += 1
        }
        return ranges
    }

    private static func findClosingDoubleDollar(in chars: [Character], from start: Int) -> Int? {
        var j = start
        while j + 1 < chars.count {
            if chars[j] == "\\" {
                j += 2
                continue
            }
            if chars[j] == "$", chars[j + 1] == "$" {
                return j
            }
            j += 1
        }
        return nil
    }

    private static func findClosingBackslashPair(in chars: [Character], from start: Int, closing: Character) -> Int? {
        var j = start
        while j + 1 < chars.count {
            if chars[j] == "\\", chars[j + 1] == closing {
                return j
            }
            j += 1
        }
        return nil
    }

    private static func findClosingSingleDollar(in chars: [Character], from start: Int) -> Int? {
        guard start < chars.count else { return nil }
        if chars[start] == "$" { return nil }
        var j = start
        while j < chars.count {
            if chars[j] == "\n" { return nil }
            if chars[j] == "\\" {
                j += 2
                continue
            }
            if chars[j] == "$" {
                return j
            }
            j += 1
        }
        return nil
    }

    private static func looksLikeCurrencySpan(_ inner: String) -> Bool {
        // Avoid treating "$100 to $200" as math when it starts with digits and contains spaces + plain words without TeX operators
        let trimmed = inner.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        if trimmed.contains("\\") || trimmed.contains("^") || trimmed.contains("_") || trimmed.contains("=") || trimmed.contains("+") || trimmed.contains("-") || trimmed.contains("/") || trimmed.contains("*") || trimmed.contains("<") || trimmed.contains(">") {
            return false
        }
        if let first = trimmed.first, first.isNumber, trimmed.contains(" ") {
            return true
        }
        return false
    }

    // MARK: - Readable Unicode & Spoken Fallback

    public static func replaceMathWithReadableUnicode(in text: String) -> String {
        let segments = extractSegments(from: text)
        guard segments.contains(where: { if case .math = $0 { return true }; return false }) else {
            return text
        }
        return segments.map { seg in
            switch seg {
            case .text(let t): return t
            case .math(let latex, _): return toReadableUnicode(latex)
            }
        }.joined()
    }

    public static func toReadableUnicode(_ latex: String) -> String {
        let nodes = parse(latex)
        return renderNodesToUnicode(nodes)
    }

    private static func renderNodesToUnicode(_ nodes: [MathNode]) -> String {
        nodes.map(renderNodeToUnicode).joined()
    }

    private static func renderNodeToUnicode(_ node: MathNode) -> String {
        switch node {
        case .symbol(let s, _): return s
        case .number(let n): return n
        case .operatorSymbol(let op): return " \(op) "
        case .fraction(let num, let den):
            let n = renderNodesToUnicode(num)
            let d = renderNodesToUnicode(den)
            return "(\(n)/\(d))"
        case .sqrt(let index, let rad):
            let r = renderNodesToUnicode(rad)
            if let idx = index, !idx.isEmpty {
                return "\(toSuperscriptUnicode(renderNodesToUnicode(idx)))√(\(r))"
            }
            return "√(\(r))"
        case .script(let base, let sup, let sub):
            var out = renderNodesToUnicode(base)
            if let sub, !sub.isEmpty {
                out += toSubscriptUnicode(renderNodesToUnicode(sub))
            }
            if let sup, !sup.isEmpty {
                out += toSuperscriptUnicode(renderNodesToUnicode(sup))
            }
            return out
        case .bigOperator(let sym, let lower, let upper):
            var out = sym
            if let lower, !lower.isEmpty {
                out += "_\(renderNodesToUnicode(lower))"
            }
            if let upper, !upper.isEmpty {
                out += "^\(renderNodesToUnicode(upper))"
            }
            return out + " "
        case .accent(let kind, let body):
            let b = renderNodesToUnicode(body)
            switch kind {
            case .hat: return b + "\u{0302}"
            case .bar: return b + "\u{0304}"
            case .tilde: return b + "\u{0303}"
            case .vec: return b + "\u{20D7}"
            case .dot: return b + "\u{0307}"
            case .ddot: return b + "\u{0308}"
            case .underline: return b
            }
        case .delimited(let l, let r, let body):
            return "\(l)\(renderNodesToUnicode(body))\(r)"
        case .matrix(let rows, let l, let r):
            let body = rows.map { row in
                row.map { renderNodesToUnicode($0) }.joined(separator: ", ")
            }.joined(separator: "; ")
            return "\(l)\(body)\(r)"
        case .space:
            return " "
        case .text(let t):
            return t
        }
    }

    private static func toSuperscriptUnicode(_ s: String) -> String {
        let map: [Character: Character] = [
            "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
            "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
            "+": "⁺", "-": "⁻", "−": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
            "n": "ⁿ", "i": "ⁱ", "T": "ᵀ"
        ]
        var result = ""
        for ch in s {
            if let mapped = map[ch] {
                result.append(mapped)
            } else {
                return "^(\(s))"
            }
        }
        return result
    }

    private static func toSubscriptUnicode(_ s: String) -> String {
        let map: [Character: Character] = [
            "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
            "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
            "+": "₊", "-": "₋", "−": "₋", "=": "₌", "(": "₍", ")": "₎",
            "i": "ᵢ", "j": "ⱼ", "k": "ₖ", "n": "ₙ", "m": "ₘ", "t": "ₜ", "x": "ₓ"
        ]
        var result = ""
        for ch in s {
            if let mapped = map[ch] {
                result.append(mapped)
            } else {
                return "_\(s)"
            }
        }
        return result
    }

    // MARK: - Recursive TeX AST Parser

    public static func parse(_ latex: String) -> [MathNode] {
        var parser = ParserState(chars: Array(latex))
        return parser.parseSequence(stopAtClosingBrace: false, stopAtRight: false, stopAtEndEnv: nil, depth: 0)
    }

    private struct ParserState {
        let chars: [Character]
        var pos: Int = 0
        let maxDepth: Int = 24

        var isAtEnd: Bool { pos >= chars.count }

        mutating func skipWhitespace() {
            while pos < chars.count, chars[pos].isWhitespace {
                pos += 1
            }
        }

        mutating func peek() -> Character? {
            pos < chars.count ? chars[pos] : nil
        }

        mutating func parseSequence(
            stopAtClosingBrace: Bool,
            stopAtRight: Bool,
            stopAtEndEnv: String?,
            depth: Int
        ) -> [MathNode] {
            guard depth < maxDepth else { return [] }
            var nodes: [MathNode] = []

            while !isAtEnd {
                skipWhitespace()
                guard let ch = peek() else { break }

                if stopAtClosingBrace && ch == "}" {
                    pos += 1
                    break
                }

                if stopAtRight && hasPrefix("\\right") {
                    break
                }

                if let env = stopAtEndEnv, hasPrefix("\\end{\(env)}") {
                    break
                }

                if stopAtEndEnv != nil && (ch == "&" || hasPrefix("\\\\")) {
                    break
                }

                guard let atom = parseAtom(depth: depth + 1) else {
                    break
                }

                // Check for attached ^ and _ scripts
                let attached = attachScripts(to: atom, depth: depth + 1)
                nodes.append(attached)
            }

            return nodes
        }

        private mutating func attachScripts(to atom: MathNode, depth: Int) -> MathNode {
            var sup: [MathNode]?
            var sub: [MathNode]?

            while true {
                let saved = pos
                skipWhitespace()
                guard let ch = peek() else {
                    pos = saved
                    break
                }
                if ch == "^", sup == nil {
                    pos += 1
                    sup = parseGroupOrSingleAtom(depth: depth + 1)
                } else if ch == "_", sub == nil {
                    pos += 1
                    sub = parseGroupOrSingleAtom(depth: depth + 1)
                } else {
                    pos = saved
                    break
                }
            }

            if sup == nil && sub == nil {
                return atom
            }

            if case .bigOperator(let sym, let existingLower, let existingUpper) = atom {
                return .bigOperator(
                    symbol: sym,
                    lower: sub ?? existingLower,
                    upper: sup ?? existingUpper
                )
            }

            return .script(base: [atom], sup: sup, sub: sub)
        }

        private mutating func parseGroupOrSingleAtom(depth: Int) -> [MathNode] {
            guard depth < maxDepth else { return [] }
            skipWhitespace()
            guard let ch = peek() else { return [] }
            if ch == "{" {
                pos += 1
                return parseSequence(stopAtClosingBrace: true, stopAtRight: false, stopAtEndEnv: nil, depth: depth + 1)
            }
            if let single = parseAtom(depth: depth + 1) {
                return [single]
            }
            return []
        }

        private mutating func parseOptionalBracketGroup(depth: Int) -> [MathNode]? {
            let saved = pos
            skipWhitespace()
            guard peek() == "[" else {
                pos = saved
                return nil
            }
            pos += 1
            var innerChars: [Character] = []
            var bracketDepth = 1
            while pos < chars.count {
                let c = chars[pos]
                pos += 1
                if c == "[" {
                    bracketDepth += 1
                    innerChars.append(c)
                } else if c == "]" {
                    bracketDepth -= 1
                    if bracketDepth == 0 { break }
                    innerChars.append(c)
                } else {
                    innerChars.append(c)
                }
            }
            var subParser = ParserState(chars: innerChars)
            return subParser.parseSequence(stopAtClosingBrace: false, stopAtRight: false, stopAtEndEnv: nil, depth: depth + 1)
        }

        private mutating func parseRawBraceString() -> String {
            skipWhitespace()
            guard peek() == "{" else { return "" }
            pos += 1
            var result = ""
            var braceDepth = 1
            while pos < chars.count {
                let c = chars[pos]
                pos += 1
                if c == "{" {
                    braceDepth += 1
                    result.append(c)
                } else if c == "}" {
                    braceDepth -= 1
                    if braceDepth == 0 { break }
                    result.append(c)
                } else {
                    result.append(c)
                }
            }
            return result
        }

        private mutating func parseAtom(depth: Int) -> MathNode? {
            guard depth < maxDepth else { return nil }
            skipWhitespace()
            guard let ch = peek() else { return nil }

            // Grouped expression { ... }
            if ch == "{" {
                pos += 1
                let inner = parseSequence(stopAtClosingBrace: true, stopAtRight: false, stopAtEndEnv: nil, depth: depth + 1)
                if inner.count == 1 { return inner[0] }
                return .delimited(left: "", right: "", body: inner)
            }

            if ch == "}" {
                pos += 1
                return nil
            }

            // TeX command \...
            if ch == "\\" {
                return parseCommand(depth: depth + 1)
            }

            // Number literal
            if ch.isNumber {
                var num = ""
                while pos < chars.count, (chars[pos].isNumber || chars[pos] == ".") {
                    num.append(chars[pos])
                    pos += 1
                }
                return .number(num)
            }

            // Operators & relations
            if let op = singleCharOperator(ch) {
                pos += 1
                return .operatorSymbol(op)
            }

            // Prime '
            if ch == "'" {
                pos += 1
                return .symbol("′", style: .upright)
            }

            // ASCII letter -> italic math variable
            if ch.isASCII && ch.isLetter {
                pos += 1
                return .symbol(String(ch), style: .italic)
            }

            // Punctuation / brackets / other characters
            pos += 1
            if ch == "," || ch == ";" || ch == ":" {
                return .symbol(String(ch) + " ", style: .upright)
            }
            return .symbol(String(ch), style: .upright)
        }

        private mutating func parseCommand(depth: Int) -> MathNode? {
            pos += 1 // consume '\'
            guard let next = peek() else { return nil }

            // Single-character escaped commands: \, \; \: \! \{ \} \| \\ \% \_ \$
            if !next.isLetter {
                pos += 1
                switch next {
                case ",": return .space(3)
                case ":": return .space(4)
                case ";": return .space(5)
                case "!": return .space(-2)
                case " ": return .space(4)
                case "{": return .symbol("{", style: .upright)
                case "}": return .symbol("}", style: .upright)
                case "|": return .symbol("‖", style: .upright)
                case "%": return .symbol("%", style: .upright)
                case "_": return .symbol("_", style: .upright)
                case "$": return .symbol("$", style: .upright)
                case "&": return .symbol("&", style: .upright)
                case "#": return .symbol("#", style: .upright)
                default: return .symbol(String(next), style: .upright)
                }
            }

            // Multi-letter command name
            var name = ""
            while pos < chars.count, chars[pos].isLetter {
                name.append(chars[pos])
                pos += 1
            }

            switch name {
            case "frac", "dfrac", "tfrac", "cfrac":
                let num = parseGroupOrSingleAtom(depth: depth + 1)
                let den = parseGroupOrSingleAtom(depth: depth + 1)
                return .fraction(numerator: num, denominator: den)

            case "binom", "dbinom", "tbinom":
                let top = parseGroupOrSingleAtom(depth: depth + 1)
                let bot = parseGroupOrSingleAtom(depth: depth + 1)
                return .matrix(rows: [[top], [bot]], left: "(", right: ")")

            case "sqrt":
                let idx = parseOptionalBracketGroup(depth: depth + 1)
                let rad = parseGroupOrSingleAtom(depth: depth + 1)
                return .sqrt(index: idx, radicand: rad)

            case "hat", "widehat":
                return .accent(kind: .hat, body: parseGroupOrSingleAtom(depth: depth + 1))
            case "bar", "overline":
                return .accent(kind: .bar, body: parseGroupOrSingleAtom(depth: depth + 1))
            case "tilde", "widetilde":
                return .accent(kind: .tilde, body: parseGroupOrSingleAtom(depth: depth + 1))
            case "vec":
                return .accent(kind: .vec, body: parseGroupOrSingleAtom(depth: depth + 1))
            case "dot":
                return .accent(kind: .dot, body: parseGroupOrSingleAtom(depth: depth + 1))
            case "ddot":
                return .accent(kind: .ddot, body: parseGroupOrSingleAtom(depth: depth + 1))
            case "underline":
                return .accent(kind: .underline, body: parseGroupOrSingleAtom(depth: depth + 1))

            case "text", "textrm", "mbox":
                let raw = parseRawBraceString()
                return .text(raw)

            case "mathrm", "operatorname", "rm":
                let raw = parseRawBraceString()
                return .symbol(raw, style: .upright)

            case "mathbf", "boldsymbol", "bm", "bf":
                let body = parseGroupOrSingleAtom(depth: depth + 1)
                return restyleNodes(body, style: .bold)

            case "mathbb":
                let raw = parseRawBraceString()
                return .symbol(toBlackboardBold(raw), style: .blackboard)

            case "mathcal", "mathscr", "mathfrak":
                let raw = parseRawBraceString()
                return .symbol(raw, style: .italic)

            case "left":
                let leftDelim = parseDelimiterToken()
                let body = parseSequence(stopAtClosingBrace: false, stopAtRight: true, stopAtEndEnv: nil, depth: depth + 1)
                var rightDelim = ""
                if hasPrefix("\\right") {
                    pos += 6
                    rightDelim = parseDelimiterToken()
                }
                return .delimited(left: leftDelim, right: rightDelim, body: body)

            case "right":
                _ = parseDelimiterToken()
                return .space(0)

            case "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "displaystyle", "textstyle", "limits", "nolimits":
                return .space(0)

            case "quad":
                return .space(12)
            case "qquad":
                return .space(22)

            case "begin":
                let envName = parseRawBraceString()
                return parseEnvironment(envName, depth: depth + 1)

            // Big operators
            case "sum": return .bigOperator(symbol: "∑", lower: nil, upper: nil)
            case "prod": return .bigOperator(symbol: "∏", lower: nil, upper: nil)
            case "int": return .bigOperator(symbol: "∫", lower: nil, upper: nil)
            case "iint": return .bigOperator(symbol: "∬", lower: nil, upper: nil)
            case "iiint": return .bigOperator(symbol: "∭", lower: nil, upper: nil)
            case "oint": return .bigOperator(symbol: "∮", lower: nil, upper: nil)
            case "bigcup": return .bigOperator(symbol: "⋃", lower: nil, upper: nil)
            case "bigcap": return .bigOperator(symbol: "⋂", lower: nil, upper: nil)
            case "bigoplus": return .bigOperator(symbol: "⨁", lower: nil, upper: nil)
            case "bigotimes": return .bigOperator(symbol: "⨂", lower: nil, upper: nil)
            case "lim": return .bigOperator(symbol: "lim", lower: nil, upper: nil)
            case "limsup": return .bigOperator(symbol: "lim sup", lower: nil, upper: nil)
            case "liminf": return .bigOperator(symbol: "lim inf", lower: nil, upper: nil)
            case "argmax": return .bigOperator(symbol: "arg max", lower: nil, upper: nil)
            case "argmin": return .bigOperator(symbol: "arg min", lower: nil, upper: nil)
            case "max": return .bigOperator(symbol: "max", lower: nil, upper: nil)
            case "min": return .bigOperator(symbol: "min", lower: nil, upper: nil)
            case "sup": return .bigOperator(symbol: "sup", lower: nil, upper: nil)
            case "inf": return .bigOperator(symbol: "inf", lower: nil, upper: nil)

            default:
                if let op = TeXMathParser.operatorCommandMap[name] {
                    return .operatorSymbol(op)
                }
                if let sym = TeXMathParser.symbolCommandMap[name] {
                    let isItalic = TeXMathParser.italicGreekCommands.contains(name)
                    return .symbol(sym, style: isItalic ? .italic : .upright)
                }
                if TeXMathParser.uprightFunctionNames.contains(name) {
                    return .symbol(name, style: .upright)
                }
                return .symbol(name, style: .upright)
            }
        }

        private mutating func parseEnvironment(_ envName: String, depth: Int) -> MathNode {
            var rows: [[[MathNode]]] = []
            var currentRow: [[MathNode]] = []

            while !isAtEnd {
                if hasPrefix("\\end{\(envName)}") {
                    pos += "\\end{\(envName)}".count
                    break
                }
                let cell = parseSequence(stopAtClosingBrace: false, stopAtRight: false, stopAtEndEnv: envName, depth: depth + 1)
                currentRow.append(cell)

                if peek() == "&" {
                    pos += 1
                } else if hasPrefix("\\\\") {
                    pos += 2
                    rows.append(currentRow)
                    currentRow = []
                } else if hasPrefix("\\end{\(envName)}") {
                    pos += "\\end{\(envName)}".count
                    break
                } else {
                    break
                }
            }
            if !currentRow.isEmpty {
                rows.append(currentRow)
            }

            let delimiters: (String, String)
            switch envName {
            case "pmatrix": delimiters = ("(", ")")
            case "bmatrix": delimiters = ("[", "]")
            case "Bmatrix": delimiters = ("{", "}")
            case "vmatrix": delimiters = ("|", "|")
            case "Vmatrix": delimiters = ("‖", "‖")
            case "cases": delimiters = ("{", "")
            default: delimiters = ("", "")
            }
            return .matrix(rows: rows, left: delimiters.0, right: delimiters.1)
        }

        private mutating func parseDelimiterToken() -> String {
            skipWhitespace()
            guard let ch = peek() else { return "" }
            if ch == "." {
                pos += 1
                return ""
            }
            if ch == "\\" {
                pos += 1
                guard let next = peek() else { return "" }
                if !next.isLetter {
                    pos += 1
                    switch next {
                    case "{": return "{"
                    case "}": return "}"
                    case "|": return "‖"
                    default: return String(next)
                    }
                }
                var cmd = ""
                while pos < chars.count, chars[pos].isLetter {
                    cmd.append(chars[pos])
                    pos += 1
                }
                switch cmd {
                case "langle": return "⟨"
                case "rangle": return "⟩"
                case "lfloor": return "⌊"
                case "rfloor": return "⌋"
                case "lceil": return "⌈"
                case "rceil": return "⌉"
                case "lvert", "rvert", "vert": return "|"
                case "lVert", "rVert", "Vert": return "‖"
                default: return ""
                }
            }
            pos += 1
            return String(ch)
        }

        private func hasPrefix(_ str: String) -> Bool {
            let target = Array(str)
            guard pos + target.count <= chars.count else { return false }
            for idx in 0..<target.count {
                if chars[pos + idx] != target[idx] { return false }
            }
            return true
        }

        private func singleCharOperator(_ ch: Character) -> String? {
            switch ch {
            case "+": return "+"
            case "-": return "−"
            case "=": return "="
            case "<": return "<"
            case ">": return ">"
            case "*": return "∗"
            default: return nil
            }
        }

        private func restyleNodes(_ nodes: [MathNode], style: MathTextStyle) -> MathNode {
            if nodes.count == 1, case .symbol(let s, _) = nodes[0] {
                return .symbol(s, style: style)
            }
            let mapped = nodes.map { node -> MathNode in
                if case .symbol(let s, _) = node {
                    return .symbol(s, style: style)
                }
                return node
            }
            return .delimited(left: "", right: "", body: mapped)
        }

        private func toBlackboardBold(_ raw: String) -> String {
            let map: [Character: String] = [
                "R": "ℝ", "N": "ℕ", "Z": "ℤ", "Q": "ℚ", "C": "ℂ",
                "E": "𝔼", "P": "ℙ", "H": "ℍ", "F": "𝔽", "K": "𝕂", "1": "𝟙"
            ]
            return raw.map { map[$0] ?? String($0) }.joined()
        }
    }

    // MARK: - TeX Symbol Dictionaries

    private static let italicGreekCommands: Set<String> = [
        "alpha", "beta", "gamma", "delta", "epsilon", "varepsilon", "zeta", "eta",
        "theta", "vartheta", "iota", "kappa", "lambda", "mu", "nu", "xi",
        "pi", "varpi", "rho", "varrho", "sigma", "varsigma", "tau", "upsilon",
        "phi", "varphi", "chi", "psi", "omega"
    ]

    private static let uprightFunctionNames: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc",
        "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh",
        "log", "ln", "exp", "det", "dim", "ker", "rank", "tr",
        "Pr", "Var", "Cov", "gcd", "mod", "bmod", "deg", "hom", "arg"
    ]

    private static let operatorCommandMap: [String: String] = [
        "times": "×", "cdot": "·", "div": "÷", "pm": "±", "mp": "∓",
        "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠",
        "approx": "≈", "equiv": "≡", "sim": "∼", "simeq": "≃", "cong": "≅",
        "propto": "∝", "ll": "≪", "gg": "≫",
        "in": "∈", "notin": "∉", "ni": "∋",
        "subset": "⊂", "subseteq": "⊆", "supset": "⊃", "supseteq": "⊇",
        "cup": "∪", "cap": "∩", "setminus": "∖", "oplus": "⊕", "otimes": "⊗",
        "circ": "∘", "bullet": "•", "star": "⋆", "ast": "∗",
        "to": "→", "rightarrow": "→", "leftarrow": "←", "leftrightarrow": "↔",
        "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔",
        "implies": "⟹", "iff": "⟺", "mapsto": "↦", "longrightarrow": "⟶",
        "land": "∧", "wedge": "∧", "lor": "∨", "vee": "∨",
        "mid": "|", "parallel": "∥", "perp": "⊥"
    ]

    private static let symbolCommandMap: [String: String] = [
        // Lowercase Greek
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ",
        "epsilon": "ϵ", "varepsilon": "ε", "zeta": "ζ", "eta": "η",
        "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ",
        "pi": "π", "varpi": "ϖ", "rho": "ρ", "varrho": "ϱ",
        "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ",
        "phi": "ϕ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        // Uppercase Greek
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ",
        "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ",
        "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        // Special math symbols
        "infty": "∞", "partial": "∂", "nabla": "∇",
        "forall": "∀", "exists": "∃", "nexists": "∄", "neg": "¬", "lnot": "¬",
        "emptyset": "∅", "varnothing": "∅",
        "dots": "…", "ldots": "…", "cdots": "⋯", "vdots": "⋮", "ddots": "⋱",
        "prime": "′", "angle": "∠", "triangle": "△", "degree": "°",
        "ell": "ℓ", "hbar": "ℏ", "Re": "ℜ", "Im": "ℑ", "aleph": "ℵ",
        "therefore": "∴", "because": "∵", "top": "⊤", "bot": "⊥"
    ]
}
