//
//  VisualBlock.swift
//  TexLab
//

import Foundation

/// A theorem-like environment in the source, which the Visual editor sets off with a
/// coloured bar beside it, indented text and a heading.
nonisolated struct VisualBlock: Sendable, Equatable {
    /// What a block says, which decides its colour.
    nonisolated enum Style: Sendable, Equatable {
        /// Theorems, lemmas, corollaries and other results.
        case result
        case definition
        case example
        /// Exercises, problems and solutions.
        case exercise
        /// Remarks, notes and anything else.
        case remark
        case proof
    }

    /// The whole lines the block shows on, without the last line break and without the
    /// line of its `\end` when that is hidden.
    var range: NSRange
    var style: Style
    /// How many blocks this one is inside.
    var depth: Int

    /// The block after an edit that replaced text ending at `oldEnd` with `editedRange`.
    func adjusted(editedRange: NSRange, changeInLength delta: Int) -> VisualBlock {
        var copy = self
        copy.range = range.adjusted(editedRange: editedRange, changeInLength: delta)
        return copy
    }
}

/// Finds the theorem-like blocks of a document, for the layout of the Visual editor.
nonisolated enum VisualBlockScanner {
    private static let pattern = try! NSRegularExpression(pattern: #"\\(begin|end)\s*\{([^{}\n]+)\}"#)

    /// The blocks in `string`, by where they start; a block inside another comes after it.
    static func scan(_ string: NSString, catalog: VisualCatalog) -> [VisualBlock] {
        let bodyStart = VisualScanner.bodyStart(in: string)
        let body = NSRange(location: bodyStart, length: string.length - bodyStart)
        var open: [(name: String, entry: VisualCatalog.Theorem, location: Int)] = []
        var verbatim: String?
        var blocks: [VisualBlock] = []

        for match in pattern.matches(in: string as String, range: body) {
            let isBegin = match.range(at: 1).length == 5
            let name = string.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
            if let environment = verbatim {
                if !isBegin && name == environment { verbatim = nil }
                continue
            }
            let isVerbatim = LaTeXLanguage.verbatimEnvironments.contains(name)
            let entry = catalog.theorem(for: name)
            guard isVerbatim || entry != nil, !isCommentedOut(match.range.location, in: string) else { continue }
            if isVerbatim {
                if isBegin { verbatim = name }
                continue
            }
            guard let entry else { continue }
            if isBegin {
                open.append((name, entry, match.range.location))
                continue
            }
            guard let index = open.lastIndex(where: { $0.name == name }) else { continue }
            let start = open[index]
            open.removeSubrange(index...)

            let firstLine = string.lineRange(for: NSRange(location: start.location, length: 0))
            let lastLine = string.lineRange(for: NSRange(location: match.range.location, length: 0))
            // A block on a single line has nothing to set off.
            guard lastLine.location > firstLine.location else { continue }
            var end = lineEnd(of: lastLine, in: string)
            if entry.style != .proof, isAlone(match.range, onLine: lastLine, in: string) {
                // The line of \end is hidden, together with its line break.
                end = lineEnd(of: string.lineRange(for: NSRange(location: lastLine.location - 1, length: 0)), in: string)
            }
            guard end > firstLine.location else { continue }
            blocks.append(VisualBlock(
                range: NSRange(location: firstLine.location, length: end - firstLine.location),
                style: entry.style,
                depth: open.count
            ))
        }
        return blocks.sorted {
            $0.range.location != $1.range.location ? $0.range.location < $1.range.location : $0.depth < $1.depth
        }
    }

    private static func lineEnd(of line: NSRange, in string: NSString) -> Int {
        var end = NSMaxRange(line)
        while end > line.location, string.character(at: end - 1) == Char.newline || string.character(at: end - 1) == Char.carriageReturn {
            end -= 1
        }
        return end
    }

    private static func isAlone(_ command: NSRange, onLine line: NSRange, in string: NSString) -> Bool {
        let before = NSRange(location: line.location, length: command.location - line.location)
        let after = NSRange(location: NSMaxRange(command), length: NSMaxRange(line) - NSMaxRange(command))
        return string.substring(with: before).trimmingCharacters(in: .whitespaces).isEmpty
            && string.substring(with: after).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func isCommentedOut(_ location: Int, in string: NSString) -> Bool {
        let start = string.lineRange(for: NSRange(location: location, length: 0)).location
        guard location > start else { return false }
        let prefix = string.substring(with: NSRange(location: start, length: location - start))
        return LaTeXText.stripComment(prefix) != prefix
    }
}
