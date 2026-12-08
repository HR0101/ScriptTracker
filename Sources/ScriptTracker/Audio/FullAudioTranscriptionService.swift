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

    private let pcmCollector = FullRecordingPCMCollector()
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

        let samples = pcmCollector.drainSamples()
        guard samples.count >= 4_000 else {
            errorMessage = "録音時間が短すぎます。もう少し話してから停止してください。"
            statusMessage = "待機中"
            return
        }

        let wavData = SlidingAudioWindowBuffer.encodePCM16WAV(samples: samples, sampleRate: 16_000)
        do {
            let fileURL = try persistWAV(wavData)
            lastAudioURL = fileURL
            transcribeFile(url: fileURL, wavData: wavData, settings: settings, coordinator: coordinator)
        } catch {
            errorMessage = "録音ファイルの保存に失敗しました: \(error.localizedDescription)"
            statusMessage = "保存エラー"
        }
    }

    public func transcribeImportedAudio(url: URL, settings: AppSettings, coordinator: ASREngineCoordinator) {
        guard !isRecording, !isTranscribing else { return }
        errorMessage = nil
        lastAudioURL = url
        let rawData = try? Data(contentsOf: url)
        transcribeFile(url: url, wavData: rawData, settings: settings, coordinator: coordinator)
    }

    public func cancelAll() {
        stopEngineCapture()
        transcriptionTask?.cancel()
        transcriptionTask = nil
        isTranscribing = false
    }

    private func transcribeFile(
        url: URL,
        wavData: Data?,
        settings: AppSettings,
        coordinator: ASREngineCoordinator
    ) {
        isTranscribing = true
        errorMessage = nil
        let language = settings.language
        let preferOnDevice = settings.preferOnDevice
        let allowAppleFallback = settings.autoFallbackToAppleSpeech
        statusMessage = "音声認識エンジンを準備中..."

        transcriptionTask?.cancel()
        transcriptionTask = Task { [weak self] in
            guard let self else { return }
            do {
                let resolved = await coordinator.resolveForSession(settings: settings, waitForLocalStartup: true)
                guard !Task.isCancelled else { return }

                var usedTag = resolved.consoleTag
                let text: String

                switch resolved {
                case .appleSpeech(let notice):
                    if let notice {
                        self.statusMessage = "\(notice)（Apple 純正で文字起こし中...）"
                    } else {
                        self.statusMessage = "APPLE ASR で全文を文字起こし中..."
                    }
                    text = try await self.transcribeWithAppleSpeech(
                        fileURL: url,
                        language: language,
                        preferOnDevice: preferOnDevice
                    )

                case .cohereLocal(let cfg), .cohereAPI(let cfg, _):
                    self.statusMessage = "\(resolved.consoleTag) で全文を文字起こし中..."
                    do {
                        let data = try wavData ?? Data(contentsOf: url)
                        text = try await self.cohereClient.transcribe(wavData: data, config: cfg)
                        coordinator.reportCohereSuccess()
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        coordinator.reportCohereFailure(error.localizedDescription)
                        guard allowAppleFallback else { throw error }
                        coordinator.markRuntimeFallback(reason: "Cohere 失敗のため Apple 純正へフォールバック")
                        usedTag = "APPLE ASR • FALLBACK"
                        self.statusMessage = "Cohere 失敗のため Apple 純正へ自動切替して文字起こし中..."
                        text = try await self.transcribeWithAppleSpeech(
                            fileURL: url,
                            language: language,
                            preferOnDevice: preferOnDevice
                        )
                    }
                }

                guard !Task.isCancelled else { return }
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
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
        pcmCollector.reset()
        levelBox.reset()
        recordingDuration = 0

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.inputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else {
            errorMessage = "有効なマイク入力デバイスが見つかりません。"
            statusMessage = "マイク未検出"
            return
        }

        Self.installCaptureTap(on: inputNode, collector: pcmCollector, levelBox: levelBox)
        isTapInstalled = true
        audioEngine = engine

        do {
            engine.prepare()
            try engine.start()
        } catch {
            stopEngineCapture()
            errorMessage = "録音の開始に失敗しました: \(error.localizedDescription)"
            statusMessage = "録音エラー"
            return
        }

        isRecording = true
        statusMessage = "録音中... 話し終えたら「停止して文字起こし」を押してください。"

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

    private func persistWAV(_ data: Data) throws -> URL {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let dir = appSupport
            .appendingPathComponent("ScriptTracker", isDirectory: true)
            .appendingPathComponent("Recordings", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let fileURL = dir.appendingPathComponent("rec_\(formatter.string(from: Date())).wav")
        try data.write(to: fileURL, options: .atomic)
        return fileURL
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
        collector: FullRecordingPCMCollector,
        levelBox: RecorderLevelBox
    ) {
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
            collector.append(buffer: buffer)
            levelBox.update(computeRMS(buffer))
        }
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

private final class FullRecordingPCMCollector: @unchecked Sendable {
    private let targetSampleRate: Double = 16_000
    // Cap at 15 minutes (~14.4M samples) to keep memory safe
    private let maxSamples: Int = 16_000 * 60 * 15
    private let lock = OSAllocatedUnfairLock<[Float]>(initialState: [])

    func reset() {
        lock.withLock { $0.removeAll(keepingCapacity: true) }
    }

    func append(buffer: AVAudioPCMBuffer) {
        let frames = Int(buffer.frameLength)
        let srcRate = buffer.format.sampleRate
        guard frames > 0, srcRate > 0 else { return }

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
            return
        }

        let resampled: [Float]
        if abs(srcRate - targetSampleRate) < 1.0 {
            resampled = mono
        } else {
            let ratio = srcRate / targetSampleRate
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

        let limit = maxSamples
        lock.withLock { samples in
            if samples.count < limit {
                let remaining = limit - samples.count
                if resampled.count <= remaining {
                    samples.append(contentsOf: resampled)
                } else {
                    samples.append(contentsOf: resampled.prefix(remaining))
                }
            }
        }
    }

    func drainSamples() -> [Float] {
        lock.withLock { samples in
            let out = samples
            samples.removeAll(keepingCapacity: false)
            return out
        }
    }
}

private final class RecorderLevelBox: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<Float>(initialState: 0)
    func update(_ v: Float) { if v.isFinite { lock.withLock { $0 = v } } }
    func read() -> Float { lock.withLock { $0 } }
    func reset() { lock.withLock { $0 = 0 } }
}
