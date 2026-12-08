import Foundation

public final class ScriptAligner {
    public private(set) var script: ParsedScript
    public private(set) var currentTokenIndex: Int = 0
    public private(set) var currentSentenceIndex: Int = 0

    private var phoneticChars: [Character] = []
    private var phoneticBigrams: [UInt64] = []
    private var charToTokenIndex: [Int] = []
    private var tokenStartCharOffset: [Int] = []
    private var tokenEndCharOffset: [Int] = []

    private var consecutiveLowConfidenceCount: Int = 0
    private var pendingJumpCharOffset: Int?
    private var pendingJumpConfirmations: Int = 0
    private var lastNonFinalQuery: String?
    private var lastMatchConfidence: Double = 0
    private var manualOverrideUntil: TimeInterval?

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
        lastNonFinalQuery = nil
        lastMatchConfidence = 0
        manualOverrideUntil = nil
        clearPendingJump()
    }

    public func registerManualOverride(until timestamp: TimeInterval) {
        manualOverrideUntil = timestamp
        consecutiveLowConfidenceCount = 0
        lastNonFinalQuery = nil
        clearPendingJump()
    }

    public func clearManualOverride() {
        manualOverrideUntil = nil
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
        update(recognizedText: recognizedText, isFinal: isFinal, at: nil)
    }

    public func update(recognizedText: String, isFinal: Bool, at timestamp: TimeInterval?) -> TrackingMatchResult {
        guard !script.tokens.isEmpty, !phoneticChars.isEmpty else {
            return TrackingMatchResult(
                tokenIndex: currentTokenIndex,
                sentenceIndex: currentSentenceIndex,
                confidence: 0,
                matchedSnippet: "",
                didJump: false
            )
        }

        let now = timestamp ?? Date().timeIntervalSinceReferenceDate
        if let overrideUntil = manualOverrideUntil {
            if now < overrideUntil {
                return currentResult(confidence: 0, snippet: snippetAround(tokenIndex: currentTokenIndex), didJump: false)
            } else {
                manualOverrideUntil = nil
            }
        }

        let fullQuery = TextNormalizer.toPhoneticHiragana(recognizedText)
        guard fullQuery.count >= 2 else {
            return currentResult(confidence: 0, snippet: snippetAround(tokenIndex: currentTokenIndex), didJump: false)
        }

        if !isFinal {
            if fullQuery == lastNonFinalQuery {
                return currentResult(confidence: lastMatchConfidence, snippet: snippetAround(tokenIndex: currentTokenIndex), didJump: false)
            }
            lastNonFinalQuery = fullQuery
        } else {
            lastNonFinalQuery = nil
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
                applyForwardBias: true,
                isFinal: isFinal
            ).best
        } else {
            localMatch = nil
        }

        let minLocalThreshold: Double = localQuery.count <= 4 ? 0.56 : 0.44
        let localIsWeakForFinalJump = isFinal && contextQuery.count >= 18 && (localMatch?.rawScore ?? 0) < 0.62

        if !localIsWeakForFinalJump, let best = localMatch, best.rawScore >= minLocalThreshold {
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
                applyForwardBias: false,
                isFinal: isFinal
            )

            let globalThreshold: Double = contextQuery.count >= 22 ? 0.68 : 0.74
            let minUniquenessMargin: Double = 0.07

            if let globalBest = globalResult.best,
               globalBest.rawScore >= globalThreshold {
                let secondBestScore = globalResult.secondBest?.rawScore ?? 0.0
                let isUniqueEnough = (globalBest.rawScore - secondBestScore) >= minUniquenessMargin

                // 重複定型句で拮抗した場合でも、isFinal かつ高スコアで前方候補があればデッドロック解除
                let tieBrokenCandidate: WindowCandidate?
                if !isUniqueEnough, isFinal, globalBest.rawScore >= 0.80 {
                    let contenders = [globalBest, globalResult.secondBest].compactMap { $0 }
                        .filter { $0.rawScore >= max(0.80, globalBest.rawScore - minUniquenessMargin) && $0.endCharOffset > currentCharPos }
                    tieBrokenCandidate = contenders.min(by: { $0.endCharOffset < $1.endCharOffset })
                } else {
                    tieBrokenCandidate = nil
                }

                if isUniqueEnough || tieBrokenCandidate != nil {
                    let chosen = tieBrokenCandidate ?? globalBest
                    let targetChar = chosen.endCharOffset
                    let isStrongFinalMatch = isFinal && contextQuery.count >= 18 && chosen.rawScore >= 0.68

                    if let pending = pendingJumpCharOffset,
                       targetChar >= pending - 10 && targetChar <= pending + 48 {
                        pendingJumpConfirmations += 1
                        pendingJumpCharOffset = targetChar
                    } else {
                        pendingJumpCharOffset = targetChar
                        pendingJumpConfirmations = 1
                    }

                    if pendingJumpConfirmations >= 2 || isStrongFinalMatch || tieBrokenCandidate != nil {
                        let jumpedToken = tokenIndex(forCharOffset: targetChar)
                        if script.tokens.indices.contains(jumpedToken) {
                            consecutiveLowConfidenceCount = 0
                            lastMatchConfidence = chosen.rawScore
                            clearPendingJump()
                            applyTokenPosition(jumpedToken)
                            return currentResult(
                                confidence: min(1.0, chosen.rawScore),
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

        phoneticBigrams.removeAll(keepingCapacity: true)
        if phoneticChars.count >= 2 {
            phoneticBigrams.reserveCapacity(phoneticChars.count - 1)
            for i in 0..<(phoneticChars.count - 1) {
                phoneticBigrams.append(bigramKey(phoneticChars[i], phoneticChars[i + 1]))
            }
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
        applyForwardBias: Bool,
        isFinal: Bool = true
    ) -> (best: WindowCandidate?, secondBest: WindowCandidate?) {
        let qLen = query.count
        guard qLen >= 2, searchEnd > searchStart else { return (nil, nil) }

        let queryBigrams = buildBigrams(query)
        let queryBigramSet = Set(queryBigrams.keys)
        let queryTotal = queryBigrams.values.reduce(0, +)
        let windowLen = min(qLen, searchEnd - searchStart)
        guard windowLen >= 2, queryTotal > 0 else { return (nil, nil) }

        let maxStart = searchEnd - windowLen
        let span = searchEnd - searchStart
        let step = span > 2000 ? 6 : (span > 400 ? 3 : 1)

        var best: WindowCandidate?
        var secondBest: WindowCandidate?

        var pos = searchStart
        while pos <= maxStart {
            let upperBoundHits = fastBigramSetHits(querySet: queryBigramSet, start: pos, length: windowLen)
            if Double(2 * upperBoundHits) / Double(queryTotal + windowLen - 1) < 0.22 {
                pos += step
                continue
            }
            let dice = diceSimilarityFast(queryBigrams: queryBigrams, queryTotal: queryTotal, start: pos, length: windowLen)
            if dice < 0.22 {
                pos += step
                continue
            }
            if !applyForwardBias, let currentBest = best, let currentSecond = secondBest,
               (dice * 0.50 + 0.50) <= min(currentBest.rawScore, currentSecond.rawScore) {
                pos += step
                continue
            }
            let slice = Array(phoneticChars[pos..<(pos + windowLen)])
            let contiguous = longestCommonSubstringRatio(query: query, candidate: slice)
            let tailBonus = tailOverlapScore(query: query, candidate: slice)

            let rawScore: Double = isFinal
                ? min(1.0, dice * 0.50 + contiguous * 0.32 + tailBonus * 0.18)
                : min(1.0, dice * 0.54 + contiguous * 0.36 + tailBonus * 0.10)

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

        if step > 1, let coarseBest = best {
            let refineStart = max(searchStart, coarseBest.startCharOffset - step)
            let refineEnd = min(maxStart, coarseBest.startCharOffset + step)
            if refineStart <= refineEnd {
                for rPos in refineStart...refineEnd {
                    let dice = diceSimilarityFast(queryBigrams: queryBigrams, queryTotal: queryTotal, start: rPos, length: windowLen)
                    let slice = Array(phoneticChars[rPos..<(rPos + windowLen)])
                    let contiguous = longestCommonSubstringRatio(query: query, candidate: slice)
                    let tailBonus = tailOverlapScore(query: query, candidate: slice)
                    let rawScore: Double = isFinal
                        ? min(1.0, dice * 0.50 + contiguous * 0.32 + tailBonus * 0.18)
                        : min(1.0, dice * 0.54 + contiguous * 0.36 + tailBonus * 0.10)
                    let endOffset = rPos + windowLen - 1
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
                    let refined = WindowCandidate(
                        startCharOffset: rPos,
                        endCharOffset: endOffset,
                        rawScore: rawScore,
                        biasedScore: biased
                    )
                    if refined.biasedScore > best!.biasedScore {
                        best = refined
                    }
                }
            }
        }

        return (best, secondBest)
    }

    @inline(__always)
    private func bigramKey(_ a: Character, _ b: Character) -> UInt64 {
        let va = UInt64(a.unicodeScalars.first?.value ?? 0)
        let vb = UInt64(b.unicodeScalars.first?.value ?? 0)
        return (va << 32) | vb
    }

    private func buildBigrams(_ chars: [Character]) -> [UInt64: Int] {
        var counts: [UInt64: Int] = [:]
        counts.reserveCapacity(max(0, chars.count - 1))
        guard chars.count >= 2 else { return counts }
        for i in 0..<(chars.count - 1) {
            counts[bigramKey(chars[i], chars[i + 1]), default: 0] += 1
        }
        return counts
    }

    @inline(__always)
    private func fastBigramSetHits(querySet: Set<UInt64>, start: Int, length: Int) -> Int {
        let count = length - 1
        guard count > 0, start + count <= phoneticBigrams.count else { return 0 }
        var hits = 0
        for i in start..<(start + count) {
            if querySet.contains(phoneticBigrams[i]) {
                hits += 1
            }
        }
        return hits
    }

    private func diceSimilarityFast(queryBigrams: [UInt64: Int], queryTotal: Int, start: Int, length: Int) -> Double {
        let candidateCount = length - 1
        guard candidateCount > 0, queryTotal > 0, start + candidateCount <= phoneticBigrams.count else { return 0 }
        var intersection = 0
        var seen: [UInt64: Int] = [:]
        for i in start..<(start + candidateCount) {
            let key = phoneticBigrams[i]
            if let allowed = queryBigrams[key] {
                let used = seen[key] ?? 0
                if used < allowed {
                    intersection += 1
                    seen[key] = used + 1
                }
            }
        }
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
