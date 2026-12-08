import SwiftUI

public struct MathFormulaView: View {
    public let latex: String
    public let fontSize: CGFloat
    public let color: Color
    public let isDisplay: Bool

    private let nodes: [MathNode]

    public init(latex: String, fontSize: CGFloat, color: Color, isDisplay: Bool = false) {
        self.latex = latex
        self.fontSize = max(10, fontSize)
        self.color = color
        self.isDisplay = isDisplay
        self.nodes = TeXMathParser.parse(latex)
    }

    public var body: some View {
        MathNodeListView(
            nodes: nodes,
            fontSize: fontSize,
            color: color,
            isDisplay: isDisplay
        )
        .fixedSize(horizontal: true, vertical: true)
    }
}

private struct MathNodeListView: View {
    let nodes: [MathNode]
    let fontSize: CGFloat
    let color: Color
    let isDisplay: Bool

    var body: some View {
        HStack(alignment: .center, spacing: max(0.5, fontSize * 0.03)) {
            ForEach(Array(nodes.enumerated()), id: \.offset) { _, node in
                MathNodeView(
                    node: node,
                    fontSize: fontSize,
                    color: color,
                    isDisplay: isDisplay
                )
            }
        }
    }
}

private struct MathNodeView: View {
    let node: MathNode
    let fontSize: CGFloat
    let color: Color
    let isDisplay: Bool

    var body: some View {
        switch node {
        case .symbol(let str, let style):
            styledText(str, style: style)

        case .number(let num):
            Text(num)
                .font(.system(size: fontSize, weight: .regular, design: .serif))
                .foregroundStyle(color)

        case .operatorSymbol(let op):
            Text(op)
                .font(.system(size: fontSize, weight: .regular, design: .serif))
                .foregroundStyle(color)
                .padding(.horizontal, max(2, fontSize * 0.14))

        case .fraction(let num, let den):
            let childSize = max(10, fontSize * (isDisplay ? 0.84 : 0.74))
            VStack(spacing: max(1, fontSize * 0.05)) {
                MathNodeListView(nodes: num, fontSize: childSize, color: color, isDisplay: false)
                    .padding(.horizontal, 3)
                Rectangle()
                    .fill(color.opacity(0.88))
                    .frame(height: max(1.0, fontSize * 0.05))
                MathNodeListView(nodes: den, fontSize: childSize, color: color, isDisplay: false)
                    .padding(.horizontal, 3)
            }
            .fixedSize(horizontal: true, vertical: true)
            .padding(.horizontal, 2)

        case .sqrt(let index, let radicand):
            HStack(alignment: .center, spacing: 0) {
                if let index, !index.isEmpty {
                    MathNodeListView(
                        nodes: index,
                        fontSize: max(8, fontSize * 0.56),
                        color: color,
                        isDisplay: false
                    )
                    .offset(x: fontSize * 0.14, y: -fontSize * 0.24)
                }

                HStack(alignment: .center, spacing: 1) {
                    RadicalTickShape()
                        .stroke(color, style: StrokeStyle(lineWidth: max(1.1, fontSize * 0.055), lineCap: .round, lineJoin: .round))
                        .frame(width: max(8, fontSize * 0.45), height: max(14, fontSize * 1.15))

                    VStack(spacing: 1) {
                        Rectangle()
                            .fill(color)
                            .frame(height: max(1.0, fontSize * 0.05))
                        MathNodeListView(nodes: radicand, fontSize: fontSize * 0.94, color: color, isDisplay: false)
                            .padding(.horizontal, 2)
                            .padding(.top, 1)
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: true)
            .padding(.horizontal, 1)

        case .script(let base, let sup, let sub):
            let scriptSize = max(9, fontSize * 0.64)
            HStack(alignment: .center, spacing: 0.5) {
                MathNodeListView(nodes: base, fontSize: fontSize, color: color, isDisplay: isDisplay)

                VStack(alignment: .leading, spacing: max(0, fontSize * 0.06)) {
                    if let sup, !sup.isEmpty {
                        MathNodeListView(nodes: sup, fontSize: scriptSize, color: color, isDisplay: false)
                            .offset(y: sub == nil ? -fontSize * 0.24 : -fontSize * 0.06)
                    } else if sub != nil {
                        Color.clear.frame(width: 1, height: scriptSize * 0.4)
                    }

                    if let sub, !sub.isEmpty {
                        MathNodeListView(nodes: sub, fontSize: scriptSize, color: color, isDisplay: false)
                            .offset(y: sup == nil ? fontSize * 0.24 : fontSize * 0.06)
                    } else if sup != nil {
                        Color.clear.frame(width: 1, height: scriptSize * 0.4)
                    }
                }
            }

        case .bigOperator(let sym, let lower, let upper):
            let isWordOp = sym.count > 1 && sym.first?.isASCII == true
            let opFontSize = isWordOp ? fontSize : fontSize * (isDisplay ? 1.42 : 1.18)
            let limitSize = max(9, fontSize * (isDisplay ? 0.60 : 0.54))

            VStack(spacing: 0) {
                if let upper, !upper.isEmpty {
                    MathNodeListView(nodes: upper, fontSize: limitSize, color: color, isDisplay: false)
                }
                Text(sym)
                    .font(.system(size: opFontSize, weight: .regular, design: .serif))
                    .foregroundStyle(color)
                    .fixedSize()
                if let lower, !lower.isEmpty {
                    MathNodeListView(nodes: lower, fontSize: limitSize, color: color, isDisplay: false)
                }
            }
            .padding(.horizontal, 2)

        case .accent(let kind, let body):
            accentView(kind: kind, body: body)

        case .delimited(let left, let right, let body):
            HStack(alignment: .center, spacing: 1) {
                if !left.isEmpty {
                    Text(left)
                        .font(.system(size: fontSize * 1.08, weight: .light, design: .serif))
                        .foregroundStyle(color)
                }
                MathNodeListView(nodes: body, fontSize: fontSize, color: color, isDisplay: isDisplay)
                if !right.isEmpty {
                    Text(right)
                        .font(.system(size: fontSize * 1.08, weight: .light, design: .serif))
                        .foregroundStyle(color)
                }
            }

        case .matrix(let rows, let left, let right):
            let cellSize = max(10, fontSize * 0.86)
            let bracketSize = max(fontSize * 1.2, cellSize * CGFloat(max(1, rows.count)) * 1.15)
            HStack(alignment: .center, spacing: 3) {
                if !left.isEmpty {
                    Text(left)
                        .font(.system(size: bracketSize, weight: .ultraLight, design: .serif))
                        .foregroundStyle(color)
                        .scaleEffect(x: 0.65, y: 1.0)
                }
                VStack(alignment: left == "{" && right.isEmpty ? .leading : .center, spacing: max(3, fontSize * 0.16)) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .center, spacing: max(10, fontSize * 0.45)) {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                MathNodeListView(nodes: cell, fontSize: cellSize, color: color, isDisplay: false)
                            }
                        }
                    }
                }
                if !right.isEmpty {
                    Text(right)
                        .font(.system(size: bracketSize, weight: .ultraLight, design: .serif))
                        .foregroundStyle(color)
                        .scaleEffect(x: 0.65, y: 1.0)
                }
            }
            .padding(.horizontal, 2)

        case .space(let width):
            Color.clear.frame(width: max(0, width * (fontSize / 20.0)), height: 1)

        case .text(let str):
            Text(str)
                .font(.system(size: fontSize * 0.90, weight: .regular))
                .foregroundStyle(color)
        }
    }

    @ViewBuilder
    private func styledText(_ str: String, style: MathTextStyle) -> some View {
        switch style {
        case .italic:
            Text(str)
                .font(.system(size: fontSize, weight: .regular, design: .serif))
                .italic()
                .foregroundStyle(color)
        case .upright:
            Text(str)
                .font(.system(size: fontSize, weight: .regular, design: .serif))
                .foregroundStyle(color)
        case .bold:
            Text(str)
                .font(.system(size: fontSize, weight: .bold, design: .serif))
                .foregroundStyle(color)
        case .blackboard:
            Text(str)
                .font(.system(size: fontSize, weight: .semibold, design: .serif))
                .foregroundStyle(color)
        }
    }

    @ViewBuilder
    private func accentView(kind: MathAccentKind, body: [MathNode]) -> some View {
        switch kind {
        case .hat:
            VStack(spacing: -fontSize * 0.34) {
                Text("^")
                    .font(.system(size: fontSize * 0.72, weight: .medium, design: .serif))
                    .foregroundStyle(color)
                MathNodeListView(nodes: body, fontSize: fontSize, color: color, isDisplay: false)
            }
        case .bar:
            VStack(spacing: 1) {
                Rectangle()
                    .fill(color)
                    .frame(height: max(1.0, fontSize * 0.05))
                MathNodeListView(nodes: body, fontSize: fontSize, color: color, isDisplay: false)
            }
        case .tilde:
            VStack(spacing: -fontSize * 0.34) {
                Text("~")
                    .font(.system(size: fontSize * 0.74, weight: .medium, design: .serif))
                    .foregroundStyle(color)
                MathNodeListView(nodes: body, fontSize: fontSize, color: color, isDisplay: false)
            }
        case .vec:
            VStack(spacing: -fontSize * 0.30) {
                Text("→")
                    .font(.system(size: fontSize * 0.56, weight: .medium, design: .serif))
                    .foregroundStyle(color)
                MathNodeListView(nodes: body, fontSize: fontSize, color: color, isDisplay: false)
            }
        case .dot:
            VStack(spacing: -fontSize * 0.38) {
                Text("·")
                    .font(.system(size: fontSize * 0.9, weight: .bold, design: .serif))
                    .foregroundStyle(color)
                MathNodeListView(nodes: body, fontSize: fontSize, color: color, isDisplay: false)
            }
        case .ddot:
            VStack(spacing: -fontSize * 0.38) {
                Text("··")
                    .font(.system(size: fontSize * 0.85, weight: .bold, design: .serif))
                    .foregroundStyle(color)
                MathNodeListView(nodes: body, fontSize: fontSize, color: color, isDisplay: false)
            }
        case .underline:
            VStack(spacing: 1) {
                MathNodeListView(nodes: body, fontSize: fontSize, color: color, isDisplay: false)
                Rectangle()
                    .fill(color)
                    .frame(height: max(1.0, fontSize * 0.05))
            }
        }
    }
}

private struct RadicalTickShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.08))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.25, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.52, y: rect.maxY - 1))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + 1))
        return path
    }
}
