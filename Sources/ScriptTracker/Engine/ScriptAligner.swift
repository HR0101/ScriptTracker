import Foundation

public final class ScriptAligner {
    public private(set) var script: ParsedScript
    public private(set) var currentTokenIndex: Int = 0
    public private(set) var currentSentenceIndex: Int = 0

    private var phoneticChars: [Character] = []
    private var charToTokenIndex: [Int] = []
    private var tokenStartCharOffset: [Int] = []
    private var tokenEndCharOffset: [Int] = []

    private var consecutiveLowConfidenceCount: Int = 0
    private var pendingJumpCharOffset: Int?
    private var pendingJumpConfirmations: Int = 0

    public init(script: ParsedScript = .empty) {
        self.script = script
        rebuildIndex()
    }

    public func load(script: ParsedScript) {
        self.script = script
        rebuildIndex()
        reset()
    }

    public func reset() {
        currentTokenIndex = 0
        currentSentenceIndex = 0
        consecutiveLowConfidenceCount = 0
        clearPendingJump()
    }

    @discardableResult
    public func jumpTo(sentenceIndex: Int) -> TrackingMatchResult {
        guard !script.sentences.isEmpty else {
            reset()
            return TrackingMatchResult(tokenIndex: 0, sentenceIndex: 0, confidence: 0, matchedSnippet: "", didJump: false)
        }
        let clampedSentence = min(max(sentenceIndex, 0), script.sentences.count - 1)
        let sentence = script.sentences[clampedSentence]
        currentSentenceIndex = clampedSentence
        if script.tokens.isEmpty {
            currentTokenIndex = 0
        } else {
            currentTokenIndex = min(max(sentence.tokenRange.lowerBound, 0), script.tokens.count - 1)
        }
        consecutiveLowConfidenceCount = 0
        clearPendingJump()
        return TrackingMatchResult(
            tokenIndex: currentTokenIndex,
            sentenceIndex: currentSentenceIndex,
            confidence: 1.0,
            matchedSnippet: sentence.text,
            didJump: true
        )
    }

    @discardableResult
    public func jumpTo(tokenIndex: Int) -> TrackingMatchResult {
        guard !script.tokens.isEmpty else {
            reset()
            return TrackingMatchResult(tokenIndex: 0, sentenceIndex: 0, confidence: 0, matchedSnippet: "", didJump: false)
        }
        let clampedToken = min(max(tokenIndex, 0), script.tokens.count - 1)
        currentTokenIndex = clampedToken
        let rawSentence = script.tokens[clampedToken].sentenceIndex
        currentSentenceIndex = script.sentences.indices.contains(rawSentence)
            ? rawSentence
            : min(max(rawSentence, 0), max(0, script.sentences.count - 1))
        consecutiveLowConfidenceCount = 0
        clearPendingJump()
        return TrackingMatchResult(
            tokenIndex: currentTokenIndex,
            sentenceIndex: currentSentenceIndex,
            confidence: 1.0,
            matchedSnippet: script.tokens[clampedToken].text,
            didJump: true
        )
    }

    @discardableResult
    public func stepSentence(by delta: Int) -> TrackingMatchResult {
        return jumpTo(sentenceIndex: currentSentenceIndex + delta)
    }

    public func update(recognizedText: String, isFinal: Bool) -> TrackingMatchResult {
        guard !script.tokens.isEmpty, !phoneticChars.isEmpty else {
            return TrackingMatchResult(
                tokenIndex: currentTokenIndex,
                sentenceIndex: currentSentenceIndex,
                confidence: 0,
                matchedSnippet: "",
                didJump: false
            )
        }

        let fullQuery = TextNormalizer.toPhoneticHiragana(recognizedText)
        guard fullQuery.count >= 2 else {
            return currentResult(confidence: 0, snippet: snippetAround(tokenIndex: currentTokenIndex), didJump: false)
        }

        // 近傍追従には直近22文字、遠方ジャンプ判定には文脈を含む最大44文字を使用
        let localQueryStr = fullQuery.count > 22 ? String(fullQuery.suffix(22)) : fullQuery
        let localQuery = Array(localQueryStr)

        let contextQueryStr = fullQuery.count > 44 ? String(fullQuery.suffix(44)) : fullQuery
        let contextQuery = Array(contextQueryStr)

        let currentCharPos = currentCharOffset()

        // 1. 狭い近傍ウィンドウ（現在の文〜次の文）で文脈優先のローカル探索
        let localStart = max(0, currentCharPos - 14)
        let localEnd = min(phoneticChars.count, currentCharPos + 92)

        let localMatch: WindowCandidate?
        if localStart < localEnd {
            localMatch = searchBestMatch(
                query: localQuery,
                searchStart: localStart,
                searchEnd: localEnd,
                anchorCharPos: currentCharPos,
                applyForwardBias: true
            ).best
        } else {
            localMatch = nil
        }

        let minLocalThreshold: Double = localQuery.count <= 4 ? 0.56 : 0.44

        if let best = localMatch, best.rawScore >= minLocalThreshold {
            let charDelta = best.endCharOffset - currentCharPos
            let maxSingleStepChars = localQuery.count < 8 ? 42 : 88

            // 短い単語だけで1文以上先へ急に飛ばないように制限
            if charDelta <= maxSingleStepChars {
                consecutiveLowConfidenceCount = 0
                clearPendingJump()

                let candidateToken = tokenIndex(forCharOffset: best.endCharOffset)
                guard script.tokens.indices.contains(candidateToken) else {
                    return currentResult(confidence: best.rawScore, snippet: snippetAround(tokenIndex: currentTokenIndex), didJump: false)
                }

                // 言い直し・ノイズによる微小な逆戻りを抑止
                if candidateToken < currentTokenIndex {
                    let backtrackTokens = currentTokenIndex - candidateToken
                    if backtrackTokens <= 4 && best.rawScore < 0.82 {
                        return currentResult(
                            confidence: best.rawScore,
                            snippet: snippetAround(tokenIndex: currentTokenIndex),
                            didJump: false
                        )
                    }
                }

                applyTokenPosition(candidateToken)
                return currentResult(
                    confidence: min(1.0, best.rawScore),
                    snippet: snippetAround(tokenIndex: candidateToken),
                    didJump: false
                )
            }
        }

        // 2. 意図的な節スキップ回復のための厳格なグローバル探索（文脈長・一意性・2回連続一致が必須）
        consecutiveLowConfidenceCount += 1
        let hasEnoughContext = contextQuery.count >= 14
        let shouldScanGlobal = hasEnoughContext && (
            consecutiveLowConfidenceCount >= 3 || (isFinal && contextQuery.count >= 18)
        )

        if shouldScanGlobal {
            let globalResult = searchBestMatch(
                query: contextQuery,
                searchStart: 0,
                searchEnd: phoneticChars.count,
                anchorCharPos: currentCharPos,
                applyForwardBias: false
            )

            let globalThreshold: Double = contextQuery.count >= 22 ? 0.68 : 0.74
            let minUniquenessMargin: Double = 0.07

            if let globalBest = globalResult.best,
               globalBest.rawScore >= globalThreshold {
                let secondBestScore = globalResult.secondBest?.rawScore ?? 0.0
                let isUniqueEnough = (globalBest.rawScore - secondBestScore) >= minUniquenessMargin

                if isUniqueEnough {
                    let targetChar = globalBest.endCharOffset
                    let isStrongFinalMatch = isFinal && contextQuery.count >= 20 && globalBest.rawScore >= 0.84

                    if let pending = pendingJumpCharOffset,
                       targetChar >= pending - 10 && targetChar <= pending + 48 {
                        pendingJumpConfirmations += 1
                        pendingJumpCharOffset = targetChar
                    } else {
                        pendingJumpCharOffset = targetChar
                        pendingJumpConfirmations = 1
                    }

                    if pendingJumpConfirmations >= 2 || isStrongFinalMatch {
                        let jumpedToken = tokenIndex(forCharOffset: targetChar)
                        if script.tokens.indices.contains(jumpedToken) {
                            consecutiveLowConfidenceCount = 0
                            clearPendingJump()
                            applyTokenPosition(jumpedToken)
                            return currentResult(
                                confidence: min(1.0, globalBest.rawScore),
                                snippet: snippetAround(tokenIndex: jumpedToken),
                                didJump: true
                            )
                        }
                    }
                }
            }
        }

        return currentResult(
            confidence: localMatch?.rawScore ?? 0,
            snippet: snippetAround(tokenIndex: currentTokenIndex),
            didJump: false
        )
    }

    private func applyTokenPosition(_ tokenIdx: Int) {
        guard script.tokens.indices.contains(tokenIdx) else { return }
        currentTokenIndex = tokenIdx
        let nextSentenceIndex = script.tokens[tokenIdx].sentenceIndex
        if script.sentences.indices.contains(nextSentenceIndex) {
            currentSentenceIndex = nextSentenceIndex
        } else if !script.sentences.isEmpty {
            currentSentenceIndex = min(max(nextSentenceIndex, 0), script.sentences.count - 1)
        } else {
            currentSentenceIndex = 0
        }
    }

    private func clearPendingJump() {
        pendingJumpCharOffset = nil
        pendingJumpConfirmations = 0
    }

    private func rebuildIndex() {
        phoneticChars.removeAll(keepingCapacity: true)
        charToTokenIndex.removeAll(keepingCapacity: true)
        tokenStartCharOffset = Array(repeating: 0, count: script.tokens.count)
        tokenEndCharOffset = Array(repeating: 0, count: script.tokens.count)

        for (index, token) in script.tokens.enumerated() {
            let start = phoneticChars.count
            tokenStartCharOffset[index] = start

            let chars = Array(token.phonetic)
            for ch in chars {
                phoneticChars.append(ch)
                charToTokenIndex.append(index)
            }
            tokenEndCharOffset[index] = max(start, phoneticChars.count - 1)
        }
    }

    private func currentCharOffset() -> Int {
        guard !phoneticChars.isEmpty,
              currentTokenIndex >= 0,
              currentTokenIndex < tokenStartCharOffset.count else {
            return 0
        }
        return min(max(tokenStartCharOffset[currentTokenIndex], 0), phoneticChars.count - 1)
    }

    private func tokenIndex(forCharOffset offset: Int) -> Int {
        guard !charToTokenIndex.isEmpty else { return 0 }
        let clamped = min(max(offset, 0), charToTokenIndex.count - 1)
        return charToTokenIndex[clamped]
    }

    private func currentResult(confidence: Double, snippet: String, didJump: Bool) -> TrackingMatchResult {
        TrackingMatchResult(
            tokenIndex: currentTokenIndex,
            sentenceIndex: currentSentenceIndex,
            confidence: confidence,
            matchedSnippet: snippet,
            didJump: didJump
        )
    }

    private func snippetAround(tokenIndex: Int) -> String {
        guard !script.tokens.isEmpty else { return "" }
        let clamped = min(max(tokenIndex, 0), script.tokens.count - 1)
        let sentenceIdx = script.tokens[clamped].sentenceIndex
        if script.sentences.indices.contains(sentenceIdx) {
            return script.sentences[sentenceIdx].text
        }
        return script.tokens[clamped].text
    }

    private struct WindowCandidate {
        let startCharOffset: Int
        let endCharOffset: Int
        let rawScore: Double
        let biasedScore: Double
    }

    private func searchBestMatch(
        query: [Character],
        searchStart: Int,
        searchEnd: Int,
        anchorCharPos: Int,
        applyForwardBias: Bool
    ) -> (best: WindowCandidate?, secondBest: WindowCandidate?) {
        let qLen = query.count
        guard qLen >= 2, searchEnd > searchStart else { return (nil, nil) }

        let queryBigrams = buildBigrams(query)
        let windowLen = min(qLen, searchEnd - searchStart)
        guard windowLen >= 2 else { return (nil, nil) }

        let maxStart = searchEnd - windowLen
        let step = (searchEnd - searchStart) > 400 ? 2 : 1

        var best: WindowCandidate?
        var secondBest: WindowCandidate?

        var pos = searchStart
        while pos <= maxStart {
            let slice = Array(phoneticChars[pos..<(pos + windowLen)])
            let dice = diceSimilarity(queryBigrams: queryBigrams, candidate: slice)
            let contiguous = longestCommonSubstringRatio(query: query, candidate: slice)
            let tailBonus = tailOverlapScore(query: query, candidate: slice)

            // 語順を保つ連続一致（contiguous）を組み込み、単語の偶然一致での誤ジャンプを防ぐ
            let rawScore = min(1.0, dice * 0.50 + contiguous * 0.32 + tailBonus * 0.18)

            let endOffset = pos + windowLen - 1
            var biased = rawScore
            if applyForwardBias {
                let delta = endOffset - anchorCharPos
                if delta >= 0 && delta <= 45 {
                    biased += 0.08 * (1.0 - Double(delta) / 45.0)
                } else if delta < 0 {
                    biased -= min(0.12, 0.05 + Double(-delta) / 200.0)
                } else {
                    biased -= min(0.14, Double(delta - 45) / 400.0)
                }
            }

            let candidate = WindowCandidate(
                startCharOffset: pos,
                endCharOffset: endOffset,
                rawScore: rawScore,
                biasedScore: biased
            )

            if best == nil || candidate.biasedScore > best!.biasedScore {
                if let prevBest = best, abs(prevBest.endCharOffset - candidate.endCharOffset) > windowLen {
                    if secondBest == nil || prevBest.rawScore > secondBest!.rawScore {
                        secondBest = prevBest
                    }
                }
                best = candidate
            } else if let currentBest = best,
                      abs(currentBest.endCharOffset - candidate.endCharOffset) > windowLen {
                if secondBest == nil || candidate.rawScore > secondBest!.rawScore {
                    secondBest = candidate
                }
            }

            pos += step
        }

        return (best, secondBest)
    }

    private func buildBigrams(_ chars: [Character]) -> [String: Int] {
        var counts: [String: Int] = [:]
        guard chars.count >= 2 else { return counts }
        for i in 0..<(chars.count - 1) {
            let key = String([chars[i], chars[i + 1]])
            counts[key, default: 0] += 1
        }
        return counts
    }

    private func diceSimilarity(queryBigrams: [String: Int], candidate: [Character]) -> Double {
        guard candidate.count >= 2, !queryBigrams.isEmpty else { return 0 }
        var remaining = queryBigrams
        var intersection = 0
        let candidateCount = candidate.count - 1

        for i in 0..<candidateCount {
            let key = String([candidate[i], candidate[i + 1]])
            if let count = remaining[key], count > 0 {
                intersection += 1
                remaining[key] = count - 1
            }
        }

        let queryTotal = queryBigrams.values.reduce(0, +)
        guard queryTotal + candidateCount > 0 else { return 0 }
        return Double(2 * intersection) / Double(queryTotal + candidateCount)
    }

    private func longestCommonSubstringRatio(query: [Character], candidate: [Character]) -> Double {
        let m = query.count
        let n = candidate.count
        guard m > 0, n > 0 else { return 0 }

        var prev = [Int](repeating: 0, count: n + 1)
        var curr = [Int](repeating: 0, count: n + 1)
        var maxLen = 0

        for i in 1...m {
            let qChar = query[i - 1]
            for j in 1...n {
                if qChar == candidate[j - 1] {
                    let val = prev[j - 1] + 1
                    curr[j] = val
                    if val > maxLen {
                        maxLen = val
                    }
                } else {
                    curr[j] = 0
                }
            }
            swap(&prev, &curr)
        }

        return Double(maxLen) / Double(min(m, n))
    }

    private func tailOverlapScore(query: [Character], candidate: [Character]) -> Double {
        let checkLen = min(4, min(query.count, candidate.count))
        guard checkLen > 0 else { return 0 }
        var matches = 0
        for i in 1...checkLen {
            if query[query.count - i] == candidate[candidate.count - i] {
                matches += 1
            }
        }
        return Double(matches) / Double(checkLen)
    }
}
