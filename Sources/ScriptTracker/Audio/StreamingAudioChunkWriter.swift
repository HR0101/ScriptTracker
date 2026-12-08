import AVFoundation
import Foundation

/// 16kHz モノラル Float32 オーディオをディスクへストリーミング書き込みし、
/// 無音区間または最大長で自動的にチャンク分割するレコーダー。
/// メモリ使用量を O(1) に抑え、30〜60分超の長時間録音でも RAM 圧迫を防ぐ。
final class StreamingAudioChunkWriter: @unchecked Sendable {
    private let lock = NSLock()
    private let baseDirectory: URL
    private let sessionPrefix: String
    private let targetSampleRate: Double
    private let maxChunkSeconds: Double
    private let silenceSplitAfterSeconds: Double
    private let silenceRmsThreshold: Float

    private var currentFile: AVAudioFile?
    private var currentFileURL: URL?
    private var currentChunkFrames: AVAudioFramePosition = 0
    private var chunkIndex: Int = 0
    private var completedChunkURLs: [URL] = []
    private var totalFramesWritten: AVAudioFramePosition = 0
    private var isFinalized = false

    private static let pcmFormat: AVAudioFormat = {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ) else {
            fatalError("Failed to create 16kHz mono Float32 format")
        }
        return format
    }()

    init(
        directory: URL,
        sessionPrefix: String = "recording",
        sampleRate: Double = 16_000,
        maxChunkSeconds: Double = 180.0,
        silenceSplitAfterSeconds: Double = 150.0,
        silenceRmsThreshold: Float = 0.012
    ) throws {
        self.baseDirectory = directory
        self.sessionPrefix = sessionPrefix
        self.targetSampleRate = sampleRate
        self.maxChunkSeconds = max(15.0, maxChunkSeconds)
        self.silenceSplitAfterSeconds = min(self.maxChunkSeconds, max(10.0, silenceSplitAfterSeconds))
        self.silenceRmsThreshold = silenceRmsThreshold

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// 16kHz モノラル PCM バッファを追記し、必要に応じてチャンクをローテーションする。
    func append(buffer: AVAudioPCMBuffer) throws {
        let frameCount = buffer.frameLength
        guard frameCount > 0 else { return }

        lock.lock()
        defer { lock.unlock() }

        guard !isFinalized else { return }

        if currentFile == nil {
            try openNextChunkLocked()
        }

        guard let file = currentFile else { return }
        try file.write(from: buffer)
        currentChunkFrames += AVAudioFramePosition(frameCount)
        totalFramesWritten += AVAudioFramePosition(frameCount)

        let chunkSeconds = Double(currentChunkFrames) / targetSampleRate
        if chunkSeconds >= maxChunkSeconds {
            closeCurrentChunkLocked()
        } else if chunkSeconds >= silenceSplitAfterSeconds {
            let rms = Self.computeRMS(buffer: buffer)
            if rms < silenceRmsThreshold {
                closeCurrentChunkLocked()
            }
        }
    }

    /// 現在の書き込みを完了し、生成された全チャンク URL（時系列順）を返す。
    func finalize() -> [URL] {
        lock.lock()
        defer { lock.unlock() }

        if !isFinalized {
            closeCurrentChunkLocked()
            isFinalized = true
        }
        return completedChunkURLs
    }

    /// 合計録音時間（秒）。
    var recordedDuration: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return Double(totalFramesWritten) / targetSampleRate
    }

    /// 完了済み＋書き込み中を含めたチャンク数。
    var chunkCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return completedChunkURLs.count + (currentFile != nil ? 1 : 0)
    }

    /// 書き込み済みチャンクファイルをすべて破棄する。
    func cleanupAllChunks() {
        let urls = finalize()
        for url in urls {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func openNextChunkLocked() throws {
        chunkIndex += 1
        let filename = String(format: "%@_part%03d.wav", sessionPrefix, chunkIndex)
        let url = baseDirectory.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: targetSampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        RecordingPrivacyManager.hardenFile(url)
        currentFile = file
        currentFileURL = url
        currentChunkFrames = 0
    }

    private func closeCurrentChunkLocked() {
        currentFile = nil
        if let url = currentFileURL {
            if currentChunkFrames > 0 {
                completedChunkURLs.append(url)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
        currentFileURL = nil
        currentChunkFrames = 0
    }

    private static func computeRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData?[0] else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        var sumSquares: Float = 0
        for i in 0..<count {
            let sample = channelData[i]
            sumSquares += sample * sample
        }
        return sqrt(sumSquares / Float(count))
    }
}
