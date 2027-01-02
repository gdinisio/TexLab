//
//  MathRenderer.swift
//  TexLab
//

import CoreGraphics
import Foundation
import PDFKit

/// A formula typeset for display in the editor.
nonisolated struct RenderedMath: Sendable {
    /// A one-page PDF of the formula, black on a transparent background.
    var pdfData: Data
    /// The page size in PDF points, for 10 pt text.
    var size: CGSize
    /// How far the formula reaches below the baseline, in PDF points.
    var depth: CGFloat
    // External TexLab specialist
    /// Where the numbers of its captions are, as parts of the page from its top left corner.
    var numberRects: [CGRect] = []
}

/// Typesets formulas with the user's TeX distribution, all in one run, so the editor can
/// show them exactly as they will look in the PDF — with the document's own macros. TikZ
/// drawings and tables are typeset the same way, in a run of their own, so a slow or broken
/// drawing never holds up the formulas.
///
/// Each formula becomes one page through the `preview` package (part of MacTeX), whose
/// `auctex` option reports every formula's height, depth and width in the log.
nonisolated enum MathRenderer {
    /// Whether the distribution has the `preview` package.
    static func isAvailable(in distribution: TeXDistribution) async -> Bool {
        guard let kpsewhich = distribution.executable("kpsewhich") else { return false }
        let output = FileManager.default.temporaryDirectory.appending(path: "TexLab-kpsewhich-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: output) }
        let result = await ProcessRunner.run(
            kpsewhich,
            arguments: ["preview.sty"],
            in: FileManager.default.temporaryDirectory,
            environment: ["PATH": distribution.searchPath, "HOME": NSHomeDirectory()],
            outputFile: output,
            timeout: 20
        )
        return result.succeeded && result.output.contains("preview.sty")
    }

    /// Renders `snippets` (keyed by `MathRegion.key`). Formulas TeX couldn't typeset are
    /// left out of the result. Files the preamble inputs are looked for in `sourceDirectory`.
    static func render(
        _ snippets: [String: MathRegion],
        preamble: String?,
        engine: TypesettingEngine,
        distribution: TeXDistribution,
        directory: URL,
        sourceDirectory: URL?
    ) async -> [String: RenderedMath] {
        guard !snippets.isEmpty, let executable = distribution.executable(engine.executableName) else { return [:] }
        let ordered = snippets.sorted { $0.key < $1.key }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var rendered: [String: RenderedMath] = [:]
        for isBlock in [false, true] {
            let group = ordered.filter { $0.value.isBlock == isBlock }
            guard !group.isEmpty else { continue }
            // Try the document's own preamble first, so its macros and packages work. If it
            // doesn't typeset at all (a preamble written for another class, say), fall back
            // to standard packages.
            let preambles = [preamble.map(sanitized), isBlock ? blockPreamble : minimalPreamble].compactMap { $0 }
            for candidate in preambles {
                if Task.isCancelled { return rendered }
                // External TexLab specialist
                // One that makes TeX stop, such as a drawing with a value set outside it,
                // leaves no PDF. The others are typeset without it.
                var remaining = group
                var results: [String: RenderedMath]?
                for _ in 0..<8 where !remaining.isEmpty && !Task.isCancelled {
                    var fatal: Int?
                    results = await run(remaining, preamble: candidate, jobName: isBlock ? "blocks" : "math", executable: executable, distribution: distribution, directory: directory, sourceDirectory: sourceDirectory, fatalSnippet: &fatal)
                    guard results == nil, let fatal, remaining.indices.contains(fatal - 1) else { break }
                    remaining.remove(at: fatal - 1)
                    results = [:]
                }
                if let results {
                    rendered.merge(results) { _, new in new }
                    break
                }
            }
        }
        return rendered
    }

    // MARK: - Running TeX

    private static let minimalPreamble = "\\usepackage{amsmath}\n\\usepackage{amssymb}\n"
    private static let blockPreamble = minimalPreamble + "\\usepackage{graphicx}\n\\usepackage{booktabs}\n\\usepackage{tabularx}\n\\usepackage{tikz}\n"

    private static func run(
        _ snippets: [(key: String, value: MathRegion)],
        preamble: String,
        jobName: String,
        executable: URL,
        distribution: TeXDistribution,
        directory: URL,
        sourceDirectory: URL?,
        // External TexLab specialist
        fatalSnippet: inout Int?
    ) async -> [String: RenderedMath]? {
        var source = "\\documentclass{article}\n" + preamble + "\n"
        if snippets.contains(where: { $0.value.isFloat }) {
            // A float is typeset in a minipage, where \caption works as in the float. Its
            // caption has the number the last typesetting gave it, or none: that depends on the
            // rest of the document.
            // External TexLab specialist
            source += #"""
            \makeatletter
            \providecommand\TexLabFloat[2][]{\def\@captype{#2}\if\relax\detokenize{#1}\relax\else
              \setcounter{#2}{0}\@namedef{the#2}{\ifcase\value{#2}#1\fi}%
              \expandafter\let\csname fnum@#2\expandafter\endcsname\csname TexLabNumber@#2\endcsname\fi}
            \AtBeginDocument{\expandafter\let\csname TexLabNumber@figure\endcsname\fnum@figure
              \expandafter\let\csname TexLabNumber@table\endcsname\fnum@table}

            """#
            source += "\\AtBeginDocument{\\def\\fnum@figure{\\figurename}\\def\\fnum@table{\\tablename}}\n\\makeatother\n"
        }
        source += "\\usepackage[active,tightpage,auctex]{preview}\n\\setlength\\PreviewBorder{1pt}\n\\pagestyle{empty}\n\\begin{document}\n"
        for (_, region) in snippets {
            if region.isBlock {
                // On lines of its own, so a comment at the end of a line ends there.
                source += "\\begin{preview}\n" + region.numberedSnippet + "\n\\end{preview}\n"
            } else {
                let math = region.isDisplay ? "\\displaystyle " + region.snippet : region.snippet
                source += "\\begin{preview}$" + math + "$\\end{preview}\n"
            }
        }
        source += "\\end{document}\n"

        let texFile = directory.appending(path: "\(jobName).tex")
        do {
            try Data(source.utf8).write(to: texFile)
        } catch {
            return nil
        }
        for suffix in ["pdf", "log", "aux"] {
            try? FileManager.default.removeItem(at: directory.appending(path: "\(jobName).\(suffix)"))
        }

        var environment = ProcessRunner.toolEnvironment
        environment["PATH"] = distribution.searchPath
        environment["max_print_line"] = "10000"
        if let sourceDirectory {
            // The trailing separator keeps the distribution's own search path.
            environment["TEXINPUTS"] = sourceDirectory.filePath + ":"
        }
        let result = await ProcessRunner.run(
            executable,
            arguments: ["-interaction=nonstopmode", "-file-line-error", "-output-directory=\(directory.filePath)", texFile.filePath],
            in: directory,
            environment: environment,
            outputFile: directory.appending(path: "\(jobName).console.txt"),
            timeout: 60
        )
        // External TexLab specialist
        guard result.launchError == nil, !result.wasCancelled, !result.timedOut else { return nil }
        let logData = (try? Data(contentsOf: directory.appending(path: "\(jobName).log"))) ?? Data()
        let report = PreviewReport(log: String(decoding: logData, as: UTF8.self))
        guard let document = PDFDocument(url: directory.appending(path: "\(jobName).pdf")),
              document.pageCount == snippets.count else {
            fatalSnippet = report.unfinishedSnippet
            return nil
        }

        var rendered: [String: RenderedMath] = [:]
        for (index, snippet) in snippets.enumerated() {
            let number = index + 1
            guard !report.failedSnippets.contains(number),
                  let page = document.page(at: index),
                  let data = page.dataRepresentation else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let depth = report.depths[number].map { $0 + report.bottomBorder } ?? report.bottomBorder
            rendered[snippet.key] = RenderedMath(pdfData: data, size: bounds.size, depth: depth, numberRects: numberRects(snippet.value.captionNumbers, on: page))
        }
        return rendered
    }

    // External TexLab specialist
    /// Where the numbers of captions are on the page: each after a word, as in Figure 3.
    private static func numberRects(_ numbers: [String], on page: PDFPage) -> [CGRect] {
        guard !numbers.isEmpty, let text = page.string as NSString? else { return [] }
        let bounds = page.bounds(for: .mediaBox)
        var rects: [CGRect] = []
        var start = 0
        for number in numbers {
            let pattern = #"(?<=\p{L}\.?\s?)"# + NSRegularExpression.escapedPattern(for: number) + #"(?![\p{L}\d]|\.\d)"#
            let found = text.range(of: pattern, options: .regularExpression, range: NSRange(location: start, length: text.length - start))
            guard found.location != NSNotFound, let box = page.selection(for: found)?.bounds(for: page), !box.isEmpty else { return [] }
            start = NSMaxRange(found)
            rects.append(CGRect(
                x: (box.minX - bounds.minX) / bounds.width, y: (bounds.maxY - box.maxY) / bounds.height,
                width: box.width / bounds.width, height: box.height / bounds.height
            ))
        }
        return rects
    }

    /// The document preamble without its class, which the renderer supplies.
    private static func sanitized(_ preamble: String) -> String {
        let string = preamble as NSString
        let classPattern = try! NSRegularExpression(pattern: #"\\documentclass\s*(?:\[[^\]]*\])?\s*\{[^{}]*\}"#)
        var result = classPattern.stringByReplacingMatches(in: preamble, range: NSRange(location: 0, length: string.length), withTemplate: "")
        if !result.contains("amsmath") && !result.contains("mathtools") {
            result += "\n\\usepackage{amsmath}"
        }
        if !result.contains("amssymb") && !result.contains("unicode-math") && !result.contains("amsfonts") {
            result += "\n\\usepackage{amssymb}"
        }
        return result
    }
}

/// What the `preview` package reports in the log.
nonisolated private struct PreviewReport {
    /// Depth below the baseline of each formula (1-based), in PDF points.
    var depths: [Int: CGFloat] = [:]
    /// Formulas with errors.
    var failedSnippets: Set<Int> = []
    // External TexLab specialist
    /// The formula TeX stopped in, when it didn't reach the end.
    var unfinishedSnippet: Int?
    /// The margin `tightpage` adds below each formula, in PDF points.
    var bottomBorder: CGFloat = 1

    private static let scaledPointsPerPoint = 65781.76
    private static let endedPattern = try! NSRegularExpression(pattern: #"Preview: Snippet (\d+) ended\.\((-?\d+)\+(-?\d+)x(-?\d+)\)"#)
    private static let startedPattern = try! NSRegularExpression(pattern: #"Preview: Snippet (\d+) started"#)
    private static let tightpagePattern = try! NSRegularExpression(pattern: #"Preview: Tightpage (-?\d+) (-?\d+) (-?\d+) (-?\d+)"#)
    private static let errorPattern = try! NSRegularExpression(pattern: #"^(?:\S+:\d+: |! )(.*)$"#)

    init(log: String) {
        var current: Int?
        for line in log.components(separatedBy: "\n") {
            let string = line as NSString
            let range = NSRange(location: 0, length: string.length)
            if let match = Self.tightpagePattern.firstMatch(in: line, range: range),
               let bottom = Double(string.substring(with: match.range(at: 2))) {
                bottomBorder = CGFloat(-bottom / Self.scaledPointsPerPoint)
            } else if let match = Self.startedPattern.firstMatch(in: line, range: range) {
                current = Int(string.substring(with: match.range(at: 1)))
            } else if let match = Self.endedPattern.firstMatch(in: line, range: range),
                      let number = Int(string.substring(with: match.range(at: 1))),
                      let depth = Double(string.substring(with: match.range(at: 3))) {
                depths[number] = CGFloat(depth / Self.scaledPointsPerPoint)
                current = nil
            } else if let current, let match = Self.errorPattern.firstMatch(in: line, range: range),
                      !string.substring(with: match.range(at: 1)).hasPrefix("Preview:") {
                failedSnippets.insert(current)
            }
        }
        // External TexLab specialist
        unfinishedSnippet = current
    }
}
