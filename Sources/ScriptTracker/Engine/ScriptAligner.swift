import Foundation

public final class ScriptAligner {
    public private(set) var script: ParsedScript
    public private(set) var currentTokenIndex: Int = 0
    public private(set) var currentSentenceIndex: Int = 0

    private var phoneticChars: [Character] = []
    private var phoneticScalars: ContiguousArray<UInt32> = []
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
        phoneticScalars.removeAll(keepingCapacity: true)
        charToTokenIndex.removeAll(keepingCapacity: true)
        tokenStartCharOffset = Array(repeating: 0, count: script.tokens.count)
        tokenEndCharOffset = Array(repeating: 0, count: script.tokens.count)

        for (index, token) in script.tokens.enumerated() {
            let start = phoneticChars.count
            tokenStartCharOffset[index] = start

            let chars = Array(token.phonetic)
            for ch in chars {
                phoneticChars.append(ch)
                phoneticScalars.append(ch.unicodeScalars.first?.value ?? 0)
                charToTokenIndex.append(index)
            }
            tokenEndCharOffset[index] = max(start, phoneticChars.count - 1)
        }

        phoneticBigrams.removeAll(keepingCapacity: true)
        if phoneticScalars.count >= 2 {
            phoneticBigrams.reserveCapacity(phoneticScalars.count - 1)
            for i in 0..<(phoneticScalars.count - 1) {
                phoneticBigrams.append((UInt64(phoneticScalars[i]) << 32) | UInt64(phoneticScalars[i + 1]))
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

        let queryScalars = ContiguousArray(query.map { $0.unicodeScalars.first?.value ?? 0 })
        let (hashKeys, hashIdx, hashMask, queryCounts, queryTotal) = buildFastBigramTable(queryScalars)
        let windowLen = min(qLen, searchEnd - searchStart)
        let candBigrams = windowLen - 1
        guard windowLen >= 2, candBigrams > 0, queryTotal > 0 else { return (nil, nil) }

        var lcsPrev = [Int](repeating: 0, count: windowLen + 1)
        var lcsCurr = [Int](repeating: 0, count: windowLen + 1)
        let maxStart = searchEnd - windowLen
        let span = searchEnd - searchStart

        let wDice = isFinal ? 0.50 : 0.54
        let wLCS = isFinal ? 0.32 : 0.36
        let wTail = isFinal ? 0.18 : 0.10
        let diceDenom = Double(queryTotal + candBigrams)

        // Small local windows: exact scan with O(1) sliding Dice
        // Large global windows: O(1) sliding Dice across all positions, then exact LCS on top buckets
        var windowCounts = [Int](repeating: 0, count: queryCounts.count)
        var intersection = 0

        let isLargeScan = span > 400
        let bucketSize = 8
        let maxBuckets = 32
        var topBuckets: [(pos: Int, bucket: Int, dice: Double, tail: Double, approx: Double)] = []
        var minBucketApprox: Double = -1
        var minBucketIdx: Int = 0
        if isLargeScan {
            topBuckets.reserveCapacity(maxBuckets + 1)
        }

        var best: WindowCandidate?
        var secondBest: WindowCandidate?

        phoneticBigrams.withUnsafeBufferPointer { bPtr in
            hashKeys.withUnsafeBufferPointer { hkPtr in
                hashIdx.withUnsafeBufferPointer { hiPtr in
                    queryCounts.withUnsafeBufferPointer { qcPtr in
                        windowCounts.withUnsafeMutableBufferPointer { wcPtr in
                            for i in searchStart..<(searchStart + candBigrams) {
                                let key = bPtr[i]
                                var slot = Int((key &* 0x9E3779B97F4A7C15) >> 57) & hashMask
                                var idx = -1
                                while true {
                                    let k = hkPtr[slot]
                                    if k == key { idx = hiPtr[slot]; break }
                                    if k == 0 { break }
                                    slot = (slot + 1) & hashMask
                                }
                                if idx >= 0 {
                                    if wcPtr[idx] < qcPtr[idx] { intersection += 1 }
                                    wcPtr[idx] += 1
                                }
                            }

                            for pos in searchStart...maxStart {
                                if pos > searchStart {
                                    let outKey = bPtr[pos - 1]
                                    var oSlot = Int((outKey &* 0x9E3779B97F4A7C15) >> 57) & hashMask
                                    var outIdx = -1
                                    while true {
                                        let k = hkPtr[oSlot]
                                        if k == outKey { outIdx = hiPtr[oSlot]; break }
                                        if k == 0 { break }
                                        oSlot = (oSlot + 1) & hashMask
                                    }
                                    if outIdx >= 0 {
                                        wcPtr[outIdx] -= 1
                                        if wcPtr[outIdx] < qcPtr[outIdx] { intersection -= 1 }
                                    }

                                    let inKey = bPtr[pos + candBigrams - 1]
                                    var iSlot = Int((inKey &* 0x9E3779B97F4A7C15) >> 57) & hashMask
                                    var inIdx = -1
                                    while true {
                                        let k = hkPtr[iSlot]
                                        if k == inKey { inIdx = hiPtr[iSlot]; break }
                                        if k == 0 { break }
                                        iSlot = (iSlot + 1) & hashMask
                                    }
                                    if inIdx >= 0 {
                                        if wcPtr[inIdx] < qcPtr[inIdx] { intersection += 1 }
                                        wcPtr[inIdx] += 1
                                    }
                                }

                                let dice = Double(2 * intersection) / diceDenom
                                if dice < 0.22 { continue }

                                if isLargeScan {
                                    if topBuckets.count >= maxBuckets && (dice * wDice + wTail) <= minBucketApprox {
                                        continue
                                    }
                                    let tailBonus = tailOverlapScore(query: queryScalars, candidateStart: pos, candidateLen: windowLen)
                                    let approx = dice * wDice + tailBonus * wTail
                                    let bucket = pos / bucketSize
                                    if let last = topBuckets.last, last.bucket == bucket {
                                        if approx > last.approx {
                                            topBuckets[topBuckets.count - 1] = (pos, bucket, dice, tailBonus, approx)
                                            if minBucketIdx == topBuckets.count - 1 {
                                                minBucketIdx = topBuckets.indices.min(by: { topBuckets[$0].approx < topBuckets[$1].approx }) ?? 0
                                                minBucketApprox = topBuckets[minBucketIdx].approx
                                            }
                                        }
                                    } else if topBuckets.count < maxBuckets {
                                        topBuckets.append((pos, bucket, dice, tailBonus, approx))
                                        if topBuckets.count == maxBuckets {
                                            minBucketIdx = topBuckets.indices.min(by: { topBuckets[$0].approx < topBuckets[$1].approx }) ?? 0
                                            minBucketApprox = topBuckets[minBucketIdx].approx
                                        }
                                    } else if approx > minBucketApprox {
                                        topBuckets[minBucketIdx] = (pos, bucket, dice, tailBonus, approx)
                                        minBucketIdx = topBuckets.indices.min(by: { topBuckets[$0].approx < topBuckets[$1].approx }) ?? 0
                                        minBucketApprox = topBuckets[minBucketIdx].approx
                                    }
                                    continue
                                }

                                let tailBonus = tailOverlapScore(query: queryScalars, candidateStart: pos, candidateLen: windowLen)
                                let approx = dice * wDice + tailBonus * wTail

                                let maxPossibleRaw = min(1.0, approx + wLCS)
                                if !applyForwardBias, let currentBest = best, let currentSecond = secondBest,
                                   maxPossibleRaw <= min(currentBest.rawScore, currentSecond.rawScore) {
                                    continue
                                }

                                let contiguous = longestCommonSubstringRatio(
                                    query: queryScalars,
                                    candidateStart: pos,
                                    candidateLen: windowLen,
                                    prev: &lcsPrev,
                                    curr: &lcsCurr
                                )
                                let rawScore = min(1.0, approx + contiguous * wLCS)
                                let candidate = makeCandidate(
                                    pos: pos,
                                    windowLen: windowLen,
                                    rawScore: rawScore,
                                    anchorCharPos: anchorCharPos,
                                    applyForwardBias: applyForwardBias
                                )
                                updateBestPair(candidate: candidate, windowLen: windowLen, best: &best, secondBest: &secondBest)
                            }
                        }
                    }
                }
            }
        }

        if isLargeScan {
            topBuckets.sort { $0.approx > $1.approx }
            for entry in topBuckets {
                let maxPossibleRaw = min(1.0, entry.approx + wLCS)
                if !applyForwardBias, let currentBest = best, let currentSecond = secondBest,
                   maxPossibleRaw <= min(currentBest.rawScore, currentSecond.rawScore) {
                    continue
                }
                let contiguous = longestCommonSubstringRatio(
                    query: queryScalars,
                    candidateStart: entry.pos,
                    candidateLen: windowLen,
                    prev: &lcsPrev,
                    curr: &lcsCurr
                )
                let rawScore = min(1.0, entry.approx + contiguous * wLCS)
                let candidate = makeCandidate(
                    pos: entry.pos,
                    windowLen: windowLen,
                    rawScore: rawScore,
                    anchorCharPos: anchorCharPos,
                    applyForwardBias: applyForwardBias
                )
                updateBestPair(candidate: candidate, windowLen: windowLen, best: &best, secondBest: &secondBest)
            }
        }

        return (best, secondBest)
    }

    private func makeCandidate(
        pos: Int,
        windowLen: Int,
        rawScore: Double,
        anchorCharPos: Int,
        applyForwardBias: Bool
    ) -> WindowCandidate {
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
        return WindowCandidate(
            startCharOffset: pos,
            endCharOffset: endOffset,
            rawScore: rawScore,
            biasedScore: biased
        )
    }

    private func updateBestPair(
        candidate: WindowCandidate,
        windowLen: Int,
        best: inout WindowCandidate?,
        secondBest: inout WindowCandidate?
    ) {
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
    }

    private func buildFastBigramTable(_ scalars: ContiguousArray<UInt32>) -> (
        hashKeys: [UInt64],
        hashIdx: [Int],
        mask: Int,
        counts: [Int],
        total: Int
    ) {
        guard scalars.count >= 2 else { return ([], [], 0, [], 0) }
        let rawTotal = scalars.count - 1
        var cap = 128
        while cap < rawTotal * 3 { cap *= 2 }
        let mask = cap - 1
        var hashKeys = [UInt64](repeating: 0, count: cap)
        var hashIdx = [Int](repeating: -1, count: cap)
        var counts: [Int] = []
        counts.reserveCapacity(rawTotal)

        for i in 0..<rawTotal {
            let key = (UInt64(scalars[i]) << 32) | UInt64(scalars[i + 1])
            guard key != 0 else { continue }
            var slot = Int((key &* 0x9E3779B97F4A7C15) >> 57) & mask
            while true {
                let existing = hashKeys[slot]
                if existing == 0 {
                    hashKeys[slot] = key
                    let newIdx = counts.count
                    hashIdx[slot] = newIdx
                    counts.append(1)
                    break
                } else if existing == key {
                    counts[hashIdx[slot]] += 1
                    break
                }
                slot = (slot + 1) & mask
            }
        }
        return (hashKeys, hashIdx, mask, counts, rawTotal)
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

    private func diceSimilarityFast(
        keyToIndex: [UInt64: Int],
        queryCounts: [Int],
        queryTotal: Int,
        seenCounts: inout [Int],
        seenStamp: inout [Int],
        stamp: Int,
        start: Int,
        length: Int
    ) -> Double {
        let candidateCount = length - 1
        guard candidateCount > 0, queryTotal > 0, start + candidateCount <= phoneticBigrams.count else { return 0 }
        var intersection = 0
        for i in start..<(start + candidateCount) {
            let key = phoneticBigrams[i]
            if let idx = keyToIndex[key] {
                let used = seenStamp[idx] == stamp ? seenCounts[idx] : 0
                if used < queryCounts[idx] {
                    intersection += 1
                    seenStamp[idx] = stamp
                    seenCounts[idx] = used + 1
                }
            }
        }
        return Double(2 * intersection) / Double(queryTotal + candidateCount)
    }

    private func longestCommonSubstringRatio(
        query: ContiguousArray<UInt32>,
        candidateStart: Int,
        candidateLen: Int,
        prev: inout [Int],
        curr: inout [Int]
    ) -> Double {
        let m = query.count
        let n = candidateLen
        guard m > 0, n > 0, candidateStart + n <= phoneticScalars.count else { return 0 }

        var maxLen = 0
        query.withUnsafeBufferPointer { qPtr in
            phoneticScalars.withUnsafeBufferPointer { pPtr in
                let cBase = pPtr.baseAddress! + candidateStart
                prev.withUnsafeMutableBufferPointer { prevPtr in
                    curr.withUnsafeMutableBufferPointer { currPtr in
                        for j in 0...n { prevPtr[j] = 0 }
                        currPtr[0] = 0
                        for i in 0..<m {
                            let qChar = qPtr[i]
                            for j in 0..<n {
                                if qChar == cBase[j] {
                                    let val = prevPtr[j] + 1
                                    currPtr[j + 1] = val
                                    if val > maxLen {
                                        maxLen = val
                                    }
                                } else {
                                    currPtr[j + 1] = 0
                                }
                            }
                            for j in 0...n { prevPtr[j] = currPtr[j] }
                        }
                    }
                }
            }
        }

        return Double(maxLen) / Double(min(m, n))
    }

    private func tailOverlapScore(query: ContiguousArray<UInt32>, candidateStart: Int, candidateLen: Int) -> Double {
        let checkLen = min(4, min(query.count, candidateLen))
        guard checkLen > 0, candidateStart + candidateLen <= phoneticScalars.count else { return 0 }
        var matches = 0
        let qEnd = query.count
        let cEnd = candidateStart + candidateLen
        for i in 1...checkLen {
            if query[qEnd - i] == phoneticScalars[cEnd - i] {
                matches += 1
            }
        }
        return Double(matches) / Double(checkLen)
    }
}
