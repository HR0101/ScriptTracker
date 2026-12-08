import Foundation

public enum CohereSecurityValidator: Sendable {
    public static let allowedModelIDs: Set<String> = [
        "cohere-transcribe-2.0-nano",
        "cohere-transcribe-2.0"
    ]

    private static let defaultModelID = "cohere-transcribe-2.0-nano"
    private static let minPort = 1024
    private static let maxPort = 65535
    private static let maxModelIDLength = 97
    private static let groupAndOtherWriteMask: UInt16 = 0o022
    private static let worldWriteMask: UInt16 = 0o002

    private static let defaultSafePathDirs: [String] = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin"
    ]

    /// 許可リストまたは厳格パターンを通過しない場合は安全なデフォルトにフォールバックする。
    public static func validatedModelID(_ raw: String) -> String {
        strictValidatedModelID(raw) ?? defaultModelID
    }

    /// 検証済み `modelID` から Hugging Face リポジトリ識別子を返す。不正な入力の場合は `nil`。
    public static func validatedModelRepo(from modelID: String) -> String? {
        guard let safeID = strictValidatedModelID(modelID) else {
            return nil
        }
        return "CohereLabs/\(safeID)"
    }

    /// ポート番号を非特権ポート範囲（1024...65535）にクランプする。
    public static func validatedPort(_ port: Int) -> Int {
        min(max(port, minPort), maxPort)
    }

    /// シンボリックリンク解決後の実体パスが実行可能な通常ファイルであり、
    /// group/other 書き込みビット（`0o022`）が立っていないことを検証する。
    public static func isSafeExecutable(atPath path: String) -> Bool {
        guard path.hasPrefix("/") else {
            return false
        }

        let resolvedPath = URL(fileURLWithPath: path)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path

        guard resolvedPath.hasPrefix("/") else {
            return false
        }

        let fileManager = FileManager.default
        guard fileManager.isExecutableFile(atPath: resolvedPath) else {
            return false
        }

        guard let attributes = try? fileManager.attributesOfItem(atPath: resolvedPath),
              let fileType = attributes[.type] as? FileAttributeType,
              fileType == .typeRegular,
              let permissions = attributes[.posixPermissions] as? NSNumber
        else {
            return false
        }

        let mode = permissions.uint16Value
        return (mode & groupAndOtherWriteMask) == 0
    }

    /// 危険な Python / ダイナミックリンカ関連環境変数を一切継承せず、最小限の安全な環境辞書を構築する。
    public static func sanitizedEnvironment(extraPathDirs: [String] = []) -> [String: String] {
        let currentEnv = ProcessInfo.processInfo.environment
        let home = currentEnv["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        let user = currentEnv["USER"].flatMap { $0.isEmpty ? nil : $0 } ?? NSUserName()

        var seenDirs = Set<String>()
        var safePathDirs: [String] = []

        for candidate in extraPathDirs {
            guard let safeDir = validatedPathDirectory(candidate),
                  seenDirs.insert(safeDir).inserted
            else {
                continue
            }
            safePathDirs.append(safeDir)
        }

        for dir in defaultSafePathDirs {
            if seenDirs.insert(dir).inserted {
                safePathDirs.append(dir)
            }
        }

        return [
            "HOME": home,
            "USER": user,
            "LANG": "en_US.UTF-8",
            "PYTHONUNBUFFERED": "1",
            "PATH": safePathDirs.joined(separator: ":")
        ]
    }

    /// `Bearer ...` や認証トークン、長大な不透明トークン文字列を `[REDACTED]` にマスクする。
    public static func redactLogLine(_ line: String) -> String {
        guard !line.isEmpty else {
            return line
        }

        let rules: [(pattern: String, template: String)] = [
            (#"(?i)\bBearer\s+[A-Za-z0-9._~+/=-]+"#, "Bearer [REDACTED]"),
            (#"(?i)\b(Authorization)\s*[:=]\s*(?:Basic|Token|Digest)\s+[A-Za-z0-9._~+/=-]+"#, "$1: [REDACTED]"),
            (#"(?i)\b(token|secret|credential|password)\s*[:=]\s*["']?[^\s"',;]+["']?"#, "$1=[REDACTED]"),
            (#"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b"#, "[REDACTED]"),
            (#"(?<![A-Za-z0-9/_.-])[A-Za-z0-9_+=-]{32,}(?![A-Za-z0-9/_.-])"#, "[REDACTED]")
        ]

        var redacted = line
        for rule in rules {
            guard let regex = try? NSRegularExpression(pattern: rule.pattern) else {
                continue
            }
            let fullRange = NSRange(redacted.startIndex..., in: redacted)
            redacted = regex.stringByReplacingMatches(
                in: redacted,
                options: [],
                range: fullRange,
                withTemplate: rule.template
            )
        }

        return redacted
    }

    // MARK: - Private Helpers

    private static func strictValidatedModelID(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        if allowedModelIDs.contains(trimmed) {
            return trimmed
        }

        guard !trimmed.hasPrefix("-"), !trimmed.contains("..") else {
            return nil
        }

        let scalars = Array(trimmed.unicodeScalars)
        guard (1...maxModelIDLength).contains(scalars.count),
              let first = scalars.first,
              isASCIIAlphanumeric(first)
        else {
            return nil
        }

        for scalar in scalars.dropFirst() {
            let isAllowed = isASCIIAlphanumeric(scalar)
                || scalar == "."
                || scalar == "_"
                || scalar == "-"
            if !isAllowed {
                return nil
            }
        }

        return trimmed
    }

    private static func isASCIIAlphanumeric(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x30...0x39,
             0x41...0x5A,
             0x61...0x7A:
            return true
        default:
            return false
        }
    }

    private static func validatedPathDirectory(_ rawDir: String) -> String? {
        let trimmed = rawDir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"),
              !trimmed.contains(":"),
              !trimmed.contains("\0"),
              !trimmed.contains("\n"),
              !trimmed.contains("\r")
        else {
            return nil
        }

        let resolved = URL(fileURLWithPath: trimmed)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path

        guard resolved.hasPrefix("/") else {
            return nil
        }

        guard let attributes = try? FileManager.default.attributesOfItem(atPath: resolved),
              let fileType = attributes[.type] as? FileAttributeType,
              fileType == .typeDirectory,
              let permissions = attributes[.posixPermissions] as? NSNumber
        else {
            return nil
        }

        let mode = permissions.uint16Value
        guard (mode & worldWriteMask) == 0 else {
            return nil
        }

        return resolved
    }
}
