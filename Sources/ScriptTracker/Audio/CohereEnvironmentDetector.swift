import Foundation

public struct CohereLaunchCandidate: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case appVenv
        case mlxAudioBinary
        case pythonModule
        case uvx
    }

    public let kind: Kind
    public let executablePath: String
    public let displayName: String

    public init(kind: Kind, executablePath: String, displayName: String) {
        self.kind = kind
        self.executablePath = executablePath
        self.displayName = displayName
    }

    public var kindLabel: String {
        switch kind {
        case .appVenv:
            return "専用仮想環境"
        case .mlxAudioBinary:
            return "mlx_audio.server"
        case .pythonModule:
            return "Python モジュール"
        case .uvx:
            return "uvx"
        }
    }

    public func arguments(modelRepo: String, port: Int) -> [String] {
        let portString = String(CohereSecurityValidator.validatedPort(port))
        switch kind {
        case .appVenv, .mlxAudioBinary:
            return ["--host", "localhost", "--port", portString]
        case .pythonModule:
            return ["-m", "mlx_audio.server", "--host", "localhost", "--port", portString]
        case .uvx:
            return ["--from", "mlx-audio", "mlx_audio.server", "--host", "localhost", "--port", portString]
        }
    }
}

public struct CohereEnvironmentReport: Sendable, Equatable {
    public let isAppleSilicon: Bool
    public let detectedCandidate: CohereLaunchCandidate?
    public let searchedDirectories: [String]
    public let summary: String
    public let installCommand: String

    public var isRuntimeAvailable: Bool {
        isAppleSilicon && detectedCandidate != nil
    }

    public init(
        isAppleSilicon: Bool,
        detectedCandidate: CohereLaunchCandidate?,
        searchedDirectories: [String],
        summary: String,
        installCommand: String
    ) {
        self.isAppleSilicon = isAppleSilicon
        self.detectedCandidate = detectedCandidate
        self.searchedDirectories = searchedDirectories
        self.summary = summary
        self.installCommand = installCommand
    }
}

public enum CohereEnvironmentDetector {
    private static let appVenvDirectoryCount = 2

    public static let standardSearchDirectories: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "\(home)/Library/Application Support/ScriptTracker/venv/bin",
            "\(home)/.scripttracker/venv/bin",
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.pyenv/shims",
            "\(home)/miniforge3/bin",
            "\(home)/miniconda3/bin"
        ]
    }()

    public static func detect() -> CohereEnvironmentReport {
        let appleSilicon = isAppleSiliconArchitecture
        let directories = standardSearchDirectories
        let installCommand = resolveInstallCommand(in: directories)

        guard appleSilicon else {
            return CohereEnvironmentReport(
                isAppleSilicon: false,
                detectedCandidate: nil,
                searchedDirectories: directories,
                summary: "Apple Silicon (arm64) 環境ではないため、MLX ローカル推論サーバーを起動できません。",
                installCommand: installCommand
            )
        }

        let candidate = detectBestCandidate(in: directories)
        let summary: String
        if let candidate {
            summary = "\(candidate.kindLabel) を検出: \(abbreviateHomePath(candidate.executablePath))"
        } else {
            summary = "mlx_audio.server が未導入です（\(installCommand) で導入可能）。"
        }

        return CohereEnvironmentReport(
            isAppleSilicon: true,
            detectedCandidate: candidate,
            searchedDirectories: directories,
            summary: summary,
            installCommand: installCommand
        )
    }

    private static var isAppleSiliconArchitecture: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    private static func detectBestCandidate(in directories: [String]) -> CohereLaunchCandidate? {
        let appVenvDirectories = Array(directories.prefix(appVenvDirectoryCount))
        let remainingDirectories = Array(directories.dropFirst(appVenvDirectoryCount))

        // 1) 専用 venv 内の mlx_audio.server
        if let path = findExecutable(named: "mlx_audio.server", in: appVenvDirectories) {
            return CohereLaunchCandidate(
                kind: .appVenv,
                executablePath: path,
                displayName: "専用 venv"
            )
        }

        // 2) 探索ディレクトリ内の mlx_audio.server
        if let path = findExecutable(named: "mlx_audio.server", in: remainingDirectories) {
            return CohereLaunchCandidate(
                kind: .mlxAudioBinary,
                executablePath: path,
                displayName: "mlx_audio.server"
            )
        }

        // 3) site-packages に mlx_audio が存在する python3（サブプロセス起動せず高速判定）
        for directory in directories {
            let pythonPath = (directory as NSString).appendingPathComponent("python3")
            guard isValidExecutable(atPath: pythonPath) else { continue }
            if hasMlxAudioInSitePackages(forPythonAt: pythonPath) {
                return CohereLaunchCandidate(
                    kind: .pythonModule,
                    executablePath: pythonPath,
                    displayName: "python3 -m mlx_audio.server"
                )
            }
        }

        // 4) uvx フォールバック
        if let path = findExecutable(named: "uvx", in: directories) {
            return CohereLaunchCandidate(
                kind: .uvx,
                executablePath: path,
                displayName: "uvx (mlx-audio)"
            )
        }

        return nil
    }

    private static func resolveInstallCommand(in directories: [String]) -> String {
        if findExecutable(named: "uv", in: directories) != nil {
            return "uv tool install mlx-audio"
        }
        return "pip3 install -U mlx-audio"
    }

    private static func findExecutable(named name: String, in directories: [String]) -> String? {
        for directory in directories {
            let candidatePath = (directory as NSString).appendingPathComponent(name)
            if isValidExecutable(atPath: candidatePath) {
                return candidatePath
            }
        }
        return nil
    }

    private static func isValidExecutable(atPath path: String) -> Bool {
        FileManager.default.isExecutableFile(atPath: path)
            && CohereSecurityValidator.isSafeExecutable(atPath: path)
    }

    private static func hasMlxAudioInSitePackages(forPythonAt pythonPath: String) -> Bool {
        let originalURL = URL(fileURLWithPath: pythonPath)
        let resolvedURL = originalURL.resolvingSymlinksInPath()

        var prefixURLs: [URL] = [
            originalURL.deletingLastPathComponent().deletingLastPathComponent()
        ]
        let resolvedPrefix = resolvedURL.deletingLastPathComponent().deletingLastPathComponent()
        if resolvedPrefix.path != prefixURLs[0].path {
            prefixURLs.append(resolvedPrefix)
        }

        let fileManager = FileManager.default
        for prefixURL in prefixURLs {
            let libURL = prefixURL.appendingPathComponent("lib", isDirectory: true)
            guard let libEntries = try? fileManager.contentsOfDirectory(
                at: libURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for entry in libEntries where entry.lastPathComponent.hasPrefix("python3") {
                let packageURL = entry
                    .appendingPathComponent("site-packages", isDirectory: true)
                    .appendingPathComponent("mlx_audio", isDirectory: true)
                var isDir: ObjCBool = false
                if fileManager.fileExists(atPath: packageURL.path, isDirectory: &isDir), isDir.boolValue {
                    return true
                }
            }
        }

        return false
    }

    private static func abbreviateHomePath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
