//
//  DocumentNumbers.swift
//  TexLab
//

import Foundation

// External TexLab specialist
/// A number the Visual editor shows, as it was printed last.
nonisolated struct VisualNumber: Sendable, Equatable {
    var text: String
    /// Something was added, removed or moved since, so it may be another one next time.
    var isStale = false
}

// External TexLab specialist
/// Compares the source as it is with the source that was typeset last, to tell which of the
/// printed numbers still hold.
nonisolated struct NumberComparison: Sendable {
    let document: PrintedDocument
    let sources: NumberSources
    /// Where each of the source's tokens was in the typeset source.
    private var earlier: [Int?] = []
    /// The first token that differs.
    private var firstChange = Int.max
    private var changedKinds: Set<String> = []
    private var changesEverything = false
    private(set) var citationsAreStale = false
    /// The token each label is in.
    private var owners: [String: Int] = [:]

    init(document: PrintedDocument, sources: NumberSources) {
        self.document = document
        self.sources = sources
        let old = document.source.tokens.map(\.signature)
        let new = sources.placed.map(\.token.signature)
        var start = 0
        while start < old.count, start < new.count, old[start] == new[start] { start += 1 }
        var end = 0
        while end < old.count - start, end < new.count - start, old[old.count - 1 - end] == new[new.count - 1 - end] { end += 1 }
        earlier = new.indices.map { $0 < start ? $0 : $0 >= new.count - end ? $0 - new.count + old.count : nil }
        if start + end < max(old.count, new.count) { firstChange = start }
        for token in document.source.tokens[start..<(old.count - end)] + sources.placed[start..<(new.count - end)].map(\.token) {
            if token.kind == .setting { changesEverything = true }
            changedKinds.insert(kind(of: token))
        }
        if document.isUncertain || document.source.definitions != sources.definitions {
            changesEverything = true
            firstChange = 0
        }
        citationsAreStale = document.isUncertain || document.source.citations != sources.citations || sources.bibliographies.contains { url in
            let date = (try? FileManager.default.attributesOfItem(atPath: url.filePath)[.modificationDate]) as? Date
            return date.map { $0 > document.source.auxDate } ?? false
        }
        for (index, placed) in sources.placed.enumerated() {
            for label in placed.token.labels { owners[label] = index }
        }
    }

    /// What is counted together.
    private func kind(of token: NumberToken) -> String {
        switch token.kind {
        case .heading: "heading \(token.level)"
        case .theorem: "theorem " + (sources.definitions.theorems[token.name]?.counter ?? token.name)
        case .equation, .subequations: "equation"
        default: token.name
        }
    }

    private func isStale(_ index: Int, number: String) -> Bool {
        guard index >= firstChange else { return false }
        if changesEverything { return true }
        let token = sources.placed[index].token
        if token.kind == .heading { return (0...token.level).contains { changedKinds.contains("heading \($0)") } }
        if changedKinds.contains(kind(of: token)) { return true }
        // 2.1 counts within something.
        guard number.contains(".") || sources.definitions.hasHiddenResets else { return false }
        return changedKinds.contains { $0.hasPrefix("heading") || $0.hasPrefix("theorem") }
    }

    /// The number of the source's token at `index`.
    func number(at index: Int) -> VisualNumber? {
        guard let old = earlier[index], let number = document.numbers[old] else { return nil }
        return VisualNumber(text: number, isStale: isStale(index, number: number))
    }

    /// The label as it was printed, and whether that may have changed; nil for one TeX
    /// hasn't seen, or that is gone.
    func label(_ key: String) -> (label: PrintedNumbers.Label, isStale: Bool)? {
        guard let label = document.printed.labels[key], sources.labels.contains(key) else { return nil }
        guard let owner = owners[key] else { return (label, firstChange < .max) }
        guard let old = earlier[owner], document.source.tokens[old].labels.contains(key) else { return (label, true) }
        return (label, isStale(owner, number: label.number))
    }

    /// Pages can change with any change to the text.
    var pagesAreStale: Bool { document.isUncertain || document.source.fingerprint != sources.fingerprint }
}

// External TexLab specialist
/// The printed numbers for a window's document: read after each typesetting and when a
/// document with an earlier one opens, and put on what the Visual editor shows.
final class DocumentNumbers {
    /// Whether the last typesetting was looked for, so nothing is drawn without its number
    /// only to be drawn again with it.
    private(set) var isReady = false
    private(set) var document: PrintedDocument?
    private var sources: NumberSources?
    private var comparison: NumberComparison?
    /// Where the numbers were read from.
    private var place: String?
    /// The text found for each reference.
    private var wordings: [String: String?] = [:]
    var loading: Task<Void, Never>?
    /// The source being typeset.
    var typesetSources: Task<NumberSources, Never>?
    /// The formulas in the commands the shown file uses, which are typeset with its own.
    var commandFormulas: [MathRegion] = []

    /// Whether the numbers from `place`, as they were at `date`, are here already.
    func holds(_ place: String, at date: Date?) -> Bool {
        isReady && self.place == place && document?.source.auxDate == date
    }

    func take(_ sources: NumberSources, document: PrintedDocument?, from place: String) {
        self.sources = sources
        if document?.source.auxDate != self.document?.source.auxDate || place != self.place { wordings = [:] }
        self.document = document
        self.place = place
        isReady = true
        comparison = document.map { NumberComparison(document: $0, sources: sources) }
    }

    /// Takes in the shown file's text as it is now.
    private func update(_ path: String, text: String) {
        guard sources?.update(path, text: text) == true, let sources else { return }
        comparison = document.map { NumberComparison(document: $0, sources: sources) }
    }

    /// The printed number of a label, unless it may have changed since.
    func currentNumber(of label: String) -> String? {
        guard let found = comparison?.label(label), !found.isStale, !found.label.number.isEmpty else { return nil }
        return found.label.number
    }

    /// The text of a file of the document, as it was read last.
    func text(of path: String) -> String? {
        sources?.files[path]?.text
    }

    private func tokens(of path: String) -> [Int: Int] {
        var found: [Int: Int] = [:]
        for (index, placed) in (sources?.placed ?? []).enumerated() where placed.path == path { found[placed.token.location] = index }
        return found
    }

    // MARK: - Putting numbers on what is shown

    /// `elements`, found in the file at `path`, with the numbers of its references, headings
    /// and theorems.
    func number(_ elements: [VisualElement], path: String, text: String) -> [VisualElement] {
        update(path, text: text)
        guard let comparison else { return elements }
        let tokens = tokens(of: path)
        return elements.map { element in
            var element = element
            if let reference = element.label?.reference {
                guard let wording = wording(of: reference, in: comparison) else { return element }
                element.label?.text = wording.text
                element.label?.number = wording
            } else if case .heading(let level) = element.role, let opening = element.hidden.first {
                guard let index = tokens[element.range.location], let number = comparison.number(at: index) else { return element }
                element.hidden.removeFirst()
                var label = VisualLabel(range: opening, text: number.text + "\u{A0}\u{A0}\u{A0}", kind: .value(scale: Double(SyntaxHighlighter.headingScale(level)), bold: true, italic: false))
                label.number = number
                element.label = label
            } else if case .block? = element.label?.kind, let index = tokens[element.range.location] {
                element.label?.number = comparison.number(at: index)
            }
            return element
        }
    }

    /// `regions`, found in the file at `path`, with the numbers of their captions and equations.
    func number(_ regions: [MathRegion], path: String, text: String) -> [MathRegion] {
        update(path, text: text)
        guard let comparison, let sources else { return regions }
        let places = tokens(of: path).sorted { $0.key < $1.key }
        guard !places.isEmpty else { return regions }
        return regions.map { region in
            guard region.isFloat || (region.isDisplay && !region.isBlock) else { return region }
            var region = region
            let inside = places.filter { NSLocationInRange($0.key, region.range) }.map(\.value)
            if region.isFloat {
                let captions = inside.filter { ["figure", "table"].contains(sources.placed[$0].token.name) && sources.placed[$0].token.kind == .caption }
                let numbers = captions.compactMap { comparison.number(at: $0) }
                guard !numbers.isEmpty, numbers.count == captions.count, numbers.allSatisfy({ Self.canTypeset($0.text) }) else { return region }
                region.captionNumbers = numbers.map(\.text)
                region.numberIsStale = numbers.contains(where: \.isStale)
            } else {
                let equations = inside.filter { sources.placed[$0].token.kind == .equation }
                let known = equations.compactMap { comparison.number(at: $0) }
                guard !known.isEmpty, known.count == equations.count else { return region }
                let texts = known.map { $0.text.hasPrefix("(") ? $0.text : "(\($0.text))" }
                // The numbers of several lines go beside them as one.
                region.equationNumber = VisualNumber(text: texts.count > 1 ? "\(texts[0])–\(texts[texts.count - 1])" : texts[0], isStale: known.contains(where: \.isStale))
            }
            return region
        }
    }

    private static func canTypeset(_ number: String) -> Bool {
        number.count < 20 && number.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || ".-()*".contains($0) }
    }

    /// What `reference` prints.
    private func wording(of reference: VisualReference, in comparison: NumberComparison) -> VisualNumber? {
        let document = comparison.document
        let key = "\(reference.command)|\(reference.notes)|\(reference.keys)"
        if reference.isCitation {
            let citations = reference.keys.compactMap { document.printed.citations[$0] }
            guard citations.count == reference.keys.count, !citations.isEmpty else { return nil }
            if wordings[key] == nil {
                wordings[key] = .some(document.style.candidates(for: reference, citations: citations).first { document.text.holds($0) })
            }
            guard let text = wordings[key] ?? nil else { return nil }
            return VisualNumber(text: text, isStale: comparison.citationsAreStale)
        }
        let labels = reference.keys.compactMap { comparison.label($0) }
        guard labels.count == reference.keys.count, !labels.isEmpty else { return nil }
        if wordings[key] == nil {
            wordings[key] = .some(document.style.candidates(for: reference, labels: labels.map(\.label)).first { $0.isSure || document.text.holds($0.text) }?.text)
        }
        guard let text = wordings[key] ?? nil else { return nil }
        let isStale = reference.command == "pageref" ? comparison.pagesAreStale : reference.command != "nameref" && labels.contains(where: \.isStale)
        return VisualNumber(text: text, isStale: isStale)
    }
}
