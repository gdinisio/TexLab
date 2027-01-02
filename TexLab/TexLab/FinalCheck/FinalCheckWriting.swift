//
//  FinalCheckWriting.swift
//  TexLab
//
//  External TexLab specialist
//

import AppKit
import Foundation
import NaturalLanguage

// External TexLab specialist
/// The language a document is written in, as the Mac's spelling checker names it.
nonisolated struct FinalCheckLanguage: Hashable, Sendable {
    /// A word is right if any of these dictionaries has it. Empty if the Mac has none.
    var codes: [String]
    /// The language's name in the document, such as "british".
    var name: String?

    var isEnglish: Bool { codes.contains { $0.hasPrefix("en") } }
    var isOnlyBritish: Bool { codes == ["en_GB"] || codes == ["en_AU"] }

    /// TeX's names for languages. Plain `english` says nothing about which English.
    private static let dictionaries: [String: [String]] = [
        "english": ["en", "en_GB"], "british": ["en_GB"], "UKenglish": ["en_GB"], "american": ["en"], "USenglish": ["en"],
        "canadian": ["en_CA"], "australian": ["en_AU"], "newzealand": ["en_NZ"], "en-GB": ["en_GB"], "en-US": ["en"],
        "french": ["fr"], "francais": ["fr"], "frenchb": ["fr"], "acadian": ["fr"], "canadien": ["fr"],
        "german": ["de"], "ngerman": ["de"], "austrian": ["de"], "naustrian": ["de"], "nswissgerman": ["de"], "swissgerman": ["de"],
        "italian": ["it"], "spanish": ["es"], "portuguese": ["pt_PT"], "portuges": ["pt_PT"], "brazilian": ["pt_BR"], "brazil": ["pt_BR"],
        "dutch": ["nl"], "swedish": ["sv"], "danish": ["da"], "norsk": ["nb"], "norwegian": ["nb"], "nynorsk": ["nn"], "finnish": ["fi"],
        "polish": ["pl"], "russian": ["ru"], "ukrainian": ["uk"], "czech": ["cs"], "greek": ["el"], "turkish": ["tr"], "romanian": ["ro"],
        "hungarian": ["hu"], "magyar": ["hu"], "bulgarian": ["bg"], "slovene": ["sl"], "slovenian": ["sl"], "lithuanian": ["lt"], "irish": ["ga"],
        "icelandic": ["is"], "indonesian": ["id"], "hebrew": ["he"], "arabic": ["ar"], "vietnamese": ["vi"], "korean": ["ko"],
        "catalan": ["ca"], "croatian": ["hr"], "slovak": ["sk"], "latin": ["la"], "welsh": ["cy"], "basque": ["eu"], "galician": ["gl"],
        "estonian": ["et"], "latvian": ["lv"], "serbian": ["sr"], "esperanto": ["eo"],
    ]
    private static let babelPattern = try! NSRegularExpression(pattern: #"\\usepackage\s*\[([^\]]*)\]\s*\{babel\}"#)
    private static let plainBabelPattern = try! NSRegularExpression(pattern: #"\\usepackage\s*\{babel\}"#)
    private static let classPattern = try! NSRegularExpression(pattern: #"\\documentclass\s*\[([^\]]*)\]"#)
    private static let polyglossiaPattern = try! NSRegularExpression(pattern: #"\\set(?:default|main)language\s*(?:\[([^\]]*)\])?\s*\{([^{}]*)\}"#)
    private static let providePattern = try! NSRegularExpression(pattern: #"\\babelprovide\s*\[[^\]]*\bmain\b[^\]]*\]\s*\{([^{}]*)\}"#)

    /// The name of the main language babel or polyglossia sets, if any.
    static func declaredName(in preamble: String) -> String? {
        let string = preamble as NSString
        let whole = NSRange(location: 0, length: string.length)
        func first(_ pattern: NSRegularExpression, _ group: Int = 1) -> String? {
            guard let match = pattern.firstMatch(in: preamble, range: whole), match.range(at: group).location != NSNotFound else { return nil }
            return string.substring(with: match.range(at: group))
        }
        if let language = first(polyglossiaPattern, 2) {
            let options = first(polyglossiaPattern) ?? ""
            for variant in dictionaries.keys where options.contains("variant=\(variant)") || options.contains("variant = \(variant)") { return variant }
            if options.contains("variant=uk") { return "british" }
            if options.contains("variant=us") { return "american" }
            return language.trimmingCharacters(in: .whitespaces)
        }
        if let language = first(providePattern) { return language.trimmingCharacters(in: .whitespaces) }
        func language(in options: String) -> String? {
            let items = options.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let main = items.first(where: { $0.replacingOccurrences(of: " ", with: "").hasPrefix("main=") }) {
                return main.split(separator: "=").last.map { base(String($0)) }
            }
            return items.map(base).last { dictionaries[$0] != nil }
        }
        if let options = first(babelPattern) { return language(in: options) ?? first(classPattern).flatMap(language) }
        if plainBabelPattern.firstMatch(in: preamble, range: whole) != nil { return first(classPattern).flatMap(language) }
        return nil
    }

    /// A language without babel's modifiers, as in `portuguese.modern`.
    private static func base(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespaces).prefix { $0 != "." })
    }

    /// The document's language: as declared, or else as its text reads.
    static func of(preamble: String, prose: String, available: Set<String>) -> FinalCheckLanguage {
        if let name = declaredName(in: preamble) {
            return FinalCheckLanguage(codes: (dictionaries[name] ?? []).filter(available.contains), name: name)
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(prose.prefix(6000)))
        if let guess = recognizer.languageHypotheses(withMaximum: 1).first, guess.value > 0.85, guess.key != .english {
            let code = guess.key.rawValue
            let codes = available.filter { $0 == code || $0.hasPrefix(code + "_") }.sorted()
            if !codes.isEmpty { return FinalCheckLanguage(codes: codes) }
        }
        return FinalCheckLanguage(codes: ["en", "en_GB"].filter(available.contains))
    }
}

/// A word the dictionary doesn't have, with what it may have been meant to be.
nonisolated struct FinalCheckMisspelling: Hashable, Sendable {
    var word: String
    var suggestion: String?
}

/// Asks the Mac's spelling checker, which belongs to the main thread, a few words at a time
/// so that typing stays smooth.
enum FinalCheckSpelling {
    static var availableLanguages: Set<String> { Set(NSSpellChecker.shared.availableLanguages) }

    static func misspelled(_ words: [String], in language: FinalCheckLanguage) async -> [FinalCheckMisspelling] {
        guard !language.codes.isEmpty else { return [] }
        let checker = NSSpellChecker.shared
        var results: [FinalCheckMisspelling] = []
        var index = 0
        while index < words.count, !Task.isCancelled {
            let chunk = Array(words[index..<min(index + 40, words.count)])
            index += 40
            var wrong = Set(chunk)
            for code in language.codes {
                wrong.formIntersection(unknown(chunk, in: code, checker))
            }
            if language.isOnlyBritish {
                // Oxford spelling is British too: realize, generalization.
                let oxford = wrong.filter { $0.contains("iz") }
                wrong.subtract(oxford.subtracting(unknown(Array(oxford), in: "en", checker)))
            }
            for word in chunk where wrong.contains(word) {
                let range = NSRange(location: 0, length: (word as NSString).length)
                let suggestion = checker.correction(forWordRange: range, in: word, language: language.codes[0], inSpellDocumentWithTag: 0)
                    ?? checker.guesses(forWordRange: range, in: word, language: language.codes[0], inSpellDocumentWithTag: 0)?.first
                results.append(FinalCheckMisspelling(word: word, suggestion: suggestion))
            }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return results
    }

    private static func unknown(_ words: [String], in language: String, _ checker: NSSpellChecker) -> Set<String> {
        let text = words.joined(separator: "\n") as NSString
        var unknown: Set<String> = []
        var start = 0
        while start < text.length {
            let range = checker.checkSpelling(of: text as String, startingAt: start, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
            guard range.length > 0, range.location != NSNotFound, range.location >= start else { break }
            // The whole word, whichever part of it the checker stumbled over.
            unknown.insert(text.substring(with: text.lineRange(for: range)).trimmingCharacters(in: .newlines))
            start = NSMaxRange(range)
        }
        return unknown
    }
}

/// The words of a document as its final check needs them.
nonisolated enum FinalCheckWriting {
    struct Use: Sendable {
        var count = 0
        var locations: [FinalCheckFinding.Location] = []
        /// Whether it is always written with a capital, as names are.
        var isCapitalized = true
        /// Whether it has its capital in the middle of a sentence, which only names do.
        var isCapitalizedWithin = false

        var isName: Bool { isCapitalized && isCapitalizedWithin }
    }

    private static let wordPattern = try! NSRegularExpression(pattern: #"[\p{L}\p{M}]+(?:['’][\p{L}\p{M}]+)*"#)
    private static let countPattern = try! NSRegularExpression(pattern: #"[\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)*"#)
    private static let repeatPattern = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}'’\-\uFFFC\uFFFD])(\p{L}+)(?:[ \t]+|[ \t]*\r?\n[ \t]*)\1(?![\p{L}\p{N}'’\-\uFFFC])"#, options: [.caseInsensitive]
    )
    /// Doubled words that are right, or meant.
    private static let rightTwice: Set<String> = [
        "that", "had", "very", "so", "many", "long", "far", "really", "bye", "no", "yes", "blah", "ha", "more", "much",
        "nous", "vous", "der", "die", "das", "sie", "er", "si", "via", "piano", "ora", "quasi", "så", "för", "om",
    ]
    /// Short forms and terms that dictionaries miss but writers mean.
    private static let terms: Set<String> = [
        "iff", "wlog", "rhs", "lhs", "eqn", "eqns", "figs", "eqs", "etc", "resp", "cont", "arxiv", "bibtex", "url", "urls", "doi", "pdf", "gon", "gons",
        "circumradius", "circumcircle", "inradius", "incircle", "mod", "gcd", "lcm", "coprime", "codomain", "bijection", "bijective", "injective", "surjective",
        "surjection", "injection", "isomorphism", "homomorphism", "homeomorphism", "diffeomorphism", "endomorphism", "automorphism", "eigenvalue", "eigenvalues",
        "eigenvector", "eigenvectors", "subgraph", "subgroup", "subgroups", "submodule", "subsequence", "subinterval", "hyperplane", "abelian", "summand", "summands",
        "multiset", "preimage", "preimages", "cofactor", "nilpotent", "idempotent", "hyperparameter", "hyperparameters", "backpropagation", "dataset", "datasets",
        "preprint", "pointwise", "componentwise", "elementwise", "parametrise", "parametrize", "parametrised", "parametrized", "parametrisation", "parametrization",
        "parameterise", "parameterize", "semigroup", "monoid", "functor", "functors", "logarithmically", "quasi", "pseudocode", "workflow", "workflows",
    ]

    static func wordCount(of source: FinalCheckSource) -> Int {
        let body = NSRange(location: source.bodyStart, length: max((source.prose as NSString).length - source.bodyStart, 0))
        return countPattern.numberOfMatches(in: source.prose, range: body)
    }

    /// Every word worth looking up, with where it is used. Left out are words that are part
    /// of something else — `n-gon` after math, file names, acronyms, names with capitals in
    /// them — and `known` ones.
    static func words(in sources: [FinalCheckSource], known: Set<String>) -> [String: Use] {
        var uses: [String: Use] = [:]
        for source in sources {
            let prose = source.prose as NSString
            func character(_ index: Int) -> unichar { index >= 0 && index < prose.length ? prose.character(at: index) : Char.space }
            func isDigit(_ c: unichar) -> Bool { c >= 0x30 && c <= 0x39 }
            for match in wordPattern.matches(in: source.prose, range: NSRange(location: 0, length: prose.length)) {
                let raw = prose.substring(with: match.range)
                let word = raw.replacingOccurrences(of: "’", with: "'")
                guard word.count >= 3 else { continue }
                let letters = word.hasSuffix("'s") ? String(word.dropLast(2)) : word
                guard letters.count >= 3, !letters.dropFirst().contains(where: \.isUppercase) else { continue }
                let before = character(match.range.location - 1), after = character(NSMaxRange(match.range))
                let beforeHyphen = before == 0x2D ? character(match.range.location - 2) : before
                if isDigit(beforeHyphen) || beforeHyphen == FinalCheckSource.math || isDigit(after) || after == FinalCheckSource.math { continue }
                if [0x40, 0x2F, 0x5F, 0x3A].contains(before) || [0x40, 0x5F].contains(after) { continue }
                if before == 0x2E && character(match.range.location - 2) != Char.space || after == 0x2E && source.isLetter(character(NSMaxRange(match.range) + 1)) { continue }
                let lowercased = letters.lowercased()
                guard !terms.contains(lowercased), !known.contains(lowercased) else { continue }
                var use = uses[letters] ?? Use()
                use.count += 1
                if letters.first?.isUppercase != true {
                    use.isCapitalized = false
                } else if before == 0x5B || followsLowercaseWord(at: match.range.location, in: prose) {
                    use.isCapitalizedWithin = true
                }
                use.locations.append(source.location(at: match.range.location, match: raw))
                uses[letters] = use
            }
        }
        // "Kris" at the start of a sentence and "kris" are one word.
        for (word, use) in uses where word.first?.isUppercase == true {
            let lowercased = word.prefix(1).lowercased() + word.dropFirst()
            guard var other = uses[lowercased] else { continue }
            other.count += use.count
            other.locations += use.locations
            other.isCapitalized = false
            uses[lowercased] = other
            uses[word] = nil
        }
        return uses
    }

    private static let wordBeforePattern = try! NSRegularExpression(pattern: #"(?<!\p{L})\p{Ll}[\p{L}'’]*,?\s+$"#)

    private static func followsLowercaseWord(at location: Int, in prose: NSString) -> Bool {
        let start = max(0, location - 40)
        let range = NSRange(location: start, length: location - start)
        return wordBeforePattern.firstMatch(in: prose as String, range: range) != nil
    }

    static func repeatedWords(in source: FinalCheckSource) -> [(word: String, location: FinalCheckFinding.Location)] {
        let prose = source.prose as NSString
        return repeatPattern.matches(in: source.prose, range: NSRange(location: 0, length: prose.length)).compactMap { match in
            let word = prose.substring(with: match.range(at: 1))
            let second = prose.substring(with: NSRange(location: NSMaxRange(match.range) - match.range(at: 1).length, length: match.range(at: 1).length))
            guard word.count > 1 || word.lowercased() == "a", !rightTwice.contains(word.lowercased()) else { return nil }
            // "New New York", "Problem problem": a name beside a word, or a name doubled.
            guard second == word || second == word.lowercased(), word.count == 1 || word.dropFirst() == word.dropFirst().lowercased() else { return nil }
            let text = prose.substring(with: match.range)
            return (word.lowercased(), source.location(at: match.range(at: 1).location, match: text.contains("\n") ? word : text))
        }
    }
}

nonisolated private extension FinalCheckSource {
    func isLetter(_ c: unichar) -> Bool { Unicode.Scalar(c)?.properties.isAlphabetic ?? false }
}
