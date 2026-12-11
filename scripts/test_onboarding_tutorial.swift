#!/usr/bin/env swift

import Foundation

let rootDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let modelSource = rootDir.appendingPathComponent("Sources/ScriptTracker/Models/OnboardingTutorialModels.swift").path

let tmpDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("scripttracker-tutorial-tests-\(UUID().uuidString)", isDirectory: true)
try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

let driverURL = tmpDir.appendingPathComponent("main.swift")
let binaryURL = tmpDir.appendingPathComponent("tutorial_tests")

let driverCode = """
import Foundation
import SwiftUI

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \\(message)\\n", stderr)
        exit(1)
    }
}

@MainActor
func runTests() {
    // 1. All 8 TutorialAnchorID cases exist and match TutorialStep.defaultSteps 1-to-1
    let allAnchors = TutorialAnchorID.allCases
    let defaultSteps = TutorialStep.defaultSteps
    expect(allAnchors.count == 8, "Expected 8 TutorialAnchorID cases, got \\(allAnchors.count)")
    expect(defaultSteps.count == 8, "Expected 8 default steps, got \\(defaultSteps.count)")
    expect(Set(defaultSteps.map(\\.id)) == Set(allAnchors), "defaultSteps IDs must match all TutorialAnchorID cases 1-to-1")

    // 2. Step numbering, non-empty titles/descriptions/systemImages
    for (idx, step) in defaultSteps.enumerated() {
        expect(step.stepNumber == idx + 1, "Step \\(idx) stepNumber mismatch")
        expect(!step.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty title at step \\(idx)")
        expect(!step.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty description at step \\(idx)")
        expect(!step.systemImage.isEmpty, "Empty systemImage at step \\(idx)")
    }

    // 3. Initial state
    let controller = OnboardingTutorialController()
    expect(!controller.isPresented, "Controller should start hidden")
    expect(controller.currentStepIndex == 0, "Controller should start at step 0")
    expect(controller.isFirstStep, "Step 0 must be first step")
    expect(!controller.isLastStep, "Step 0 must not be last step")
    expect(abs(controller.progressFraction - (1.0 / 8.0)) < 0.001, "Initial progressFraction should be 1/8")

    // 4. startIfNeeded(hasCompleted: true) must NOT present
    controller.startIfNeeded(hasCompleted: true)
    expect(!controller.isPresented, "startIfNeeded(hasCompleted: true) must not present")

    // 5. startIfNeeded(hasCompleted: false) presents at step 0
    controller.startIfNeeded(hasCompleted: false)
    expect(controller.isPresented, "startIfNeeded(hasCompleted: false) must present")
    expect(controller.currentStepIndex == 0, "Should start at index 0")

    // 6. previous() at step 0 is safe no-op
    controller.previous()
    expect(controller.currentStepIndex == 0, "previous() at step 0 must stay at 0")

    // 7. Forward and backward navigation
    var completionCount = 0
    controller.onCompleteOrSkip = { completionCount += 1 }
    controller.next()
    expect(controller.currentStepIndex == 1, "next() should advance to 1")
    expect(!controller.isFirstStep, "Step 1 is not first")
    controller.previous()
    expect(controller.currentStepIndex == 0, "previous() should return to 0")

    // 8. Stepping through to last step and completing
    for expected in 1..<8 {
        controller.next()
        expect(controller.currentStepIndex == expected, "Expected index \\(expected)")
    }
    expect(controller.isLastStep, "Step 7 must be last step")
    expect(abs(controller.progressFraction - 1.0) < 0.001, "Last step progress must be 1.0")
    controller.next()
    expect(!controller.isPresented, "next() on last step must dismiss tutorial")
    expect(completionCount == 1, "onCompleteOrSkip must fire once on complete")

    // 9. Replay with startTour() resets to step 0 and skip() fires callback
    controller.startTour()
    expect(controller.isPresented, "startTour() must present")
    expect(controller.currentStepIndex == 0, "startTour() must reset index to 0")
    controller.next()
    controller.skip()
    expect(!controller.isPresented, "skip() must dismiss")
    expect(completionCount == 2, "onCompleteOrSkip must fire on skip")

    // 10. Empty steps safety guard
    let emptyController = OnboardingTutorialController(steps: [])
    emptyController.startTour()
    expect(!emptyController.isPresented, "Empty controller must not present")
    expect(emptyController.currentStep == nil, "Empty controller currentStep must be nil")
    expect(emptyController.progressFraction == 0.0, "Empty controller progress must be 0")

    print("ALL_ONBOARDING_TUTORIAL_TESTS_PASSED (10/10)")
}

MainActor.assumeIsolated {
    runTests()
}
"""

try driverCode.write(to: driverURL, atomically: true, encoding: .utf8)

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = [modelSource, driverURL.path, "-o", binaryURL.path]
try compile.run()
compile.waitUntilExit()
if compile.terminationStatus != 0 {
    fputs("Failed to compile onboarding tutorial tests\\n", stderr)
    exit(compile.terminationStatus)
}

let run = Process()
run.executableURL = binaryURL
try run.run()
run.waitUntilExit()
exit(run.terminationStatus)
