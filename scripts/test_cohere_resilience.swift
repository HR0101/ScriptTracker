#!/usr/bin/env swift

import Foundation

// MARK: - Standalone Resilience Test Suite

enum CohereSecurityValidator {
    static let defaultModelID = "cohere-transcribe-2.0-nano"
    static let minPort = 1024
    static let maxPort = 65535

    private static let allowedEnvKeys: Set<String> = [
        "PATH", "HOME", "TMPDIR", "LANG", "LC_ALL", "USER", "LOGNAME", "XDG_CACHE_HOME", "HF_HOME"
    ]

    static func sanitizeModelID(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 64,
              !trimmed.hasPrefix("-"),
              !trimmed.hasPrefix("."),
              !trimmed.contains("..") else {
            return defaultModelID
        }
        let pattern = "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return defaultModelID }
        let range = NSRange(location: 0, length: trimmed.utf16.count)
        guard regex.firstMatch(in: trimmed, options: [], range: range) != nil else { return defaultModelID }
        return trimmed
    }

    static func validatePort(_ port: Int) -> Int {
        min(max(port, minPort), maxPort)
    }

    static func sanitizedEnvironment(
        from source: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in source where allowedEnvKeys.contains(key) {
            result[key] = value
        }
        result["PYTHONUNBUFFERED"] = "1"
        return result
    }

    static func redactLogLine(_ line: String) -> String {
        let pattern = "(?i)(Bearer\\s+)[A-Za-z0-9._\\-~+/=]+"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return line }
        let range = NSRange(location: 0, length: line.utf16.count)
        return regex.stringByReplacingMatches(in: line, options: [], range: range, withTemplate: "$1[REDACTED]")
    }
}

enum CohereClientProfile {
    case realtime
    case fullTranscription

    var requestTimeout: TimeInterval {
        switch self {
        case .realtime: return 4.5
        case .fullTranscription: return 60.0
        }
    }

    var resourceTimeout: TimeInterval {
        switch self {
        case .realtime: return 7.5
        case .fullTranscription: return 600.0
        }
    }
}

struct CohereTranscribeClient {
    let profile: CohereClientProfile
    var requestTimeout: TimeInterval { profile.requestTimeout }
    var resourceTimeout: TimeInterval { profile.resourceTimeout }

    static func transcriptionURL(port: Int) -> URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "localhost"
        components.port = CohereSecurityValidator.validatePort(port)
        components.path = "/v1/audio/transcriptions"
        return components.url!
    }
}

struct CohereCircuitBreaker {
    let failureThreshold: Int
    private(set) var consecutiveFailures: Int = 0
    private(set) var isOpen: Bool = false

    init(failureThreshold: Int = 3) { self.failureThreshold = max(1, failureThreshold) }

    mutating func recordFailure() {
        consecutiveFailures += 1
        if consecutiveFailures >= failureThreshold { isOpen = true }
    }

    mutating func recordSuccess() {
        consecutiveFailures = 0
        isOpen = false
    }
}

enum TranscriptionRoute: Equatable {
    case localCohere
    case cloudCohere
    case appleNative
}

struct CascadeFallbackResolver {
    let allowCloudFallback: Bool
    let authToken: String?

    func resolve(breaker: CohereCircuitBreaker) -> TranscriptionRoute {
        if !breaker.isOpen { return .localCohere }
        if allowCloudFallback,
           let token = authToken?.trimmingCharacters(in: .whitespacesAndNewlines),
           !token.isEmpty {
            return .cloudCohere
        }
        return .appleNative
    }
}

// MARK: - Tests

assert(CohereSecurityValidator.sanitizeModelID("cohere-transcribe-2.0-nano") == "cohere-transcribe-2.0-nano")
assert(CohereSecurityValidator.sanitizeModelID("cohere-transcribe-2.0") == "cohere-transcribe-2.0")
for unsafeID in ["; rm -rf /", "--evil-flag", "../etc/passwd", ""] {
    assert(CohereSecurityValidator.sanitizeModelID(unsafeID) == "cohere-transcribe-2.0-nano")
}
assert(CohereSecurityValidator.validatePort(80) == 1024)
assert(CohereSecurityValidator.validatePort(8000) == 8000)
assert(CohereSecurityValidator.validatePort(99999) == 65535)

let cleanEnv = CohereSecurityValidator.sanitizedEnvironment(from: [
    "PATH": "/usr/bin:/bin",
    "DYLD_INSERT_LIBRARIES": "/tmp/injected.dylib",
    "PYTHONPATH": "/tmp/evil",
    "PYTHONUNBUFFERED": "0"
])
assert(cleanEnv["DYLD_INSERT_LIBRARIES"] == nil)
assert(cleanEnv["PYTHONPATH"] == nil)
assert(cleanEnv["PYTHONUNBUFFERED"] == "1")

let redacted = CohereSecurityValidator.redactLogLine("Authorization: Bearer secret_token_12345")
assert(!redacted.contains("secret_token_12345") && redacted.contains("Bearer [REDACTED]"))

let rt = CohereTranscribeClient(profile: .realtime)
let full = CohereTranscribeClient(profile: .fullTranscription)
assert(rt.requestTimeout < full.requestTimeout)
assert(rt.resourceTimeout < full.resourceTimeout)

let url = CohereTranscribeClient.transcriptionURL(port: 8000)
assert(url.scheme == "http" && url.host == "localhost" && url.port == 8000 && url.path == "/v1/audio/transcriptions")

var breaker = CohereCircuitBreaker(failureThreshold: 3)
let strictLocal = CascadeFallbackResolver(allowCloudFallback: false, authToken: "tok_123")
let cloudEnabled = CascadeFallbackResolver(allowCloudFallback: true, authToken: "tok_123")
breaker.recordFailure()
breaker.recordFailure()
assert(!breaker.isOpen && strictLocal.resolve(breaker: breaker) == .localCohere)
breaker.recordFailure()
assert(breaker.isOpen)
assert(strictLocal.resolve(breaker: breaker) == .appleNative)
assert(cloudEnabled.resolve(breaker: breaker) == .cloudCohere)
breaker.recordSuccess()
assert(!breaker.isOpen)

print("ALL_COHERE_RESILIENCE_TESTS_PASSED")
