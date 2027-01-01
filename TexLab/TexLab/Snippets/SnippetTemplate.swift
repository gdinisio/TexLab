//
//  SnippetTemplate.swift
//  TexLab
//

import Foundation

// External TexLab specialist
/// A place to fill in.
nonisolated struct SnippetBlank: Hashable, Sendable {
    /// What goes there, such as “title” or “caption”.
    var name: String
    /// What was there in the text the snippet was made from, to put back if the writer
    /// decides it isn't a blank after all.
    var example = ""
    /// Blanks with the same number are filled in together.
    var link: Int?
    /// Whether its brackets go when it's left empty.
    var isOptional = false
}

nonisolated enum SnippetPiece: Hashable, Sendable {
    case text(String)
    case blank(SnippetBlank)
}

/// The text of a snippet with its blanks. A tab stands for one level of indentation.
nonisolated struct SnippetTemplate: Hashable, Sendable {
    var pieces: [SnippetPiece] = []

    var blanks: [SnippetBlank] {
        pieces.compactMap { if case .blank(let blank) = $0 { blank } else { nil } }
    }

    var isEmpty: Bool {
        pieces.allSatisfy { if case .text(let text) = $0 { text.allSatisfy(\.isWhitespace) } else { false } }
    }

    /// The text that's always the same, without spaces: what the snippet saves typing.
    var fixedLength: Int {
        pieces.reduce(0) { total, piece in
            if case .text(let text) = piece { total + text.count { !$0.isWhitespace } } else { total }
        }
    }

    /// The snippet as text, each blank written by `blank`.
    func text(_ blank: (SnippetBlank) -> String) -> String {
        pieces.map { piece in
            switch piece {
            case .text(let text): text
            case .blank(let value): blank(value)
            }
        }.joined()
    }

    /// One line, with ▢ for the blanks, for lists.
    var summary: String {
        text { _ in "▢" }.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// What tells two snippets apart, whatever their blanks are called.
    var shape: String {
        text { _ in "▢" }.filter { !$0.isWhitespace }
    }

    // MARK: - Editing as text

    /// The snippet to edit as text: each blank is its name between ⟨ and ⟩, characters
    /// LaTeX sources don't have.
    var editableText: String {
        text { "⟨\($0.name)⟩" }
    }

    /// Reads back what `editableText` gave after the writer changed it. Blanks that are
    /// still there keep their details.
    func applying(editableText: String) -> SnippetTemplate {
        var known = blanks
        var result = SnippetTemplate()
        var rest = editableText[...]
        while let open = rest.firstIndex(of: "⟨"), let close = rest[open...].firstIndex(of: "⟩") {
            let name = rest[rest.index(after: open)..<close].trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(String(rest[..<open]))
            if let index = known.firstIndex(where: { $0.name == name }) {
                result.pieces.append(.blank(known.remove(at: index)))
            } else {
                result.pieces.append(.blank(SnippetBlank(name: name.isEmpty ? String(localized: "blank") : name)))
            }
            rest = rest[rest.index(after: close)...]
        }
        result.append(String(rest))
        return result
    }

    mutating func append(_ text: String) {
        guard !text.isEmpty else { return }
        if case .text(let last)? = pieces.last {
            pieces[pieces.count - 1] = .text(last + text)
        } else {
            pieces.append(.text(text))
        }
    }

    /// Adds a blank, as one with a blank just before it: two places to fill in with only
    /// space between them are one to the writer.
    mutating func append(_ blank: SnippetBlank) {
        if case .blank(var last)? = pieces.last {
            last.example += blank.example
            last.name = last.name == blank.name ? last.name : SnippetNames.content
            pieces[pieces.count - 1] = .blank(last)
            return
        }
        if pieces.count >= 2, case .text(let between)? = pieces.last, between.allSatisfy(\.isWhitespace),
           case .blank(var last) = pieces[pieces.count - 2] {
            last.example += between + blank.example
            last.name = last.name == blank.name ? last.name : SnippetNames.content
            pieces.removeLast()
            pieces[pieces.count - 1] = .blank(last)
            return
        }
        pieces.append(.blank(blank))
    }

    // MARK: - Indentation

    /// The template without the indentation of the place it was copied from, and with a tab
    /// for each level, so that it fits wherever it goes.
    func normalized() -> SnippetTemplate {
        // Each blank is one character meanwhile, which a line's indentation stops at.
        let values = blanks
        let marked = Self.normalized(text { _ in "\u{E001}" })
        var result = SnippetTemplate()
        var index = 0
        var text = ""
        for character in marked {
            if character == "\u{E001}", index < values.count {
                result.append(text)
                text = ""
                result.pieces.append(.blank(values[index]))
                index += 1
            } else {
                text.append(character)
            }
        }
        result.append(text)
        return result
    }

    static func normalized(_ source: String) -> String {
        var lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }
        while let first = lines.first, isBlank(first), lines.count > 1 { lines.removeFirst() }
        while let last = lines.last, isBlank(last), lines.count > 1 { lines.removeLast() }
        func columns(_ line: String) -> Int {
            line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        }
        // The first line may have been selected from its first letter on, so its own
        // indentation says nothing.
        let others = lines.dropFirst().filter { !isBlank($0) }.map(columns)
        let first = columns(lines[0])
        var base = others.min() ?? first
        if let last = lines.dropFirst().last(where: { !isBlank($0) }), last.contains("\\end{") {
            base = min(base, columns(last))
        }
        let levels = Set(([first] + others).map { max($0 - base, 0) }.filter { $0 > 0 })
        let unit = max(levels.min() ?? 2, 1)
        return lines.enumerated().map { index, line in
            if isBlank(line) { return "" }
            var content = line.drop { $0 == " " || $0 == "\t" }
            while content.last == " " || content.last == "\t" { content.removeLast() }
            guard index > 0 else { return String(content) }
            let depth = max(columns(line) - base, 0)
            return String(repeating: "\t", count: depth / unit) + String(repeating: " ", count: depth % unit) + content
        }.joined(separator: "\n")
    }
}

extension SnippetPiece: Codable {
    private nonisolated enum Key: String, CodingKey {
        case text, blank, example, link, optional
    }

    nonisolated init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        if let name = try values.decodeIfPresent(String.self, forKey: .blank) {
            self = .blank(SnippetBlank(
                name: name,
                example: (try? values.decodeIfPresent(String.self, forKey: .example)) ?? "",
                link: try? values.decodeIfPresent(Int.self, forKey: .link),
                isOptional: (try? values.decodeIfPresent(Bool.self, forKey: .optional)) ?? false
            ))
        } else {
            self = .text(try values.decode(String.self, forKey: .text))
        }
    }

    nonisolated func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        switch self {
        case .text(let text):
            try values.encode(text, forKey: .text)
        case .blank(let blank):
            try values.encode(blank.name, forKey: .blank)
            if !blank.example.isEmpty { try values.encode(blank.example, forKey: .example) }
            try values.encodeIfPresent(blank.link, forKey: .link)
            if blank.isOptional { try values.encode(true, forKey: .optional) }
        }
    }
}

/// A snippet of the writer's own, or one TexLab made from what the project defines.
nonisolated struct PersonalSnippet: Identifiable, Hashable, Sendable, Codable {
    var id = UUID()
    var name: String
    /// What is typed for it, after a backslash or at the start of a line.
    var trigger: String
    var template: SnippetTemplate
    /// How many times the document has it, when TexLab found it there.
    var count: Int?

    private enum CodingKeys: String, CodingKey {
        case id, name, trigger, content
    }

    init(id: UUID = UUID(), name: String, trigger: String, template: SnippetTemplate, count: Int? = nil) {
        self.id = id
        self.name = name
        self.trigger = trigger
        self.template = template
        self.count = count
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? values.decode(UUID.self, forKey: .id)) ?? UUID()
        template = SnippetTemplate(pieces: try values.decode([SnippetPiece].self, forKey: .content))
        trigger = (try? values.decode(String.self, forKey: .trigger)) ?? ""
        name = (try? values.decode(String.self, forKey: .name)) ?? template.summary
        guard !template.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .content, in: values, debugDescription: "An empty snippet")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(trigger, forKey: .trigger)
        try values.encode(template.pieces, forKey: .content)
    }
}
