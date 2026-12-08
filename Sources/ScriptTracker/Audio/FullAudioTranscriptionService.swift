import AVFoundation
import Foundation
import Speech
import os

@MainActor
public final class FullAudioTranscriptionService: ObservableObject {
    @Published public private(set) var isRecording: Bool = false
    @Published public private(set) var isTranscribing: Bool = false
    @Published public private(set) var recordingDuration: TimeInterval = 0
    @Published public private(set) var audioLevel: Float = 0
    @Published public var transcribedText: String = ""
    @Published public private(set) var statusMessage: String = "録音ボタンを押して話し始めると、停止後に全文を文字起こしします。"
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var lastAudioURL: URL?

    private var audioEngine: AVAudioEngine?
    private var isTapInstalled = false
    private var levelTimerTask: Task<Void, Never>?
    private var transcriptionTask: Task<Void, Never>?

    private var chunkWriter: StreamingAudioChunkWriter?
    private let levelBox = RecorderLevelBox()
    private let cohereClient = CohereTranscribeClient(profile: .fullTranscription)

    public init() {}

    deinit {
        levelTimerTask?.cancel()
        transcriptionTask?.cancel()
    }

    public func startRecording() {
        guard !isRecording, !isTranscribing else { return }
        errorMessage = nil
        statusMessage = "マイク権限を確認中..."

        Task { [weak self] in
            guard let self else { return }
            let micGranted = await self.requestMicrophoneAccess()
            guard micGranted else {
                self.errorMessage = "マイク権限が許可されていません。「システム設定 > プライバシーとセキュリティ > マイク」を確認してください。"
                self.statusMessage = "マイク権限が必要です。"
                return
            }
            self.beginEngineCapture()
        }
    }

    public func stopAndTranscribe(settings: AppSettings, coordinator: ASREngineCoordinator) {
        guard isRecording else { return }
        stopEngineCapture()

        let writer = chunkWriter
        chunkWriter = nil
        let duration = writer?.recordedDuration ?? 0
        let chunkURLs = writer?.finalize() ?? []

        guard !chunkURLs.isEmpty, duration >= 0.35 else {
            writer?.cleanupAllChunks()
            errorMessage = "録音時間が短すぎます。もう少し話してから停止してください。"
            statusMessage = "待機中"
            return
        }

        lastAudioURL = chunkURLs.last
        transcribeChunkFiles(
            urls: chunkURLs,
            settings: settings,
            coordinator: coordinator,
            applyRetentionAfterward: true
        )
    }

    public func transcribeImportedAudio(url: URL, settings: AppSettings, coordinator: ASREngineCoordinator) {
        guard !isRecording, !isTranscribing else { return }
        errorMessage = nil
        lastAudioURL = url
        transcribeChunkFiles(
            urls: [url],
            settings: settings,
            coordinator: coordinator,
            applyRetentionAfterward: false
        )
    }

    public func cancelAll() {
        stopEngineCapture()
        chunkWriter?.cleanupAllChunks()
        chunkWriter = nil
        transcriptionTask?.cancel()
        transcriptionTask = nil
        isTranscribing = false
    }

    private func transcribeChunkFiles(
        urls: [URL],
        settings: AppSettings,
        coordinator: ASREngineCoordinator,
        applyRetentionAfterward: Bool
    ) {
        isTranscribing = true
        errorMessage = nil
        let language = settings.language
        let preferOnDevice = settings.preferOnDevice
        let allowAppleFallback = settings.autoFallbackToAppleSpeech
        let retentionPolicy = settings.recordingRetentionPolicy
        statusMessage = "音声認識エンジンを準備中..."

        transcriptionTask?.cancel()
        transcriptionTask = Task { [weak self] in
            guard let self else { return }
            do {
                let resolved = await coordinator.resolveForSession(settings: settings, waitForLocalStartup: true)
                guard !Task.isCancelled else { return }

                var usedTag = resolved.consoleTag
                var parts: [String] = []
                let totalChunks = urls.count

                for (idx, chunkURL) in urls.enumerated() {
                    guard !Task.isCancelled else { return }
                    let progressSuffix = totalChunks > 1 ? " (\(idx + 1)/\(totalChunks))" : ""
                    let chunkText: String

                    switch resolved {
                    case .appleSpeech(let notice):
                        if let notice {
                            self.statusMessage = "\(notice)（Apple 純正で文字起こし中\(progressSuffix)...）"
                        } else {
                            self.statusMessage = "APPLE ASR で全文を文字起こし中\(progressSuffix)..."
                        }
                        chunkText = try await self.transcribeWithAppleSpeech(
                            fileURL: chunkURL,
                            language: language,
                            preferOnDevice: preferOnDevice
                        )

                    case .cohereLocal(let cfg), .cohereAPI(let cfg, _):
                        self.statusMessage = "\(resolved.consoleTag) で全文を文字起こし中\(progressSuffix)..."
                        do {
                            let data = try Data(contentsOf: chunkURL)
                            chunkText = try await self.cohereClient.transcribe(wavData: data, config: cfg)
                            coordinator.reportCohereSuccess()
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            coordinator.reportCohereFailure(error.localizedDescription)
                            guard allowAppleFallback else { throw error }
                            coordinator.markRuntimeFallback(reason: "Cohere 失敗のため Apple 純正へフォールバック")
                            usedTag = "APPLE ASR • FALLBACK"
                            self.statusMessage = "Cohere 失敗のため Apple 純正へ自動切替中\(progressSuffix)..."
                            chunkText = try await self.transcribeWithAppleSpeech(
                                fileURL: chunkURL,
                                language: language,
                                preferOnDevice: preferOnDevice
                            )
                        }
                    }

                    let trimmed = chunkText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        parts.append(trimmed)
                    }
                }

                guard !Task.isCancelled else { return }
                let cleaned = parts.joined(separator: "\n")
                if cleaned.isEmpty {
                    self.statusMessage = "音声が検出されませんでした。"
                } else {
                    if self.transcribedText.isEmpty {
                        self.transcribedText = cleaned
                    } else {
                        self.transcribedText += "\n\n" + cleaned
                    }
                    self.statusMessage = "文字起こしが完了しました（\(cleaned.count) 文字 / \(usedTag)）"
                }

                if applyRetentionAfterward {
                    RecordingPrivacyManager.applyRetentionPolicy(retentionPolicy)
                }
                self.isTranscribing = false
            } catch {
                guard !Task.isCancelled else { return }
                self.errorMessage = error.localizedDescription
                self.statusMessage = "文字起こしに失敗しました。"
                self.isTranscribing = false
            }
        }
    }

    private func transcribeWithAppleSpeech(
        fileURL: URL,
        language: ScriptLanguage,
        preferOnDevice: Bool
    ) async throws -> String {
        let auth = await requestSpeechAuthorization()
        guard auth == .authorized else {
            throw NSError(
                domain: "FullAudioTranscriptionService",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: "音声認識の権限が必要です。「システム設定 > プライバシーとセキュリティ > 音声認識」を確認してください。"]
            )
        }

        guard let recognizer = SFSpeechRecognizer(locale: language.locale), recognizer.isAvailable else {
            throw NSError(
                domain: "FullAudioTranscriptionService",
                code: 503,
                userInfo: [NSLocalizedDescriptionKey: "Apple 音声認識サービスが現在利用できません。"]
            )
        }

        let request = SFSpeechURLRecognitionRequest(url: fileURL)
        request.shouldReportPartialResults = false
        if preferOnDevice && recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        if #available(macOS 13.0, *) {
            request.addsPunctuation = true
        }

        return try await Self.runURLRecognition(recognizer: recognizer, request: request)
    }

    private nonisolated static func runURLRecognition(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechURLRecognitionRequest
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    let shouldResume = resumed.withLock { done -> Bool in
                        if done { return false }
                        done = true
                        return true
                    }
                    if shouldResume {
                        continuation.resume(throwing: error)
                    }
                    return
                }
                if let result, result.isFinal {
                    let shouldResume = resumed.withLock { done -> Bool in
                        if done { return false }
                        done = true
                        return true
                    }
                    if shouldResume {
                        continuation.resume(returning: result.bestTranscription.formattedString)
                    }
                }
            }
        }
    }

    private func beginEngineCapture() {
        stopEngineCapture()
        levelBox.reset()
        recordingDuration = 0

        let recordingsDir: URL
        do {
            recordingsDir = try RecordingPrivacyManager.secureRecordingsDirectory()
        } catch {
            errorMessage = "録音フォルダの作成に失敗しました: \(error.localizedDescription)"
            statusMessage = "保存先エラー"
            return
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let prefix = "rec_\(formatter.string(from: Date()))"

        let writer: StreamingAudioChunkWriter
        do {
            writer = try StreamingAudioChunkWriter(directory: recordingsDir, sessionPrefix: prefix)
        } catch {
            errorMessage = "録音ライターの初期化に失敗しました: \(error.localizedDescription)"
            statusMessage = "録音エラー"
            return
        }
        self.chunkWriter = writer

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.inputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else {
            writer.cleanupAllChunks()
            self.chunkWriter = nil
            errorMessage = "有効なマイク入力デバイスが見つかりません。"
            statusMessage = "マイク未検出"
            return
        }

        Self.installCaptureTap(on: inputNode, writer: writer, levelBox: levelBox)
        isTapInstalled = true
        audioEngine = engine

        do {
            engine.prepare()
            try engine.start()
        } catch {
            stopEngineCapture()
            writer.cleanupAllChunks()
            self.chunkWriter = nil
            errorMessage = "録音の開始に失敗しました: \(error.localizedDescription)"
            statusMessage = "録音エラー"
            return
        }

        isRecording = true
        statusMessage = "ディスクへストリーミング録音中... 話し終えたら「停止して文字起こし」を押してください。"

        let startTime = Date()
        levelTimerTask?.cancel()
        levelTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard !Task.isCancelled, let self, self.isRecording else { break }
                self.recordingDuration = Date().timeIntervalSince(startTime)
                let latest = self.levelBox.read()
                if latest.isFinite {
                    self.audioLevel = self.audioLevel * 0.6 + latest * 0.4
                }
            }
        }
    }

    private func stopEngineCapture() {
        levelTimerTask?.cancel()
        levelTimerTask = nil
        if let engine = audioEngine {
            if isTapInstalled {
                engine.inputNode.removeTap(onBus: 0)
                isTapInstalled = false
            }
            if engine.isRunning {
                engine.stop()
            }
            engine.reset()
        }
        audioEngine = nil
        isRecording = false
        audioLevel = 0
        levelBox.reset()
    }

    private func requestMicrophoneAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted: return false
        @unknown default: return false
        }
    }

    private func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined { return current }
        return await withCheckedContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            SFSpeechRecognizer.requestAuthorization { status in
                let shouldResume = resumed.withLock { done -> Bool in
                    if done { return false }
                    done = true
                    return true
                }
                if shouldResume {
                    continuation.resume(returning: status)
                }
            }
        }
    }

    private nonisolated static func installCaptureTap(
        on inputNode: AVAudioInputNode,
        writer: StreamingAudioChunkWriter,
        levelBox: RecorderLevelBox
    ) {
        let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        )!
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
            levelBox.update(computeRMS(buffer))
            if let resampled = resampleTo16kMono(buffer, targetFormat: targetFormat) {
                try? writer.append(buffer: resampled)
            }
        }
    }

    private nonisolated static func resampleTo16kMono(
        _ buffer: AVAudioPCMBuffer,
        targetFormat: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let frames = Int(buffer.frameLength)
        let srcRate = buffer.format.sampleRate
        guard frames > 0, srcRate > 0 else { return nil }

        var mono = [Float](repeating: 0, count: frames)
        if let floatData = buffer.floatChannelData?[0] {
            for i in 0..<frames {
                let v = floatData[i]
                mono[i] = v.isFinite ? v : 0
            }
        } else if let int16Data = buffer.int16ChannelData?[0] {
            let scale: Float = 1.0 / Float(Int16.max)
            for i in 0..<frames {
                mono[i] = Float(int16Data[i]) * scale
            }
        } else {
            return nil
        }

        let resampled: [Float]
        if abs(srcRate - 16_000) < 1.0 {
            resampled = mono
        } else {
            let ratio = srcRate / 16_000
            let outCount = max(1, Int(Double(frames) / ratio))
            var out = [Float](repeating: 0, count: outCount)
            for i in 0..<outCount {
                let srcPos = Double(i) * ratio
                let idx = min(Int(srcPos), frames - 1)
                let nextIdx = min(idx + 1, frames - 1)
                let frac = Float(srcPos - Double(idx))
                out[i] = mono[idx] * (1 - frac) + mono[nextIdx] * frac
            }
            resampled = out
        }

        guard let outBuf = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: AVAudioFrameCount(resampled.count)
        ) else { return nil }
        outBuf.frameLength = AVAudioFrameCount(resampled.count)
        if let dst = outBuf.floatChannelData?[0] {
            resampled.withUnsafeBufferPointer { src in
                if let base = src.baseAddress {
                    dst.update(from: base, count: resampled.count)
                }
            }
        }
        return outBuf
    }

    private nonisolated static func computeRMS(_ buffer: AVAudioPCMBuffer) -> Float {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return 0 }
        var sumSq: Float = 0
        if let floatData = buffer.floatChannelData?[0] {
            for i in 0..<frames {
                let s = floatData[i]
                if s.isFinite { sumSq += s * s }
            }
        } else if let int16Data = buffer.int16ChannelData?[0] {
            let scale: Float = 1.0 / Float(Int16.max)
            for i in 0..<frames {
                let s = Float(int16Data[i]) * scale
                sumSq += s * s
            }
        } else {
            return 0
        }
        let rms = sqrt(sumSq / Float(frames))
        guard rms.isFinite, rms > 0 else { return 0 }
        let db = 20.0 * log10(max(rms, 1e-6))
        guard db.isFinite else { return 0 }
        return min(max((db + 55.0) / 50.0, 0), 1)
    }
}

private final class RecorderLevelBox: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<Float>(initialState: 0)
    func update(_ v: Float) { if v.isFinite { lock.withLock { $0 = v } } }
    func read() -> Float { lock.withLock { $0 } }
    func reset() { lock.withLock { $0 = 0 } }
}
