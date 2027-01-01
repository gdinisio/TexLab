//
//  DocumentSession+Plot.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

/// Insert ▸ Plot…: puts a plot where you're writing, with what it needs in the preamble.
extension DocumentSession {
    /// Inserts `plot` on lines of its own, loading pgfplots if the document doesn't. In a
    /// main file both are undone together.
    func insertPlot(_ plot: Plot) {
        guard plot.canInsert, editor.isAvailable else { return }
        preparePreambleForPlots()
        let location = floatInsertionLocation
        let string = text as NSString
        guard location <= string.length else { return }
        // On the line itself if it's blank so far, or else on the next one.
        let line = string.lineRange(for: NSRange(location: location, length: 0))
        let before = string.substring(with: NSRange(location: line.location, length: location - line.location))
        let after = string.substring(with: NSRange(location: location, length: NSMaxRange(line) - location))
        let leading = before.allSatisfy(\.isWhitespace) ? "" : "\n"
        let trailing = after.allSatisfy(\.isWhitespace) && (after.contains(where: \.isNewline) || after.isEmpty) ? "" : "\n"

        let specification = plot.specification
        let title = String(localized: "Plot")
        editor.select(NSRange(location: location, length: 0))
        guard specification.isFigure else {
            editor.insert(Snippet(title, before: leading + plot.tikzPicture + trailing))
            return
        }
        let picture = plot.tikzPicture.split(separator: "\n").map { "\t" + $0 }.joined(separator: "\n")
        let caption = PlotText.words(specification.caption)
        let label = specification.label.isEmpty ? "" : "\t\\label{\(specification.label)}\n"
        // The insertion point goes in the caption if that's still to write.
        editor.insert(Snippet(
            title,
            before: leading + "\\begin{figure}[htbp]\n\t\\centering\n" + picture + "\n\t\\caption{" + caption,
            after: "}\n" + label + "\\end{figure}" + trailing
        ))
    }

    /// A label no other figure has.
    var unusedPlotLabel: String {
        let taken = Set(allLabels.map(\.key))
        var label = "fig:plot"
        var number = 2
        while taken.contains(label) {
            label = "fig:plot-\(number)"
            number += 1
        }
        return label
    }

    private func preparePreambleForPlots() {
        editPreamble(actionName: String(localized: "Add Package")) { [weak self] text in
            Self.plotPreambleInsertion(in: text) { self?.partOfPreamble($0) }
        }
    }

    /// A file of the project that a preamble reads, such as `preamble.tex` or `style.sty`.
    private func partOfPreamble(_ name: String) -> String? {
        guard let projectFolder else { return nil }
        for suffix in ["", ".tex", ".sty"] {
            let url = projectFolder.appending(path: name + suffix)
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.filePath, isDirectory: &isFolder), !isFolder.boolValue {
                return textOfFile(url)
            }
        }
        return nil
    }

    /// Languages whose babel settings give `:`, `=`, `;`, `<` or `"` a meaning of their own,
    /// which stops TikZ reading its options unless it loads its `babel` library.
    private static let languagesWithShorthands = [
        "french", "francais", "acadian", "canadien", "german", "austrian", "swissgerman", "spanish", "catalan", "galician",
        "italian", "portuguese", "brazil", "turkish", "dutch", "polish", "czech", "slovak", "slovene", "greek", "russian", "ukrainian", "estonian", "hungarian", "magyar"
    ]

    /// What a preamble lacks for pgfplots, and where it goes: the package, a `compat`
    /// setting, which pgfplots warns about when it's missing, and TikZ's babel library.
    /// `part` gives the text of files the preamble reads.
    static func plotPreambleInsertion(in text: String, part: (String) -> String?) -> (range: NSRange, text: String)? {
        let string = text as NSString
        let begin = string.range(of: "\\begin{document}")
        guard begin.location != NSNotFound else { return nil }

        // The preamble's commands, without comments, and those in the files it reads.
        var code = ""
        /// After the last `\usepackage`, and after the one that loads pgfplots.
        var afterPackages: Int?
        var afterPlots: Int?
        var pending = ""
        var location = 0
        while location < begin.location {
            let line = NSIntersectionRange(string.lineRange(for: NSRange(location: location, length: 0)), NSRange(location: 0, length: begin.location))
            let stripped = LaTeXText.stripComment(string.substring(with: line).trimmingCharacters(in: .newlines))
            code += stripped + "\n"
            location = NSMaxRange(line)
            if pending.isEmpty, !stripped.contains("\\usepackage") { continue }
            pending += stripped + "\n"
            // Options can run over several lines.
            guard pending.filter({ $0 == "{" }).count <= pending.filter({ $0 == "}" }).count,
                  pending.filter({ $0 == "[" }).count <= pending.filter({ $0 == "]" }).count,
                  pending.contains("}") else { continue }
            afterPackages = location
            if loadedPackages(in: pending).contains("pgfplots") { afterPlots = location }
            pending = ""
        }
        let names = try? NSRegularExpression(pattern: #"\\(?:input|include|usepackage|RequirePackage)\s*(?:\[[^\]]*\])?\s*\{([^{}]*)\}"#)
        let own = code as NSString
        for match in names?.matches(in: code, range: NSRange(location: 0, length: own.length)) ?? [] {
            for name in own.substring(with: match.range(at: 1)).split(separator: ",") {
                guard let text = part(name.trimmingCharacters(in: .whitespacesAndNewlines)) else { continue }
                code += text.components(separatedBy: "\n").map { LaTeXText.stripComment($0) }.joined(separator: "\n") + "\n"
            }
        }

        let isLoaded = loadedPackages(in: code).contains("pgfplots")
        var lines: [String] = []
        if !isLoaded { lines.append("\\usepackage{pgfplots}") }
        if code.range(of: #"compat\s*="#, options: .regularExpression) == nil { lines.append("\\pgfplotsset{compat=1.18}") }
        if loadedPackages(in: code).contains("babel"),
           languagesWithShorthands.contains(where: code.contains),
           code.range(of: #"\\usetikzlibrary\s*\{[^}]*\bbabel\b"#, options: .regularExpression) == nil {
            lines.append("\\usetikzlibrary{babel}")
        }
        guard !lines.isEmpty else { return nil }
        let start = string.lineRange(for: NSRange(location: begin.location, length: 0)).location
        // After the package itself; one loaded by another file is loaded by the end.
        let place = isLoaded ? afterPlots ?? start : afterPackages ?? start
        let isOwnLine = place == 0 || string.character(at: place - 1) == Char.newline
        return (NSRange(location: place, length: 0), (isOwnLine ? "" : "\n") + lines.joined(separator: "\n") + "\n")
    }
}
