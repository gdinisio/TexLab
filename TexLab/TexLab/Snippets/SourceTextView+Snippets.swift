//
//  SourceTextView+Snippets.swift
//  TexLab
//

import AppKit
import Foundation

// External TexLab specialist
/// The blanks of the snippet being filled in, beyond the places Tab moves to: which are
/// filled in together, and whose brackets go if they're left empty.
final class SnippetFilling {
    struct Blank {
        var range: NSRange
        var link: Int?
        var isOptional: Bool
    }

    var blanks: [Blank] = []
    /// The writer's own snippets, whose triggers work at the start of a line too.
    var snippets: (() -> [PersonalSnippet])?

    /// Keeps the blanks in step with an edit, and forgets one the edit only partly covers.
    func textWillChange(editedRange: NSRange, changeInLength delta: Int) {
        guard !blanks.isEmpty else { return }
        let start = editedRange.location
        let oldEnd = NSMaxRange(editedRange) - delta
        blanks = blanks.compactMap { blank in
            var blank = blank
            if start >= blank.range.location, oldEnd <= NSMaxRange(blank.range) {
                blank.range.length += delta
            } else if oldEnd <= blank.range.location {
                blank.range.location += delta
            } else if start < NSMaxRange(blank.range) {
                return nil
            }
            return blank
        }
    }
}

extension SourceTextView {
    /// Inserts a snippet in place of `range`, or of the selection, which goes into its
    /// main blank. Tab then moves through the blanks.
    func insert(_ template: SnippetTemplate, named name: String, replacing range: NSRange? = nil) {
        guard let text = textStorage?.mutableString else { return }
        let replaced = range ?? selectedRange()
        guard NSMaxRange(replaced) <= text.length else { return }
        let selected = range == nil ? text.substring(with: replaced) : ""
        let lineStart = text.lineRange(for: NSRange(location: replaced.location, length: 0)).location
        let indent = Self.leadingWhitespace(of: text.substring(with: NSRange(location: lineStart, length: replaced.location - lineStart)))

        let blanks = template.blanks
        let main = selected.isEmpty ? nil : blanks.firstIndex { $0.name == SnippetNames.content } ?? blanks.indices.first
        var inserted = ""
        var length = 0
        var stops: [Int] = []
        var filling: [SnippetFilling.Blank] = []
        var seenLinks: Set<Int> = []
        var caret: Int?
        var index = 0
        func add(_ string: String) {
            inserted += string
            length += (string as NSString).length
        }
        for piece in template.pieces {
            switch piece {
            case .text(let fixed):
                add(fixed.replacingOccurrences(of: "\t", with: configuration.indentUnit).replacingOccurrences(of: "\n", with: "\n" + indent))
            case .blank(let blank):
                let isFilled = index == main || (main != nil && blank.link != nil && blanks[main!].link == blank.link)
                let start = replaced.location + length
                if isFilled { add(selected) }
                filling.append(.init(range: NSRange(location: start, length: replaced.location + length - start), link: blank.link, isOptional: blank.isOptional))
                // The others of a group are filled in with the first.
                if blank.link.map({ seenLinks.insert($0).inserted }) ?? true {
                    stops.append(replaced.location + length)
                    if caret == nil, !isFilled { caret = replaced.location + length }
                }
                index += 1
            }
        }
        // A snippet without blanks takes the place of the selection, as typing does.
        let end = replaced.location + length
        endPlaceholders()
        guard replaceCharacters(in: replaced, with: inserted, selecting: NSRange(location: caret ?? end, length: 0), actionName: String(localized: "Insert \(name)")) else { return }
        scrollRangeToVisible(selectedRange())
        guard !stops.isEmpty else { return }
        beginPlaceholders(stops + [end], in: NSRange(location: replaced.location, length: length))
        snippetFilling.blanks = placeholderSpan == nil ? [] : filling
    }

    /// Before Tab leaves a blank: what was typed in it goes in the others of its group, and
    /// an optional title that was left empty goes, with its brackets.
    func finishSnippetBlank(movingForward: Bool) {
        guard placeholderSpan != nil, !hasMarkedText(), let text = textStorage?.mutableString else { return snippetFilling.blanks.removeAll() }
        var caret = selectedRange()
        guard let current = snippetFilling.blanks.firstIndex(where: {
            caret.location >= $0.range.location && NSMaxRange(caret) <= NSMaxRange($0.range)
        }) else { return }
        let blank = snippetFilling.blanks[current]
        guard NSMaxRange(blank.range) <= text.length else { return }
        if let link = blank.link, blank.range.length > 0 {
            let typed = text.substring(with: blank.range)
            for index in snippetFilling.blanks.indices.reversed() where index != current && index < snippetFilling.blanks.count && snippetFilling.blanks[index].link == link {
                let range = snippetFilling.blanks[index].range
                guard NSMaxRange(range) <= text.length, text.substring(with: range) != typed else { continue }
                if range.location < caret.location { caret.location += (typed as NSString).length - range.length }
                guard replaceCharacters(in: range, with: typed, selecting: caret, actionName: String(localized: "Fill In Blank")) else { return }
            }
        } else if movingForward, blank.isOptional, blank.range.length == 0, blank.range.location > 0, blank.range.location < text.length,
                  text.character(at: blank.range.location - 1) == Char.openBracket, text.character(at: blank.range.location) == Char.closeBracket {
            snippetFilling.blanks.remove(at: current)
            let start = blank.range.location - 1
            replaceCharacters(in: NSRange(location: start, length: 2), with: "", selecting: NSRange(location: start, length: 0), actionName: String(localized: "Leave Out Title"))
        }
    }

    // MARK: - Completion

    /// What is being completed: a command, an argument, or a snippet whose trigger is the
    /// only thing on its line so far. In the middle of a sentence a word is just a word.
    func completionQuery(at location: Int) -> CompletionQuery? {
        guard let text = textStorage?.mutableString else { return nil }
        if let query = CompletionEngine.query(at: location, in: text) { return query }
        guard location <= text.length, let snippets = snippetFilling.snippets else { return nil }
        var start = location
        while start > 0, location - start < 24, Char.isCommandLetter(text.character(at: start - 1)) { start -= 1 }
        guard start < location, location == text.length || !Char.isCommandLetter(text.character(at: location)) else { return nil }
        var before = start
        while before > 0, text.character(at: before - 1) == Char.space || text.character(at: before - 1) == Char.tab { before -= 1 }
        guard before == 0 || text.character(at: before - 1) == Char.newline else { return nil }
        let range = NSRange(location: start, length: location - start)
        let word = text.substring(with: range)
        guard snippets().contains(where: { $0.trigger == word }) else { return nil }
        return CompletionQuery(mode: .snippet, range: range, partial: word)
    }
}

extension CompletionItem {
    /// A snippet in the completion list: what to type, its name, and how it looks.
    nonisolated init(_ snippet: PersonalSnippet) {
        self.init(
            kind: .snippet,
            insertion: snippet.id.uuidString,
            title: "\\" + snippet.trigger,
            detail: snippet.name,
            systemImage: "text.badge.plus"
        )
        self.snippet = snippet
    }
}
