#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

let size: CGFloat = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()

guard let ctx = CGContext(
    data: nil,
    width: Int(size),
    height: Int(size),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fatalError("Failed to create CGContext")
}

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

func cgColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
}

// MARK: - 1. macOS Squircle Base (Solid Obsidian Dark #14141B, Zero Gradients)

let margin: CGFloat = 88
let squircleRect = CGRect(x: margin, y: margin, width: size - margin * 2, height: size - margin * 2)
let squircleRadius: CGFloat = 192
let squirclePath = CGPath(
    roundedRect: squircleRect,
    cornerWidth: squircleRadius,
    cornerHeight: squircleRadius,
    transform: nil
)

// Crisp base fill
ctx.saveGState()
ctx.addPath(squirclePath)
ctx.setFillColor(cgColor(0.078, 0.078, 0.106)) // #14141B Obsidian Base
ctx.fillPath()
ctx.restoreGState()

// Crisp 10px solid inner border (#2B2B3A)
ctx.saveGState()
let borderRect = squircleRect.insetBy(dx: 5, dy: 5)
let borderPath = CGPath(
    roundedRect: borderRect,
    cornerWidth: squircleRadius - 5,
    cornerHeight: squircleRadius - 5,
    transform: nil
)
ctx.addPath(borderPath)
ctx.setStrokeColor(cgColor(0.180, 0.180, 0.243)) // #2E2E3E
ctx.setLineWidth(10)
ctx.strokePath()
ctx.restoreGState()

// MARK: - 2. Iconic Minimalist Mark: Bold Purple Tracking Caret + 3 Crisp Script Bars
// CoreGraphics origin is bottom-left!

let centerY: CGFloat = size * 0.50

// Left Bold Obsidian Purple Play/Tracking Caret (▸)
let caretX: CGFloat = 216
let caretW: CGFloat = 152
let caretH: CGFloat = 186

let caretPath = CGMutablePath()
let pTop = CGPoint(x: caretX, y: centerY + caretH / 2)
let pTip = CGPoint(x: caretX + caretW, y: centerY)
let pBot = CGPoint(x: caretX, y: centerY - caretH / 2)

// Rounded-vertex bold triangle for modern Apple/Swiss hardware feel
let cornerR: CGFloat = 22
caretPath.move(to: CGPoint(x: (pTop.x + pTip.x) / 2, y: (pTop.y + pTip.y) / 2))
caretPath.addArc(tangent1End: pTip, tangent2End: pBot, radius: cornerR)
caretPath.addArc(tangent1End: pBot, tangent2End: pTop, radius: cornerR)
caretPath.addArc(tangent1End: pTop, tangent2End: pTip, radius: cornerR)
caretPath.closeSubpath()

ctx.saveGState()
ctx.addPath(caretPath)
ctx.setFillColor(cgColor(0.545, 0.361, 0.965)) // Obsidian Amethyst #8B5CF6
ctx.fillPath()
ctx.restoreGState()

// Right 3 Bold Horizontal Script Bars
let barX: CGFloat = 414
let barHeight: CGFloat = 76
let barRadius: CGFloat = 38
let rowGap: CGFloat = 148

// Top bar (Past / Read line - muted slate #343447)
let topRect = CGRect(x: barX, y: centerY + rowGap - barHeight / 2, width: 320, height: barHeight)
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: topRect, cornerWidth: barRadius, cornerHeight: barRadius, transform: nil))
ctx.setFillColor(cgColor(0.220, 0.220, 0.294)) // #38384B
ctx.fillPath()
ctx.restoreGState()

// Middle bar (Active line - crisp off-white #F5F4FA, longest & boldest)
let midRect = CGRect(x: barX, y: centerY - barHeight / 2, width: 396, height: barHeight)
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: midRect, cornerWidth: barRadius, cornerHeight: barRadius, transform: nil))
ctx.setFillColor(cgColor(0.961, 0.957, 0.980)) // #F5F4FA
ctx.fillPath()
ctx.restoreGState()

// Bottom bar (Upcoming line - medium slate #52526B)
let botRect = CGRect(x: barX, y: centerY - rowGap - barHeight / 2, width: 256, height: barHeight)
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: botRect, cornerWidth: barRadius, cornerHeight: barRadius, transform: nil))
ctx.setFillColor(cgColor(0.341, 0.341, 0.443)) // #575771
ctx.fillPath()
ctx.restoreGState()

// Small crisp Obsidian Purple accent pill on the bottom-right (voice/live dot)
let dotSize: CGFloat = 76
let dotRect = CGRect(x: barX + 256 + 34, y: centerY - rowGap - dotSize / 2, width: dotSize, height: dotSize)
ctx.saveGState()
ctx.addPath(CGPath(ellipseIn: dotRect, transform: nil))
ctx.setFillColor(cgColor(0.655, 0.545, 0.980)) // Bright Amethyst #A78BFA
ctx.fillPath()
ctx.restoreGState()

// MARK: - 3. Export 1024px PNG

guard let cgImage = ctx.makeImage() else {
    fatalError("Failed to create CGImage")
}

let rep = NSBitmapImageRep(cgImage: cgImage)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fatalError("Failed to encode PNG")
}

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon_1024.png"
let outURL = URL(fileURLWithPath: outPath)
try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try pngData.write(to: outURL)
print("Generated icon PNG at \(outURL.path)")
