import AVFoundation
import Darwin
import Foundation
import os

// MARK: - Configuration & Profile

public struct CohereTranscribeConfig: Sendable, Equatable {
    public static let officialAPIEndpoint = URL(string: "https://api.cohere.com/v2/audio/transcriptions")!

    public var endpointURL: URL
    public var modelID: String
    public var apiKey: String
    public var languageCode: String

    public init(
        endpointURL: URL = CohereTranscribeConfig.officialAPIEndpoint,
        modelID: String,
        apiKey: String = "",
        languageCode: String = "ja"
    ) {
        self.endpointURL = endpointURL
        self.modelID = modelID
        self.apiKey = apiKey
        self.languageCode = languageCode
    }
}

public enum CohereClientProfile: Sendable, Equatable {
    case realtime
    case fullTranscription

    public var timeoutIntervalForRequest: TimeInterval {
        switch self {
        case .realtime:
            return 4.5
        case .fullTranscription:
            return 60.0
        }
    }

    public var timeoutIntervalForResource: TimeInterval {
        switch self {
        case .realtime:
            return 7.5
        case .fullTranscription:
            return 600.0
        }
    }
}

// MARK: - Errors

public enum CohereTranscribeError: Error, LocalizedError, Sendable, Equatable {
    case invalidEndpoint
    case httpError(statusCode: Int, body: String)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Cohere Transcribe のエンドポイントURLが無効です。"
        case .httpError(let statusCode, let body):
            let trimmed = String(body.prefix(140))
            return "Cohere Transcribe HTTP \(statusCode): \(trimmed)"
        case .emptyResponse:
            return "Cohere Transcribe からテキストを取得できませんでした。"
        }
    }
}

// MARK: - Sliding Audio Window Buffer

public final class SlidingAudioWindowBuffer: @unchecked Sendable {
    private let targetSampleRate: Double = 16_000
    private let maxSamples: Int
    private let lock = OSAllocatedUnfairLock<BufferState>(initialState: BufferState())

    private struct BufferState {
        var samples: [Float] = []
        var newSamplesSinceSnapshot: Int = 0
        var peakSinceSnapshot: Float = 0
    }

    public init(windowSeconds: Double = 3.2) {
        self.maxSamples = max(16_000, Int(windowSeconds * 16_000))
    }

    public func reset() {
        lock.withLock { state in
            state.samples.withUnsafeMutableBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress, rawBuffer.count > 0 else { return }
                _ = memset_s(base, rawBuffer.count, 0, rawBuffer.count)
            }
            state.samples.removeAll(keepingCapacity: false)
            state.newSamplesSinceSnapshot = 0
            state.peakSinceSnapshot = 0
        }
    }

    public func append(buffer: AVAudioPCMBuffer) {
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return }
        let srcRate = buffer.format.sampleRate
        guard srcRate > 0 else { return }

        var mono = [Float](repeating: 0, count: frameLength)
        if let floatData = buffer.floatChannelData?[0] {
            for i in 0..<frameLength {
                let v = floatData[i]
                mono[i] = v.isFinite ? v : 0
            }
        } else if let int16Data = buffer.int16ChannelData?[0] {
            let scale: Float = 1.0 / Float(Int16.max)
            for i in 0..<frameLength {
                mono[i] = Float(int16Data[i]) * scale
            }
        } else if let int32Data = buffer.int32ChannelData?[0] {
            let scale: Float = 1.0 / Float(Int32.max)
            for i in 0..<frameLength {
                mono[i] = Float(int32Data[i]) * scale
            }
        } else {
            return
        }

        let resampled: [Float]
        if abs(srcRate - targetSampleRate) < 1.0 {
            resampled = mono
        } else {
            let ratio = srcRate / targetSampleRate
            let outCount = max(1, Int(Double(frameLength) / ratio))
            var out = [Float](repeating: 0, count: outCount)
            for i in 0..<outCount {
                let srcPos = Double(i) * ratio
                let idx = min(Int(srcPos), frameLength - 1)
                let nextIdx = min(idx + 1, frameLength - 1)
                let frac = Float(srcPos - Double(idx))
                out[i] = mono[idx] * (1 - frac) + mono[nextIdx] * frac
            }
            resampled = out
        }

        var localPeak: Float = 0
        for s in resampled {
            let a = abs(s)
            if a > localPeak { localPeak = a }
        }

        let peakValue = localPeak
        let maxCap = maxSamples
        lock.withLock { state in
            state.samples.append(contentsOf: resampled)
            if state.samples.count > maxCap {
                state.samples.removeFirst(state.samples.count - maxCap)
            }
            state.newSamplesSinceSnapshot += resampled.count
            if peakValue > state.peakSinceSnapshot {
                state.peakSinceSnapshot = peakValue
            }
        }
    }

    public func consumeWAVSnapshotIfActive(minNewSamples: Int = 8_000, vadThreshold: Float = 0.015) -> Data? {
        let extracted: [Float]? = lock.withLock { state in
            guard state.samples.count >= minNewSamples,
                  state.newSamplesSinceSnapshot >= minNewSamples,
                  state.peakSinceSnapshot >= vadThreshold else {
                return nil
            }
            state.newSamplesSinceSnapshot = 0
            state.peakSinceSnapshot = 0
            return state.samples
        }

        guard let samples = extracted, !samples.isEmpty else { return nil }
        return Self.encodePCM16WAV(samples: samples, sampleRate: 16_000)
    }

    public static func encodePCM16WAV(samples: [Float], sampleRate: UInt32 = 16_000) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate: UInt32 = sampleRate * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign: UInt16 = numChannels * (bitsPerSample / 8)
        let dataSize = UInt32(samples.count * 2)
        let chunkSize = 36 + dataSize

        var data = Data(capacity: 44 + Int(dataSize))

        func appendASCII(_ str: String) {
            data.append(contentsOf: str.utf8)
        }
        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendLE(chunkSize)
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE(UInt32(16))
        appendLE(UInt16(1))
        appendLE(numChannels)
        appendLE(sampleRate)
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        appendASCII("data")
        appendLE(dataSize)

        for sample in samples {
            let clamped = min(max(sample, -1.0), 1.0)
            let int16Val = Int16((clamped * Float(Int16.max)).rounded())
            appendLE(int16Val)
        }
        return data
    }
}

// MARK: - Cohere Transcribe Client

public final class CohereTranscribeClient: Sendable {
    public let profile: CohereClientProfile
    private let session: URLSession

    public init(profile: CohereClientProfile = .realtime) {
        self.profile = profile
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = profile.timeoutIntervalForRequest
        config.timeoutIntervalForResource = profile.timeoutIntervalForResource
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        self.session = URLSession(configuration: config)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    public func transcribe(
        wavData: Data,
        config: CohereTranscribeConfig,
        filename: String = "audio.wav"
    ) async throws -> String {
        guard Self.isValidEndpoint(config.endpointURL) else {
            throw CohereTranscribeError.invalidEndpoint
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: config.endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = profile.timeoutIntervalForRequest
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        // Security guard: never transmit Authorization credentials to localhost.
        if !Self.isLocalhost(config.endpointURL) {
            let trimmedKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
        }

        var body = Data()
        func appendField(name: String, value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }

        appendField(name: "model", value: CohereSecurityValidator.validatedModelID(config.modelID))
        appendField(name: "language", value: config.languageCode)

        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: audio/wav\r\n\r\n".utf8))
        body.append(wavData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CohereTranscribeError.emptyResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw CohereTranscribeError.httpError(statusCode: http.statusCode, body: msg)
        }

        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let text = (json["text"] as? String) ?? (json["transcript"] as? String) {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let plain = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !plain.isEmpty {
            return plain
        }
        return ""
    }

    // MARK: - Local Server URL Builders & Health Probing

    public static func baseURL(port: Int) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "localhost"
        components.port = CohereSecurityValidator.validatedPort(port)
        return components.url
    }

    public static func transcriptionURL(port: Int) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "localhost"
        components.port = CohereSecurityValidator.validatedPort(port)
        components.path = "/v1/audio/transcriptions"
        return components.url
    }

    public static func probeServer(baseURL: URL, timeout: TimeInterval = 0.6) async -> Bool {
        guard isValidEndpoint(baseURL) else { return false }

        let safeTimeout = max(0.1, timeout)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = safeTimeout
        config.timeoutIntervalForResource = safeTimeout
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        let probeSession = URLSession(configuration: config)
        defer { probeSession.finishTasksAndInvalidate() }

        if let modelsURL = buildProbeURL(baseURL: baseURL, path: "/v1/models"),
           await checkEndpoint(url: modelsURL, session: probeSession, timeout: safeTimeout, requireJSON: true) {
            return true
        }

        if let healthURL = buildProbeURL(baseURL: baseURL, path: "/health"),
           await checkEndpoint(url: healthURL, session: probeSession, timeout: safeTimeout, requireJSON: false) {
            return true
        }

        return false
    }

    private static func isValidEndpoint(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        return true
    }

    private static func isLocalhost(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "localhost" || host == "::1" || host == "[::1]"
    }

    private static func buildProbeURL(baseURL: URL, path: String) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.path = path
        components.query = nil
        components.fragment = nil
        return components.url
    }

    private static func checkEndpoint(
        url: URL,
        session: URLSession,
        timeout: TimeInterval,
        requireJSON: Bool
    ) async -> Bool {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return false
            }

            if requireJSON {
                return isValidJSONPayload(data)
            }
            if isValidJSONPayload(data) {
                return true
            }

            let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if contentType.contains("text/html") {
                return false
            }

            let text = (String(data: data, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if text.lowercased().hasPrefix("<html") || text.lowercased().hasPrefix("<!doctype") {
                return false
            }
            return text.isEmpty || text.count <= 128
        } catch {
            return false
        }
    }

    private static func isValidJSONPayload(_ data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        guard let obj = try? JSONSerialization.jsonObject(with: data, options: []) else {
            return false
        }
        return obj is [String: Any] || obj is [Any]
    }
}
