//
//  PrintedDocument.swift
//  TexLab
//

import Foundation
import PDFKit

// External TexLab specialist
/// A document as it was last typeset: what in its source got which number, and the text that
/// was printed, to check what is shown against.
nonisolated struct PrintedDocument: Sendable {
    let printed: PrintedNumbers
    let source: NumberSources.Record
    let style: ReferenceWording
    /// The number of each of the source's tokens.
    private(set) var numbers: [String?]
    /// The PDF's text, as `PrintedText.normalised` has it.
    let text: PrintedText
    /// Whether the source may have changed since, in a way nobody kept track of.
    let isUncertain: Bool

    private static let recordName = "TexLabNumbers.json"

    static func auxDate(_ directory: URL, jobName: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: directory.appending(path: "\(jobName).aux").filePath)[.modificationDate]) as? Date
    }

    /// Reads the last typesetting. `typeset` is the source it was made from, if it was made
    /// just now; for an older one the record kept with it says, or else the files as they
    /// are, when none of them changed since.
    static func load(directory: URL, jobName: String, typeset: NumberSources?, current: NumberSources) -> PrintedDocument? {
        guard let auxDate = auxDate(directory, jobName: jobName) else { return nil }
        let recordURL = directory.appending(path: recordName)
        var record: NumberSources.Record
        var isUncertain = false
        if let typeset {
            record = typeset.record(auxDate: auxDate)
            try? JSONEncoder().encode(record).write(to: recordURL)
        } else if let data = try? Data(contentsOf: recordURL), let saved = try? JSONDecoder().decode(NumberSources.Record.self, from: data),
                  abs(saved.auxDate.timeIntervalSince(auxDate)) < 0.01 {
            record = saved
        } else {
            record = current.record(auxDate: auxDate)
            isUncertain = current.files.keys.contains { path in
                let date = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
                return date.map { $0 > auxDate } ?? true
            }
        }
        let printed = PrintedNumbers(buildDirectory: directory, jobName: jobName)
        let text = PrintedText(PDFDocument(url: directory.appending(path: "\(jobName).pdf")))
        return PrintedDocument(printed: printed, source: record, text: text, isUncertain: isUncertain)
    }

    private init(printed: PrintedNumbers, source: NumberSources.Record, text: PrintedText, isUncertain: Bool) {
        self.printed = printed
        self.source = source
        self.text = text
        self.isUncertain = isUncertain
        style = ReferenceWording(preamble: source.preamble, printed: printed)
        numbers = Array(repeating: nil, count: source.tokens.count)
        numberHeadingsAndCaptions()
        count()
        for (index, token) in source.tokens.enumerated() {
            // What TeX says of a label is right, whatever was counted.
            if let number = token.labels.lazy.compactMap({ printed.labels[$0]?.number }).first {
                numbers[index] = number.isEmpty ? nil : number
            }
            if token.kind == .equation, let tag = token.tag { numbers[index] = tag.contains("\\") || tag.contains("$") ? nil : tag }
        }
    }

    // MARK: - Headings and captions

    private static func letters(_ title: String) -> String? {
        // A command in it can print as anything.
        title.replacingOccurrences(of: "\\ignorespaces", with: "").contains("\\") ? nil
            : String(title.replacingOccurrences(of: "ignorespaces", with: "").lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// From the table of contents and the lists of figures and tables, in order; the titles
    /// have to agree.
    private mutating func numberHeadingsAndCaptions() {
        var tokens: [String: [Int]] = [:]
        for (index, token) in source.tokens.enumerated() where token.isNumbered && (token.kind == .heading || token.kind == .caption) {
            tokens[token.name, default: []].append(index)
        }
        for (name, indices) in tokens {
            let entries = printed.entries.filter { $0.kind == name && $0.number != nil }
            func agree(_ index: Int, _ entry: PrintedNumbers.Entry) -> Bool {
                guard let title = Self.letters(source.tokens[index].title), let other = Self.letters(entry.title) else { return true }
                return title == other
            }
            if entries.count == indices.count, zip(indices, entries).allSatisfy({ agree($0, $1) }) {
                for (index, entry) in zip(indices, entries) { numbers[index] = entry.number }
                continue
            }
            // Something is numbered that wasn't found in the source, or the other way
            // round: only those whose titles say which is which, and only if one does.
            for index in indices {
                guard let title = Self.letters(source.tokens[index].title), !title.isEmpty else { continue }
                let same = entries.filter { Self.letters($0.title) == title }
                if same.count == 1, indices.filter({ Self.letters(source.tokens[$0].title) == title }).count == 1 { numbers[index] = same[0].number }
            }
        }
    }

    // MARK: - Theorems and equations

    private func counter(of token: NumberToken) -> String? {
        switch token.kind {
        case .theorem: source.definitions.theorems[token.name]?.counter
        case .equation, .subequations: "equation"
        default: nil
        }
    }

    /// TeX doesn't save the numbers of theorems and equations without a label. They are
    /// counted as it counts them, and believed only if they agree with the labels there are
    /// and with the text that was printed.
    private mutating func count() {
        var counts: [String: Int] = [:]
        var parents: [String: String] = [:]
        var headings: [String: String] = [:]
        var last: [String: String] = [:]
        var broken: Set<String> = []
        var counted: [String: [(index: Int, number: String)]] = [:]
        var inner: (parent: String, count: Int)?

        func prefix(_ counter: String) -> String {
            guard let parent = source.definitions.within[counter] else { return "" }
            if let number = NumberSource.levels[parent] == nil ? last[parent] : headings[parent] { return number + "." }
            return counter == "equation" && parent == "chapter" ? "" : "0."
        }
        func step(_ counter: String) -> String {
            let prefix = prefix(counter)
            if parents[counter] != prefix { counts[counter] = 0 }
            parents[counter] = prefix
            counts[counter, default: 0] += 1
            let number = prefix + String(counts[counter] ?? 0)
            last[counter] = number
            return number
        }

        for (index, token) in source.tokens.enumerated() {
            switch token.kind {
            case .heading:
                guard token.isNumbered else { continue }
                if numbers[index] == nil {
                    // What is counted in a heading without a known number isn't known either.
                    for (counter, parent) in source.definitions.within where parent == token.name { broken.insert(counter) }
                }
                headings[token.name] = numbers[index]
                for (name, level) in NumberSource.levels where level > token.level { headings[name] = nil }
            case .theorem:
                guard let counter = counter(of: token) else { continue }
                counted[counter, default: []].append((index, step(counter)))
            case .subequations:
                let number = step("equation")
                counted["equation", default: []].append((index, number))
                inner = (number, 0)
            case .equation:
                guard token.tag == nil else { continue }
                if token.isInSubequations, let current = inner {
                    inner?.count += 1
                    counted["equation", default: []].append((index, current.parent + VisualScanner.letters(current.count + 1, uppercase: false)))
                } else {
                    counted["equation", default: []].append((index, step("equation")))
                }
            case .setting:
                let parts = token.name.split(separator: "=").map(String.init)
                guard parts.count > 1 else { continue }
                if parts.count == 3, parts[0] == "setcounter", let value = Int(parts[2]) {
                    counts[parts[1]] = value
                    parents[parts[1]] = prefix(parts[1])
                } else {
                    broken.insert(parts[0] == "equation" ? "equation" : parts[1])
                }
            case .caption, .item:
                continue
            }
        }

        for (counter, items) in counted where !broken.contains(counter) {
            let agrees = items.allSatisfy { item in
                source.tokens[item.index].labels.allSatisfy { label in printed.labels[label].map { $0.number == item.number } ?? true }
            }
            guard agrees else { continue }
            var names: [String] = []
            for item in items {
                let token = source.tokens[item.index]
                if token.kind == .equation { names.append("(\(item.number))") }
                if token.kind == .theorem { names.append((source.definitions.theorems[token.name]?.title ?? "") + item.number) }
            }
            guard !names.contains(where: { $0.first?.isNumber == true }), text.holds(inOrder: names) else { continue }
            // One more than was counted would mean one was missed.
            if let final = items.last?.number, let count = counts[counter] {
                let next = final.trimmingCharacters(in: .lowercaseLetters).split(separator: ".").dropLast().map { $0 + "." }.joined() + String(count + 1)
                let titles = counter == "equation" ? ["("] : Set(items.compactMap { source.definitions.theorems[source.tokens[$0.index].name]?.title }).sorted()
                guard !titles.contains(where: { text.holds($0 + next + (counter == "equation" ? ")" : "")) }) else { continue }
            }
            for item in items { numbers[item.index] = item.number }
        }
    }
}

// External TexLab specialist
/// The text of a PDF, for looking things up in it: without spaces, line breaks and hyphens,
/// which depend on where the lines end.
nonisolated struct PrintedText: Sendable {
    private let bytes: Data

    init(_ document: PDFDocument?) {
        var text = ""
        if let document {
            for index in 0..<min(document.pageCount, 800) {
                autoreleasepool { text += document.page(at: index)?.string ?? "" }
            }
        }
        bytes = Self.normalised(text)
    }

    static func normalised(_ text: String) -> Data {
        let left: Set<Unicode.Scalar> = ["-", "\u{AD}", "‐", "‑", "–", "—", "~"]
        var result = String.UnicodeScalarView()
        for scalar in text.precomposedStringWithCompatibilityMapping.unicodeScalars where !scalar.properties.isWhitespace && !left.contains(scalar) {
            result.append(scalar)
        }
        return Data(String(result).utf8)
    }

    private func find(_ needle: Data, from start: Int) -> Int? {
        guard !needle.isEmpty, start < bytes.count else { return nil }
        let isLast = needle.last.map { (0x30...0x39).contains($0) } ?? false
        var start = start
        while let range = bytes.range(of: needle, in: start..<bytes.count) {
            // 1.1 isn't 1.12.
            if !isLast || range.upperBound == bytes.count || !(0x30...0x39).contains(bytes[range.upperBound]) { return range.upperBound }
            start = range.lowerBound + 1
        }
        return nil
    }

    func holds(_ text: String) -> Bool {
        find(Self.normalised(text), from: 0) != nil
    }

    func holds(inOrder texts: [String]) -> Bool {
        var start = 0
        for text in texts {
            guard let end = find(Self.normalised(text), from: start) else { return false }
            start = end
        }
        return true
    }
}
