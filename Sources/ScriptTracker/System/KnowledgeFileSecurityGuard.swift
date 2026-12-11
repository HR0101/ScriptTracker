import Foundation

public enum FileIngestionVerdict: Equatable, Sendable {
    case allowed
    case rejected(reason: String)

    public var isAllowed: Bool {
        if case .allowed = self {
            return true
        }
        return false
    }
}

public enum KnowledgeFileSecurityGuard: Sendable {
    public static let maxMarkdownBytes: Int = 2 * 1024 * 1024

    public static let allowedExtensions: Set<String> = [
        "md",
        "markdown",
        "txt"
    ]

    public static let blockedDocumentExtensions: Set<String> = [
        "pdf",
        "tex",
        "ai",
        "psd",
        "jpg",
        "jpeg",
        "png",
        "docx",
        "pptx",
        "xlsx",
        "zip"
    ]

    private static let blockedDirectoryComponents: Set<String> = [
        ".git",
        ".obsidian"
    ]

    private static let redactionPlaceholder: String = "[REDACTED]"

    private static let sanitizationPatterns: [String] = [
        // Slack internal user / usergroup mentions (e.g. <@U12345678>, <@U12345678|name>)
        #"<@[A-Za-z0-9_.-]+(?:\|[^>]+)?>"#,
        #"<!subteam\^[A-Za-z0-9]+(?:\|[^>]+)?>"#,
        // Generic academic/student ID-like alphanumeric tokens (e.g. 24A1234)
        #"(?<![A-Za-z0-9])\d{2}[A-Za-z]\d{4}(?![A-Za-z0-9])"#,
        // @username style handle mentions (excluding email addresses)
        #"(?<![A-Za-z0-9._%+-])@[A-Za-z0-9_](?:[A-Za-z0-9._-]{0,30}[A-Za-z0-9_])?(?![A-Za-z0-9_-])"#
    ]

    public static func isBackupOrTemporaryFilename(_ filename: String) -> Bool {
        let name = (filename as NSString).lastPathComponent
        guard !name.isEmpty else {
            return false
        }

        let lowercased = name.lowercased()

        if lowercased == ".ds_store" {
            return true
        }
        if name.hasPrefix("._") || name.hasPrefix("~") || name.hasSuffix("~") {
            return true
        }
        if lowercased.contains(".bak") {
            return true
        }
        if lowercased.hasSuffix(".tmp") || lowercased.contains(".tmp.") {
            return true
        }
        if lowercased.hasSuffix(".swp") || lowercased.hasSuffix(".swo") {
            return true
        }

        return false
    }

    public static func validateForReadOnlyImport(
        url: URL,
        fileSize: Int? = nil
    ) -> FileIngestionVerdict {
        guard url.isFileURL else {
            return .rejected(reason: "ローカルファイル以外は読み込めません。")
        }

        if url.hasDirectoryPath {
            return .rejected(reason: "ディレクトリは直接読み込めません。対象のテキストファイルを指定してください。")
        }

        let pathComponents = url.pathComponents
        if pathComponents.contains("..") {
            return .rejected(reason: "相対パス参照（..）を含むファイルパスは安全のため拒否されました。")
        }

        for component in pathComponents {
            if blockedDirectoryComponents.contains(component.lowercased()) {
                return .rejected(reason: "内部管理ディレクトリ（\(component)）配下のファイルは読み込み対象外です。")
            }
        }

        let filename = url.lastPathComponent
        guard !filename.isEmpty else {
            return .rejected(reason: "ファイル名が空のため読み込めません。")
        }

        if isBackupOrTemporaryFilename(filename) {
            return .rejected(reason: "バックアップファイルまたは一時ファイル（\(filename)）は読み込み対象外です。")
        }

        let ext = url.pathExtension.lowercased()
        if blockedDocumentExtensions.contains(ext) {
            return .rejected(
                reason: "禁止されているファイル形式（.\(ext)）のため読み込めません。PDF・LaTeX・画像・Office文書・アーカイブ等のバイナリ/共有資料は取り込み対象外です。"
            )
        }

        guard allowedExtensions.contains(ext) else {
            if ext.isEmpty {
                return .rejected(reason: "拡張子のないファイルは読み込めません。許可形式は .md / .markdown / .txt のみです。")
            }
            return .rejected(reason: "未許可の拡張子（.\(ext)）です。許可形式は .md / .markdown / .txt のみです。")
        }

        if let fileSize {
            if fileSize < 0 {
                return .rejected(reason: "ファイルサイズが不正です。")
            }
            if fileSize > maxMarkdownBytes {
                return .rejected(reason: "ファイルサイズが上限（2MB）を超えています。")
            }
        }

        return .allowed
    }

    public static func validateTextData(_ data: Data) -> FileIngestionVerdict {
        if data.count > maxMarkdownBytes {
            return .rejected(reason: "データサイズが上限（2MB）を超えています。")
        }

        if data.contains(0x00) {
            return .rejected(reason: "バイナリデータ（NULバイト）が含まれているため読み込めません。")
        }

        guard String(data: data, encoding: .utf8) != nil else {
            return .rejected(reason: "UTF-8テキストとしてデコードできないため読み込めません。")
        }

        return .allowed
    }

    public static func sanitizeForExternalDisplay(_ text: String) -> String {
        guard !text.isEmpty else {
            return text
        }

        return sanitizationPatterns.reduce(text) { current, pattern in
            current.replacingOccurrences(
                of: pattern,
                with: redactionPlaceholder,
                options: .regularExpression
            )
        }
    }

    public static func shouldWarnExternalDisplayExposure(
        isMirroring: Bool,
        connectedScreenCount: Int,
        hasSensitiveQADeckLoaded: Bool
    ) -> String? {
        if isMirroring {
            return "画面ミラーリング（プロジェクター投影等）を検出しました。WindowPrivacyGuardは物理投影やミラーリングを遮断できないため、表示中のメモやQ&A内容が第三者に露出する恐れがあります。ミラーリングを解除するか、表示を停止してください。"
        }

        if connectedScreenCount > 1 && hasSensitiveQADeckLoaded {
            return "外部ディスプレイ接続中にQ&Aデッキが読み込まれています。ウィンドウを外部ディスプレイ側へ誤って移動すると内容が露出する恐れがあるため、メイン画面内での配置に注意してください。"
        }

        return nil
    }
}
