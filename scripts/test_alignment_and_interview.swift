#!/usr/bin/env swift
import Foundation

let fileManager = FileManager.default
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

let productionSources = [
    "Sources/ScriptTracker/Models/ScriptModels.swift",
    "Sources/ScriptTracker/Engine/PronunciationDictionary.swift",
    "Sources/ScriptTracker/Engine/PronunciationAndNormalizerEnhancements.swift",
    "Sources/ScriptTracker/Engine/TextNormalizer.swift",
    "Sources/ScriptTracker/Engine/ScriptCueParser.swift",
    "Sources/ScriptTracker/Engine/TeXMathParser.swift",
    "Sources/ScriptTracker/Engine/ScriptParser.swift",
    "Sources/ScriptTracker/Engine/ScriptAligner.swift",
    "Sources/ScriptTracker/Engine/InterviewCueEngine.swift",
    "scripts/edge_test_driver.swift"
].map { repoRoot.appendingPathComponent($0).path }

for path in productionSources where !fileManager.fileExists(atPath: path) {
    fputs("[ERROR] Missing source file: \(path)\n", stderr)
    exit(1)
}

let tempDir = fileManager.temporaryDirectory.appendingPathComponent("scripttracker_edge_tests_\(UUID().uuidString)")
try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? fileManager.removeItem(at: tempDir) }

let binaryPath = tempDir.appendingPathComponent("edge_test_runner").path

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/env")
compile.arguments = ["swiftc", "-O"] + productionSources + ["-o", binaryPath]
try compile.run()
compile.waitUntilExit()

if compile.terminationStatus != 0 {
    fputs("[ERROR] Compilation failed with status \(compile.terminationStatus)\n", stderr)
    exit(1)
}

let run = Process()
run.executableURL = URL(fileURLWithPath: binaryPath)
try run.run()
run.waitUntilExit()
exit(run.terminationStatus)
