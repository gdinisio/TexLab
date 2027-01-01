//
//  PlotSpecification.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

/// The line colours offered. Each has a name xcolor always knows.
nonisolated enum PlotColor: String, CaseIterable, Identifiable, Codable, Sendable {
    case blue, red, green, orange, violet, teal, black

    var id: String { rawValue }

    var title: String {
        switch self {
        case .blue: String(localized: "Blue")
        case .red: String(localized: "Red")
        case .green: String(localized: "Green")
        case .orange: String(localized: "Orange")
        case .violet: String(localized: "Violet")
        case .teal: String(localized: "Teal")
        case .black: String(localized: "Black")
        }
    }

    /// The colour for LaTeX. Plain green is too bright on white paper.
    var latex: String {
        self == .green ? "green!50!black" : rawValue
    }

    /// The same colour, as red, green and blue.
    var components: (red: Double, green: Double, blue: Double) {
        switch self {
        case .blue: (0, 0, 1)
        case .red: (1, 0, 0)
        case .green: (0, 0.5, 0)
        case .orange: (1, 0.5, 0)
        case .violet: (0.5, 0, 0.5)
        case .teal: (0, 0.5, 0.5)
        case .black: (0, 0, 0)
        }
    }
}

/// What Insert ▸ Plot… makes, as it was typed.
nonisolated struct PlotSpecification: Codable, Equatable, Sendable {
    struct Function: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var text = ""
        var color = PlotColor.blue
        var legend = ""
    }

    enum Axes: String, CaseIterable, Identifiable, Codable, Sendable {
        case origin, box
        var id: String { rawValue }
    }

    var functions = [Function()]
    var xLow = "-5"
    var xHigh = "5"
    var yLow = ""
    var yHigh = ""
    var xLabel = "x"
    var yLabel = "y"
    var axes = Axes.origin
    var showsGrid = true
    var isFigure = true
    var caption = ""
    var label = ""

    /// A colour no function has yet.
    var unusedColor: PlotColor {
        PlotColor.allCases.first { color in !functions.contains { $0.color == color } } ?? .blue
    }
}

/// A plot worked out from its specification: what the preview draws, and the code.
nonisolated struct Plot: Sendable {
    enum Field: Hashable, Sendable {
        case function(UUID)
        case legend(UUID)
        case xLow, xHigh, yLow, yHigh, xLabel, yLabel, caption, label
    }

    struct Curve: Sendable {
        var function: PlotSpecification.Function
        var expression: PlotExpression
        var drawing: PlotDrawing
        /// Lines through the graph, in its own coordinates.
        var lines: [[(x: Double, y: Double)]]
    }

    enum Corner: String, Sendable {
        case northEast = "north east", northWest = "north west", southEast = "south east", southWest = "south west"
    }

    let specification: PlotSpecification
    private(set) var window = PlotWindow(x: -5...5, y: -5...5)
    private(set) var curves: [Curve] = []
    /// What is wrong in each field, in the order they're shown.
    private(set) var problems: [Field: PlotSyntaxError] = [:]
    /// Things worth knowing that don't stop the plot.
    private(set) var remarks: [UUID: String] = [:]
    private(set) var legendCorner = Corner.northEast

    private var bounds: [Field: PlotExpression] = [:]

    init(_ specification: PlotSpecification, decimalComma: Bool = false) {
        self.specification = specification
        readBounds(decimalComma: decimalComma)
        readNames()

        var expressions: [(PlotSpecification.Function, PlotExpression)] = []
        for function in specification.functions {
            // An empty row among others is only waiting to be filled in.
            if function.text.allSatisfy(\.isWhitespace) { continue }
            do throws(PlotSyntaxError) {
                expressions.append((function, try PlotParser.parse(function.text, decimalComma: decimalComma)))
            } catch {
                problems[.function(function.id)] = error
            }
        }
        let graphs = expressions.map { _, expression in
            PlotAnalysis(window.x) { expression.value(at: $0) }
        }
        window.y = PlotWindow.yRange(for: graphs, low: value(.yLow), high: value(.yHigh))
        for (graph, (function, expression)) in zip(graphs, expressions) {
            let drawing = PlotDrawing(graph, in: window) { expression.value(at: $0, roughly: true) }
            let lines = drawing.branches.map { drawing.points(along: $0, count: max(200, 2000 / drawing.branches.count)) }
            curves.append(Curve(function: function, expression: expression, drawing: drawing, lines: lines))
            if graph.stretches.isEmpty {
                remarks[function.id] = String(localized: "This has no value anywhere between \(PlotNumber.text(window.x.lowerBound)) and \(PlotNumber.text(window.x.upperBound)).")
            } else if drawing.branches.isEmpty {
                remarks[function.id] = String(localized: "This is outside the y range.")
            } else if drawing.isIncomplete {
                remarks[function.id] = String(localized: "This breaks in too many places to draw them all. Try a shorter x range.")
            }
        }
        legendCorner = emptiestCorner
    }

    /// Whether there is something to insert and nothing wrong.
    var canInsert: Bool {
        problems.isEmpty && curves.contains { !$0.drawing.commands.isEmpty }
    }

    /// Whether every function and the ends of the axes could be read.
    var isReadable: Bool {
        !problems.keys.contains { field in
            switch field {
            case .function, .xLow, .xHigh, .yLow, .yHigh: true
            default: false
            }
        }
    }

    var hasLegend: Bool {
        curves.contains { !$0.function.legend.isBlank && !$0.drawing.commands.isEmpty }
    }

    // MARK: - Reading the fields

    private func value(_ field: Field) -> Double? { bounds[field]?.value(at: 0) }

    private mutating func readBounds(decimalComma: Bool) {
        for (field, text) in [(Field.xLow, specification.xLow), (.xHigh, specification.xHigh), (.yLow, specification.yLow), (.yHigh, specification.yHigh)] {
            if text.isBlank {
                if field == .xLow || field == .xHigh {
                    problems[field] = PlotSyntaxError(message: String(localized: "The x axis needs a start and an end."), range: 0..<0)
                }
                continue
            }
            do throws(PlotSyntaxError) {
                let bound = try PlotParser.parseNumber(text, decimalComma: decimalComma)
                guard abs(bound.value(at: 0)) <= 1e5 else {
                    throw PlotSyntaxError(message: String(localized: "An axis can go up to 100000."), range: 0..<text.count)
                }
                bounds[field] = bound
            } catch {
                problems[field] = error
            }
        }
        for (low, high, text) in [(Field.xLow, Field.xHigh, specification.xHigh), (.yLow, .yHigh, specification.yHigh)] {
            guard let least = value(low), let most = value(high) else { continue }
            if least >= most {
                problems[high] = PlotSyntaxError(message: String(localized: "The end of an axis must be greater than its start."), range: 0..<text.count)
                bounds[high] = nil
            } else if most - least < 1e-3 * max(abs(least), abs(most)) || most - least < 1e-3 {
                // TeX works to five or six digits.
                problems[high] = PlotSyntaxError(message: String(localized: "This range is too narrow for TeX to plot."), range: 0..<text.count)
                bounds[high] = nil
            }
        }
        if let low = value(.xLow), let high = value(.xHigh) { window.x = low...high }
    }

    /// Checks the text that goes into the document as LaTeX, which a stray brace would break.
    private mutating func readNames() {
        var fields: [(Field, String)] = [(.xLabel, specification.xLabel), (.yLabel, specification.yLabel)]
        if specification.isFigure { fields.append((.caption, specification.caption)) }
        fields += specification.functions.map { (.legend($0.id), $0.legend) }
        for (field, text) in fields {
            if let problem = PlotText.problem(in: text) { problems[field] = problem }
        }
        if specification.isFigure, let bad = Array(specification.label).firstIndex(where: { "{}\\%#$&~^, ".contains($0) }) {
            problems[.label] = PlotSyntaxError(message: String(localized: "A label can have letters, numbers, colons and hyphens."), range: bad..<bad + 1)
        }
    }

    /// The corner the graphs leave most room in for a legend.
    private var emptiestCorner: Corner {
        var counts: [(Corner, Int)] = [(.northEast, 0), (.northWest, 0), (.southEast, 0), (.southWest, 0)]
        for point in curves.flatMap(\.lines).joined() {
            let x = (point.x - window.x.lowerBound) / window.width, y = (point.y - window.y.lowerBound) / window.height
            guard (0...1).contains(y), x < 0.35 || x > 0.65, y < 0.3 || y > 0.7 else { continue }
            counts[(y > 0.5 ? 0 : 2) + (x > 0.5 ? 0 : 1)].1 += 1
        }
        return counts.min { $0.1 < $1.1 }?.0 ?? .northEast
    }

    // MARK: - Code

    /// The `tikzpicture`, with tabs for indentation.
    var tikzPicture: String {
        let drawn = curves.filter { !$0.drawing.commands.isEmpty }
        let commands = drawn.flatMap(\.drawing.commands)
        // The number most plots have goes in the axis.
        let counts = Dictionary(grouping: commands.map(\.samples), by: \.self).mapValues(\.count)
        // Of equals the smaller, but not the 2 that suits only straight lines.
        let usual = counts.max { ($0.value, $0.key == 2 ? -10000 : -$0.key) < ($1.value, $1.key == 2 ? -10000 : -$1.key) }?.key ?? 101
        func bound(_ field: Field, _ value: Double) -> String { bounds[field]?.pgf ?? PlotNumber.text(value) }
        let (xLow, xHigh) = (bound(.xLow, window.x.lowerBound), bound(.xHigh, window.x.upperBound))

        var options = ["width=0.8\\linewidth", "height=0.55\\linewidth"]
        if specification.axes == .origin { options.append("axis lines=middle") }
        if !specification.xLabel.isBlank { options.append("xlabel={\(PlotText.latex(specification.xLabel))}") }
        if !specification.yLabel.isBlank { options.append("ylabel={\(PlotText.latex(specification.yLabel))}") }
        options.append("xmin=\(xLow), xmax=\(xHigh)")
        options.append("ymin=\(bound(.yLow, window.y.lowerBound)), ymax=\(bound(.yHigh, window.y.upperBound))")
        if specification.showsGrid { options.append("grid=major") }
        if commands.contains(where: { $0.domain == nil }) { options.append("domain=\(xLow):\(xHigh)") }
        options.append("samples=\(usual)")
        if drawn.contains(where: \.expression.usesAngles) { options.append("trig format plots=rad") }
        if commands.contains(where: { $0.limits != nil }) { options.append("unbounded coords=jump") }
        if hasLegend { options.append("legend pos=\(legendCorner.rawValue)") }

        var lines = ["\\begin{tikzpicture}", "\t\\begin{axis}["] + options.map { "\t\t\($0)," } + ["\t]"]
        for curve in drawn {
            let legend = curve.function.legend
            for (i, command) in curve.drawing.commands.enumerated() {
                var style = [curve.function.color.latex, "thick"]
                if let domain = command.domain {
                    style.append("domain=\(PlotNumber.text(domain.lowerBound)):\(PlotNumber.text(domain.upperBound))")
                }
                if command.samples != usual { style.append("samples=\(command.samples)") }
                if let limits = command.limits {
                    style.append("restrict y to domain=\(PlotNumber.text(limits.lowerBound)):\(PlotNumber.text(limits.upperBound))")
                }
                // The legend names the plots in order, so those without a name are left out.
                if hasLegend && (i > 0 || legend.isBlank) { style.append("forget plot") }
                lines.append("\t\t\\addplot[\(style.joined(separator: ", "))] {\(curve.expression.pgf)};")
                if i == 0 && !legend.isBlank { lines.append("\t\t\\addlegendentry{\(PlotText.latex(legend))}") }
            }
        }
        return (lines + ["\t\\end{axis}", "\\end{tikzpicture}"]).joined(separator: "\n")
    }
}

/// Labels, legends and captions: plain words or LaTeX.
nonisolated enum PlotText {
    /// `text` for the document. What looks like mathematics is set as such; in words, the
    /// characters LaTeX keeps for itself are escaped.
    static func latex(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isMath(text) { return "$\(text)$" }
        return words(text)
    }

    /// `text` as words, perhaps with `$…$` in it.
    static func words(_ text: String) -> String {
        var result = ""
        var isEscaped = false, isMath = false
        for character in text.trimmingCharacters(in: .whitespacesAndNewlines) {
            if !isEscaped, character == "%" || character == "#" || (character == "&") || (!isMath && "_^".contains(character)) {
                result += character == "^" ? "\\textasciicircum{}" : "\\\(character)"
            } else {
                result.append(character)
            }
            if character == "$" && !isEscaped { isMath.toggle() }
            isEscaped = character == "\\" && !isEscaped
        }
        return result
    }

    /// Whether this is a formula, such as `x`, `f(x)` or `y = x^2`, rather than words.
    static func isMath(_ text: String) -> Bool {
        guard !text.isEmpty, !text.contains("$"), !text.contains("%"), !text.contains("#"), !text.contains("&"),
              text.allSatisfy(\.isASCII) else { return false }
        // A word is two letters or more that aren't a command.
        var run = 0
        var isCommand = false
        for character in text {
            if character.isLetter {
                run += 1
                if run > 1 && !isCommand { return false }
            } else {
                run = 0
                isCommand = character == "\\"
            }
        }
        return text.contains { $0.isLetter || $0.isNumber }
    }

    /// What in `text` would stop the document typesetting.
    static func problem(in text: String) -> PlotSyntaxError? {
        var opened: [Int] = []
        var dollar: Int?
        var isEscaped = false
        let characters = Array(text)
        for (i, character) in characters.enumerated() {
            if !isEscaped {
                switch character {
                case "{": opened.append(i)
                case "}":
                    if opened.popLast() == nil {
                        return PlotSyntaxError(message: String(localized: "There is no opening brace for this “}”."), range: i..<i + 1)
                    }
                case "$": dollar = dollar == nil ? i : nil
                default: break
                }
            }
            isEscaped = character == "\\" && !isEscaped
        }
        if let brace = opened.first {
            return PlotSyntaxError(message: String(localized: "This brace isn't closed."), range: brace..<brace + 1)
        }
        if let dollar {
            return PlotSyntaxError(message: String(localized: "This “$” needs another to close it."), range: dollar..<dollar + 1)
        }
        if isEscaped {
            return PlotSyntaxError(message: String(localized: "A command's name is missing after “\\”."), range: characters.count - 1..<characters.count)
        }
        return nil
    }
}

nonisolated private extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
}
