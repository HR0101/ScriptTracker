import Foundation

public struct ImportedSlideScript: Sendable, Equatable {
    public let title: String
    public let content: String
    public let slideCount: Int
    public let sourceDescription: String

    public init(title: String, content: String, slideCount: Int, sourceDescription: String) {
        self.title = title
        self.content = content
        self.slideCount = slideCount
        self.sourceDescription = sourceDescription
    }
}

public enum SlideDeckImporterError: LocalizedError, Sendable, Equatable {
    case unsupportedFormat
    case extractionFailed(String)
    case noNotesFound

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat: return "サポートされていないスライド形式です。"
        case .extractionFailed(let reason): return "スライドからの原稿抽出に失敗しました: \(reason)"
        case .noNotesFound: return "発表者ノートが見つかりませんでした。"
        }
    }
}

public enum SlideDeckImporter {
    public static func convertMarpMarkdown(_ raw: String, title: String) -> ImportedSlideScript {
        let normalized = normalizeNewlines(raw)
        let withoutFrontmatter = stripLeadingYAMLFrontmatter(normalized)
        let rawSlides = splitMarkdownSlides(withoutFrontmatter)

        var sections: [String] = []
        sections.reserveCapacity(rawSlides.count)

        for (index, rawSlide) in rawSlides.enumerated() {
            let slideNumber = index + 1
            let heading = extractFirstHeading(from: rawSlide)
            let headerLine = heading.map { "## Slide \(slideNumber): \($0)" } ?? "## Slide \(slideNumber)"
            let notes = extractPresenterNotesFromHTMLComments(rawSlide)
            let body = !notes.isEmpty ? notes : cleanSlideBodyFallback(rawSlide, removingFirstHeading: heading != nil)
            sections.append(body.isEmpty ? headerLine : "\(headerLine)\n\(body)")
        }

        let content = sections.joined(separator: "\n\n[スライド切替]\n\n")
        return ImportedSlideScript(
            title: title,
            content: content,
            slideCount: rawSlides.count,
            sourceDescription: "Marp / Slidev Markdown"
        )
    }

    public static func importPPTX(from url: URL) throws -> ImportedSlideScript {
        guard url.pathExtension.lowercased() == "pptx" else {
            throw SlideDeckImporterError.unsupportedFormat
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw SlideDeckImporterError.extractionFailed("ファイルが存在しません")
        }

        let listOutput = try runUnzip(arguments: ["-Z1", url.path])
        guard let listString = String(data: listOutput, encoding: .utf8) else {
            throw SlideDeckImporterError.extractionFailed("ZIP一覧のデコードに失敗しました")
        }

        let noteEntries: [(number: Int, path: String)] = listString
            .split(whereSeparator: \.isNewline)
            .compactMap { line in
                let entry = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let number = notesSlideNumber(from: entry) else { return nil }
                return (number, entry)
            }
            .sorted { $0.number < $1.number }

        guard !noteEntries.isEmpty else {
            throw SlideDeckImporterError.noNotesFound
        }

        var sections: [String] = []
        for entry in noteEntries {
            let xmlData = try runUnzip(arguments: ["-p", url.path, entry.path])
            let text = try extractNotesText(fromPPTXNotesXML: xmlData, slideNumber: entry.number)
            guard !text.isEmpty else { continue }
            sections.append("## Slide \(entry.number)\n[スライド切替]\n\(text)")
        }

        guard !sections.isEmpty else {
            throw SlideDeckImporterError.noNotesFound
        }

        let title = url.deletingPathExtension().lastPathComponent
        return ImportedSlideScript(
            title: title.isEmpty ? "PowerPoint" : title,
            content: sections.joined(separator: "\n\n"),
            slideCount: sections.count,
            sourceDescription: "PowerPoint (\(url.lastPathComponent))"
        )
    }

    @MainActor
    public static func importFromFrontmostKeynote() throws -> ImportedSlideScript {
        let appleScriptSource = """
        tell application "System Events"
            if not (exists process "Keynote") then
                error "Keynote が起動していません。"
            end if
        end tell
        tell application "Keynote"
            if (count of documents) is 0 then
                error "Keynote でドキュメントが開かれていません。"
            end if
            set frontDoc to front document
            set docName to name of frontDoc
            set slideNotes to {}
            repeat with s in slides of frontDoc
                set n to presenter notes of s
                if n is missing value then
                    set end of slideNotes to ""
                else
                    set end of slideNotes to (n as text)
                end if
            end repeat
            return {docName, slideNotes}
        end tell
        """

        guard let script = NSAppleScript(source: appleScriptSource) else {
            throw SlideDeckImporterError.extractionFailed("AppleScript の初期化に失敗しました。")
        }

        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let message = (errorInfo[NSAppleScript.errorMessage] as? String) ?? "Keynote からの取得に失敗しました。"
            throw SlideDeckImporterError.extractionFailed(message)
        }

        guard descriptor.numberOfItems >= 2,
              let docNameDescriptor = descriptor.atIndex(1),
              let notesListDescriptor = descriptor.atIndex(2) else {
            throw SlideDeckImporterError.extractionFailed("Keynote の応答形式が不正です。")
        }

        let rawTitle = docNameDescriptor.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = rawTitle.isEmpty ? "Keynote" : rawTitle
        let totalSlides = notesListDescriptor.numberOfItems
        guard totalSlides > 0 else { throw SlideDeckImporterError.noNotesFound }

        var sections: [String] = []
        for idx in 1...totalSlides {
            let rawNote = notesListDescriptor.atIndex(idx)?.stringValue ?? ""
            let cleaned = normalizeNewlines(rawNote).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            sections.append("## Slide \(idx)\n[スライド切替]\n\(cleaned)")
        }

        guard !sections.isEmpty else { throw SlideDeckImporterError.noNotesFound }

        return ImportedSlideScript(
            title: title,
            content: sections.joined(separator: "\n\n"),
            slideCount: sections.count,
            sourceDescription: "Keynote (\(title))"
        )
    }

    private static func normalizeNewlines(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static func stripLeadingYAMLFrontmatter(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let firstIdx = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
              lines[firstIdx].trimmingCharacters(in: .whitespaces) == "---" else {
            return text
        }
        var idx = firstIdx + 1
        while idx < lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                return lines.suffix(from: idx + 1).joined(separator: "\n")
            }
            idx += 1
        }
        return text
    }

    private static func splitMarkdownSlides(_ text: String) -> [String] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var slides: [String] = []
        var currentLines: [String] = []
        var inCodeFence = false
        var fenceDelimiter = ""
        var inHTMLComment = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !inHTMLComment {
                if !inCodeFence {
                    if trimmed.hasPrefix("```") { inCodeFence = true; fenceDelimiter = "```" }
                    else if trimmed.hasPrefix("~~~") { inCodeFence = true; fenceDelimiter = "~~~" }
                } else if trimmed.hasPrefix(fenceDelimiter) {
                    inCodeFence = false; fenceDelimiter = ""
                }
            }
            if !inCodeFence {
                if !inHTMLComment && trimmed.contains("<!--") && !trimmed.contains("-->") { inHTMLComment = true }
                else if inHTMLComment && trimmed.contains("-->") { inHTMLComment = false }
            }
            if !inCodeFence && !inHTMLComment && trimmed == "---" {
                let joined = currentLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty { slides.append(joined) }
                currentLines.removeAll(keepingCapacity: true)
            } else {
                currentLines.append(line)
            }
        }
        let tail = currentLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { slides.append(tail) }
        return slides
    }

    private static func extractFirstHeading(from slide: String) -> String? {
        let lines = slide.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var inCodeFence = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inCodeFence.toggle(); continue }
            if inCodeFence { continue }
            if trimmed.hasPrefix("#") {
                let rest = trimmed.drop(while: { $0 == "#" })
                if rest.first == " " || rest.first == "\t" {
                    let heading = rest.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#")).trimmingCharacters(in: .whitespaces)
                    if !heading.isEmpty { return heading }
                }
            }
        }
        return nil
    }

    private static func extractPresenterNotesFromHTMLComments(_ slide: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "<!--([\\s\\S]*?)-->") else { return "" }
        let nsSlide = slide as NSString
        let matches = regex.matches(in: slide, range: NSRange(location: 0, length: nsSlide.length))
        var notes: [String] = []
        for match in matches where match.numberOfRanges > 1 {
            let rawComment = nsSlide.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawComment.isEmpty, !isMarpDirectiveOnlyComment(rawComment) else { continue }
            notes.append(rawComment)
        }
        return notes.joined(separator: "\n\n")
    }

    private static func isMarpDirectiveOnlyComment(_ comment: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: "^_?[a-zA-Z][a-zA-Z0-9_-]*\\s*:\\s*.+$") else { return false }
        let lines = comment.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return true }
        return lines.allSatisfy { line in
            regex.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
        }
    }

    private static func cleanSlideBodyFallback(_ slide: String, removingFirstHeading: Bool) -> String {
        var working = slide
        if let regex = try? NSRegularExpression(pattern: "<!--[\\s\\S]*?-->") {
            working = regex.stringByReplacingMatches(in: working, range: NSRange(location: 0, length: (working as NSString).length), withTemplate: "")
        }
        var lines = working.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if removingFirstHeading {
            var removed = false
            lines.removeAll { line in
                if removed { return false }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("#") {
                    let rest = trimmed.drop(while: { $0 == "#" })
                    if rest.first == " " || rest.first == "\t" { removed = true; return true }
                }
                return false
            }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func runUnzip(arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = arguments
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        try process.run()
        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let msg = String(data: stderrData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw SlideDeckImporterError.extractionFailed(msg.isEmpty ? "unzip exit \(process.terminationStatus)" : msg)
        }
        return stdoutData
    }

    private static func notesSlideNumber(from entryPath: String) -> Int? {
        let prefix = "ppt/notesSlides/notesSlide"
        let suffix = ".xml"
        guard entryPath.hasPrefix(prefix), entryPath.hasSuffix(suffix) else { return nil }
        let num = entryPath.dropFirst(prefix.count).dropLast(suffix.count)
        guard !num.isEmpty, num.allSatisfy(\.isNumber) else { return nil }
        return Int(num)
    }

    private static func extractNotesText(fromPPTXNotesXML data: Data, slideNumber: Int) throws -> String {
        let delegate = PPTXNotesXMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw SlideDeckImporterError.extractionFailed(parser.parserError?.localizedDescription ?? "XML parse error")
        }
        var paragraphs = delegate.extractedParagraphs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if let last = paragraphs.last, last.allSatisfy(\.isNumber), (Int(last) == slideNumber || last.count <= 4) {
            paragraphs.removeLast()
        }
        return paragraphs.joined(separator: "\n")
    }
}

private final class PPTXNotesXMLParserDelegate: NSObject, XMLParserDelegate {
    private(set) var extractedParagraphs: [String] = []
    private var insideShape = false
    private var currentShapeIsSlideNumberPlaceholder = false
    private var currentShapeParagraphs: [String] = []
    private var insideParagraph = false
    private var currentParagraphText = ""
    private var insideTextNode = false
    private var currentTextBuffer = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "p:sp":
            insideShape = true
            currentShapeIsSlideNumberPlaceholder = false
            currentShapeParagraphs.removeAll(keepingCapacity: true)
        case "p:ph":
            if insideShape, let t = attributeDict["type"], t == "sldNum" || t == "sldImg" {
                currentShapeIsSlideNumberPlaceholder = true
            }
        case "a:p":
            insideParagraph = true
            currentParagraphText = ""
        case "a:t":
            if insideParagraph { insideTextNode = true; currentTextBuffer = "" }
        case "a:br":
            if insideParagraph { currentParagraphText.append("\n") }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if insideTextNode { currentTextBuffer.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "a:t":
            if insideTextNode {
                currentParagraphText.append(currentTextBuffer)
                currentTextBuffer = ""
                insideTextNode = false
            }
        case "a:p":
            if insideParagraph {
                if insideShape { currentShapeParagraphs.append(currentParagraphText) }
                else { extractedParagraphs.append(currentParagraphText) }
                currentParagraphText = ""
                insideParagraph = false
            }
        case "p:sp":
            if insideShape {
                if !currentShapeIsSlideNumberPlaceholder { extractedParagraphs.append(contentsOf: currentShapeParagraphs) }
                currentShapeParagraphs.removeAll(keepingCapacity: true)
                currentShapeIsSlideNumberPlaceholder = false
                insideShape = false
            }
        default:
            break
        }
    }
}
