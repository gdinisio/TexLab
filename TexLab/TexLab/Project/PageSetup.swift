//
//  PageSetup.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

/// What a preamble says about one setting.
nonisolated enum SetupReading<Value: Hashable & Sendable>: Hashable, Sendable {
    /// Nothing sets it, so LaTeX's own choice applies.
    case usual
    case set(Value)
    /// Something TexLab doesn't take apart sets it: what, and where.
    case unclear(String, NSRange)

    var value: Value? {
        if case .set(let value) = self { value } else { nil }
    }

    var isUnclear: Bool {
        if case .unclear = self { true } else { false }
    }
}

nonisolated enum PageSide: String, CaseIterable, Sendable, Hashable {
    case top, bottom, left, right
}

nonisolated enum LineSpacing: Hashable, Sendable {
    case single, oneAndAHalf, double
    case factor(String)
}

nonisolated enum ParagraphStyle: Hashable, Sendable {
    case indent, space
}

/// What is above and below the text.
nonisolated enum RunningStyle: String, CaseIterable, Hashable, Sendable {
    case plain, empty, headings, fancy
}

nonisolated enum RunningPlace: String, CaseIterable, Hashable, Sendable {
    case headerLeft, headerCentre, headerRight, footerLeft, footerCentre, footerRight

    var isHeader: Bool { rawValue.hasPrefix("header") }
    var letter: String { rawValue.hasSuffix("Left") ? "L" : rawValue.hasSuffix("Centre") ? "C" : "R" }
    /// fancyhdr's older command for just this place.
    var oldCommand: String { letter.lowercased() + (isHeader ? "head" : "foot") }
}

nonisolated enum LinkStyle: String, CaseIterable, Hashable, Sendable {
    /// Coloured words, boxes around them, or nothing to see.
    case coloured, boxed, hidden
}

/// A font for the whole document, by the packages that set it.
nonisolated struct DocumentFont: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var packages: [String]
    /// A Mac font that looks like it, for the drawing of the page.
    var preview: String

    static let all: [DocumentFont] = [
        DocumentFont(id: "cm", title: String(localized: "Computer Modern (LaTeX’s own)"), packages: [], preview: "Times New Roman"),
        DocumentFont(id: "lm", title: String(localized: "Latin Modern"), packages: ["lmodern"], preview: "Times New Roman"),
        DocumentFont(id: "times", title: String(localized: "Times"), packages: ["newtxtext", "newtxmath"], preview: "Times New Roman"),
        DocumentFont(id: "palatino", title: String(localized: "Palatino"), packages: ["mathpazo"], preview: "Palatino"),
        DocumentFont(id: "libertinus", title: String(localized: "Libertinus"), packages: ["libertinus"], preview: "Baskerville"),
        DocumentFont(id: "utopia", title: String(localized: "Utopia"), packages: ["fourier"], preview: "Charter"),
        DocumentFont(id: "bright", title: String(localized: "Computer Modern Bright (no serifs)"), packages: ["cmbright"], preview: "Helvetica Neue"),
    ]

    /// Packages that change the document's font, known or not by name above.
    static let packages: Set<String> = Set(all.flatMap(\.packages)).union([
        "mathptmx", "mathpazo", "times", "palatino", "helvet", "courier", "charter", "XCharter", "utopia", "newcent", "bookman", "tgtermes", "tgpagella",
        "tgheros", "tgadventor", "tgbonum", "tgschola", "libertine", "libertinust1math", "stix", "stix2", "kpfonts", "ebgaramond", "garamondx", "txfonts",
        "pxfonts", "sourceserifpro", "sourcesanspro", "merriweather", "fbb", "baskervillef", "baskervaldx", "cochineal", "noto", "roboto", "FiraSans", "opensans",
        "concmath", "beton", "euler", "eulervm", "arev", "iwona", "kurier", "gfsdidot", "cfr-lm", "mlmodern", "antpolt",
    ])
}

/// A language babel knows, by its name there.
nonisolated struct SetupLanguage: Identifiable, Hashable, Sendable {
    var id: String
    var title: String

    static let all: [SetupLanguage] = [
        ("british", "English (UK)"), ("american", "English (US)"), ("australian", "English (Australia)"), ("canadian", "English (Canada)"),
        ("catalan", "Catalan"), ("czech", "Czech"), ("danish", "Danish"), ("dutch", "Dutch"), ("finnish", "Finnish"), ("french", "French"),
        ("ngerman", "German"), ("greek", "Greek"), ("hungarian", "Hungarian"), ("irish", "Irish"), ("italian", "Italian"), ("latin", "Latin"),
        ("norsk", "Norwegian"), ("polish", "Polish"), ("portuguese", "Portuguese"), ("brazilian", "Portuguese (Brazil)"), ("romanian", "Romanian"),
        ("scottish", "Scottish Gaelic"), ("spanish", "Spanish"), ("swedish", "Swedish"), ("turkish", "Turkish"), ("welsh", "Welsh"),
    ].map { SetupLanguage(id: $0.0, title: $0.1) }

    /// Other names babel has for languages, shown only when they're used.
    static let names: Set<String> = Set(all.map(\.id)).union([
        "english", "UKenglish", "USenglish", "german", "austrian", "naustrian", "swissgerman", "nswissgerman", "francais", "acadian", "portuges", "brazil", "nynorsk",
        "croatian", "slovak", "slovene", "russian", "ukrainian", "bulgarian", "serbian", "estonian", "latvian", "lithuanian", "icelandic", "basque", "galician",
        "esperanto", "hebrew", "arabic", "vietnamese", "indonesian", "newzealand", "polutonikogreek", "japanese",
    ])

    static func title(of id: String) -> String {
        all.first { $0.id == id }?.title ?? id.prefix(1).uppercased() + id.dropFirst()
    }
}

/// How a document's pages look, read from its preamble. Each setting says whether it is
/// set, left to LaTeX, or set by something that can't be read, which is never guessed.
nonisolated struct PageSetup: Sendable, Equatable {
    var documentClass = ""
    var paper: SetupReading<String> = .usual
    var isLandscape = false
    /// What sets each margin, as written.
    var margins: [PageSide: SetupReading<String>] = [:]
    var textSize: SetupReading<String> = .usual
    var isTwoSided: SetupReading<Bool> = .usual
    var spacing: SetupReading<LineSpacing> = .usual
    var paragraphs: SetupReading<ParagraphStyle> = .usual
    var running: SetupReading<RunningStyle> = .usual
    /// The header and footer, when they're the document's own. `.usual` is fancyhdr's.
    var runningText: [RunningPlace: SetupReading<String>] = [:]
    var language: SetupReading<String> = .usual
    var font: SetupReading<String> = .usual
    /// The `\setmainfont` of XeLaTeX and LuaLaTeX documents.
    var systemFont: SetupReading<String> = .usual
    var usesSystemFonts = false
    /// `.usual` when no package makes links.
    var links: SetupReading<LinkStyle> = .usual
    var linkColour: SetupReading<String> = .usual
    /// Files the preamble reads, which may set things too.
    var otherFiles: [String] = []
    var hasGeometry = false

    var isSlides: Bool { documentClass == "beamer" }
    var isStandard: Bool { Self.standardClasses.contains(documentClass) }
    var hasChapters: Bool { Self.chapterClasses.contains(documentClass) }
    var hasSections: Bool { !["letter", "minimal"].contains(documentClass) }
    /// Whether left and right pages differ, as books' do unless told otherwise.
    var facesPages: Bool { isTwoSided.value ?? ["book", "extbook", "scrbook", "memoir", "amsbook"].contains(documentClass) }

    static let standardClasses: Set<String> = ["article", "report", "book", "letter", "extarticle", "extreport", "extbook", "proc"]
    static let komaClasses: Set<String> = ["scrartcl", "scrreprt", "scrbook"]
    static let chapterClasses: Set<String> = ["report", "book", "extreport", "extbook", "scrreprt", "scrbook", "memoir", "amsbook"]

    struct Paper: Identifiable, Hashable, Sendable {
        var id: String
        var title: String
        /// In millimetres.
        var width: Double
        var height: Double
    }

    static let papers: [Paper] = [
        Paper(id: "a4paper", title: "A4", width: 210, height: 297),
        Paper(id: "letterpaper", title: String(localized: "US Letter"), width: 215.9, height: 279.4),
        Paper(id: "a5paper", title: "A5", width: 148, height: 210),
        Paper(id: "a3paper", title: "A3", width: 297, height: 420),
        Paper(id: "b5paper", title: "B5", width: 176, height: 250),
        Paper(id: "legalpaper", title: String(localized: "US Legal"), width: 215.9, height: 355.6),
        Paper(id: "executivepaper", title: String(localized: "US Executive"), width: 184.1, height: 266.7),
    ]
    static let paperNames = Set(papers.map(\.id))
    private static let otherPapers: Set<String> = ["a0paper", "a1paper", "a2paper", "a6paper", "b0paper", "b1paper", "b2paper", "b3paper", "b4paper", "b6paper", "screen"]

    /// The sizes the document's class has.
    var textSizes: [String] {
        switch documentClass {
        case "extarticle", "extreport", "extbook", "beamer": ["8pt", "9pt", "10pt", "11pt", "12pt", "14pt", "17pt", "20pt"]
        default: ["10pt", "11pt", "12pt"]
        }
    }

    // MARK: - Reading

    /// A list an option can be in.
    struct Layer { var statement: Int; var slot: Int }

    /// The lists of a package's options, in the order they count: where it's loaded, then
    /// the command that sets more.
    static func layers(of package: String, command: String?, in preamble: Preamble) -> [Layer] {
        preamble.statements.indices.filter { index in
            let statement = preamble.statements[index]
            guard !statement.isConditional, statement.isComplete else { return false }
            return statement.command == command || preamble.packages(ofStatement: index).contains { $0.key == package }
        }
        .map { Layer(statement: $0, slot: 0) }
    }

    static func options(_ layer: Layer, in preamble: Preamble) -> [PreambleOption] {
        preamble.options(in: preamble.statements[layer.statement].argument(layer.slot)) ?? []
    }

    private static let conditional = String(localized: "Depends on a condition (\\if … \\fi)")
    private static let unreadable = String(localized: "Written in a way TexLab can’t take apart")

    /// Something about `package` that can't be followed: a condition, options passed from
    /// elsewhere, or a list that can't be taken apart.
    static func obstacle(package: String, command: String? = nil, in preamble: Preamble) -> (String, NSRange)? {
        for (index, statement) in preamble.statements.enumerated() {
            let isLoading = preamble.packages(ofStatement: index).contains { $0.key == package }
            if statement.command == "PassOptionsToPackage", preamble.value(statement.argument(1)) == package {
                return (String(localized: "Passed on with \\PassOptionsToPackage"), statement.range)
            }
            guard isLoading || statement.command == command else { continue }
            if statement.isConditional { return (conditional, statement.range) }
            if !statement.isComplete || preamble.options(in: statement.argument(0)) == nil { return (unreadable, statement.range) }
        }
        return nil
    }

    static func packageOptions(_ package: String, in preamble: Preamble) -> [PreambleOption] {
        guard let index = preamble.statement(loading: package) else { return [] }
        return preamble.options(in: preamble.statements[index].argument(0)) ?? []
    }

    init(_ preamble: Preamble) {
        documentClass = preamble.documentClass
        let classOptions = preamble.documentClassIndex.flatMap { preamble.options(in: preamble.statements[$0].argument(0)) }
        let classRange = preamble.documentClassIndex.map { preamble.statements[$0].range } ?? NSRange(location: 0, length: 0)
        otherFiles = preamble.indices(of: "input", "include").compactMap { preamble.value(preamble.statements[$0].argument(0)) }
        let names = Set(preamble.packageNames)
        hasGeometry = names.contains("geometry")

        if classOptions == nil {
            paper = .unclear(Self.unreadable, classRange)
            textSize = .unclear(Self.unreadable, classRange)
            isTwoSided = .unclear(Self.unreadable, classRange)
        }
        readPage(preamble, classOptions: classOptions ?? [], classRange: classRange, names: names)
        readText(preamble, classOptions: classOptions ?? [], classRange: classRange)
        readRunning(preamble)
        readLanguage(preamble, classOptions: classOptions ?? [])
        readFont(preamble, names: names)
        readLinks(preamble)
    }

    /// Options of geometry that set the page without naming margins.
    private static let otherGeometry: Set<String> = [
        "textwidth", "textheight", "width", "height", "totalwidth", "totalheight", "total", "body", "text", "scale", "hscale", "vscale", "lines",
        "hdivide", "vdivide", "divide", "hmarginratio", "vmarginratio", "marginratio", "ratio", "hratio", "vratio", "centering", "hcentering", "vcentering",
        "layout", "layoutsize", "layoutwidth", "layoutheight", "pass",
    ]
    static let marginKeys: [PageSide: Set<String>] = [
        .top: ["top", "tmargin"], .bottom: ["bottom", "bmargin"], .left: ["left", "lmargin", "inner", "innermargin"], .right: ["right", "rmargin", "outer", "outermargin"],
    ]
    static let groupMarginKeys: Set<String> = ["margin", "hmargin", "vmargin"]
    static let allMarginKeys = marginKeys.values.reduce(into: groupMarginKeys) { $0.formUnion($1) }

    private mutating func setAllMargins(_ reading: SetupReading<String>) {
        for side in PageSide.allCases { margins[side] = reading }
    }

    private mutating func readPage(_ preamble: Preamble, classOptions: [PreambleOption], classRange: NSRange, names: Set<String>) {
        for option in classOptions {
            if Self.paperNames.contains(option.key) { paper = .set(option.key) }
            if option.key == "paper", let value = option.plainValue {
                let name = value.hasSuffix("paper") ? value : value + "paper"
                paper = Self.paperNames.contains(name) ? .set(name) : .unclear("paper=\(value)", classRange)
            }
            if Self.otherPapers.contains(option.key) { paper = .unclear(option.key, classRange) }
            if option.key == "landscape" { isLandscape = true }
        }
        if let (reason, range) = Self.obstacle(package: "geometry", command: "geometry", in: preamble) {
            paper = .unclear(reason, range)
            setAllMargins(.unclear(reason, range))
            return
        }
        for layer in Self.layers(of: "geometry", command: "geometry", in: preamble) {
            let range = preamble.statements[layer.statement].range
            for option in Self.options(layer, in: preamble) {
                let value = option.plainValue ?? ""
                switch option.key {
                case let key where Self.paperNames.contains(key):
                    paper = .set(key)
                case "paper", "papername":
                    paper = Self.paperNames.contains(value) ? .set(value) : .unclear("paper=\(value)", range)
                case let key where Self.otherPapers.contains(key):
                    paper = .unclear(key, range)
                case "papersize", "paperwidth", "paperheight":
                    paper = .unclear(String(localized: "A size of its own (\(option.key)=\(value))"), range)
                case "landscape": isLandscape = value != "false"
                case "portrait": isLandscape = value == "false"
                case "twoside": isTwoSided = .set(value != "false")
                case "margin", "hmargin", "vmargin":
                    let parts = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    let first = parts.first ?? "", last = parts.last ?? ""
                    if option.key != "vmargin" {
                        margins[.left] = .set(first)
                        margins[.right] = .set(option.key == "margin" ? first : last)
                    }
                    if option.key != "hmargin" {
                        margins[.top] = .set(option.key == "margin" ? last : first)
                        margins[.bottom] = .set(last)
                    }
                case let key where Self.otherGeometry.contains(key) && value != "false":
                    setAllMargins(key == "pass" ? .usual : .unclear(String(localized: "Set with geometry’s “\(key)”"), range))
                default:
                    for (side, keys) in Self.marginKeys where keys.contains(option.key) && margins[side]?.isUnclear != true { margins[side] = .set(value) }
                }
            }
        }
        // Lengths set by hand, or packages that set the margins themselves.
        let byHand: Set<String> = ["textwidth", "textheight", "oddsidemargin", "evensidemargin", "topmargin", "hoffset", "voffset"]
        for statement in preamble.statements {
            let length = Self.length(setBy: statement, in: preamble)
            if let length, byHand.contains(length) {
                setAllMargins(.unclear(String(localized: "Set by hand with \\\(length)"), statement.range))
            }
        }
        for package in ["fullpage", "a4wide", "vmargin", "anysize", "typearea", "savetrees"] where names.contains(package) {
            if let index = preamble.statement(loading: package) {
                setAllMargins(.unclear(String(localized: "Set by the package “\(package)”"), preamble.statements[index].range))
            }
        }
    }

    /// The length `\setlength`, `\addtolength` or a plain assignment sets.
    static func length(setBy statement: PreambleStatement, in preamble: Preamble) -> String? {
        if ["setlength", "addtolength"].contains(statement.command) {
            return preamble.value(statement.argument(0))?.replacingOccurrences(of: "\\", with: "")
        }
        return Preamble.lengths.contains(statement.command) ? statement.command : nil
    }

    private mutating func readText(_ preamble: Preamble, classOptions: [PreambleOption], classRange: NSRange) {
        for option in classOptions {
            switch option.key {
            case let key where key.wholeMatch(of: #/\d+pt/#) != nil: textSize = .set(key)
            case "fontsize":
                let value = option.plainValue ?? ""
                textSize = value.wholeMatch(of: #/\d+pt/#) != nil ? .set(value) : .unclear("fontsize=\(value)", classRange)
            case "oneside": isTwoSided = .set(false)
            case "twoside":
                switch option.plainValue {
                case nil, "true", "yes", "on": isTwoSided = .set(true)
                case "false", "no", "off": isTwoSided = .set(false)
                case let value?: isTwoSided = .unclear("twoside=\(value)", classRange)
                }
            case "parskip" where !["false", "never"].contains(option.plainValue ?? ""): paragraphs = .set(.space)
            default: break
            }
        }

        for option in Self.packageOptions("setspace", in: preamble) {
            if option.key == "onehalfspacing" { spacing = .set(.oneAndAHalf) }
            if option.key == "doublespacing" { spacing = .set(.double) }
        }
        if let index = preamble.statement(loading: "parskip") {
            paragraphs = preamble.statements[index].isConditional ? .unclear(Self.conditional, preamble.statements[index].range) : .set(.space)
        }
        var indent: Bool?
        var skip: Bool?
        var lengthRange: NSRange?
        for statement in preamble.statements {
            var found: LineSpacing?
            switch statement.command {
            case "onehalfspacing": found = .oneAndAHalf
            case "doublespacing": found = .double
            case "singlespacing": found = .single
            case "setstretch", "linespread": found = .factor(preamble.value(statement.argument(0)) ?? "")
            case "renewcommand" where preamble.value(statement.argument(0)) == "\\baselinestretch":
                found = .factor(preamble.value(statement.argument(3)) ?? "")
            default: break
            }
            if let found {
                if statement.isConditional {
                    spacing = .unclear(Self.conditional, statement.range)
                } else if case .factor(let number) = found, Double(number) == nil {
                    spacing = .unclear(number, statement.range)
                } else {
                    spacing = .set(found)
                }
            }
            if let length = Self.length(setBy: statement, in: preamble), ["parindent", "parskip"].contains(length) {
                let value = preamble.value(statement.arguments.last ?? nil) ?? ""
                let hasAmount = value.hasPrefix("\\") || value.prefix { !$0.isLetter && $0 != "\\" }.contains { "123456789".contains($0) }
                if length == "parindent" { indent = hasAmount } else { skip = hasAmount }
                lengthRange = statement.range
            }
        }
        if let lengthRange {
            switch (indent, skip) {
            case (false, true): paragraphs = .set(.space)
            case (true, false), (true, nil), (nil, false): if paragraphs == .usual { paragraphs = .set(.indent) }
            default: paragraphs = .unclear(String(localized: "Set by hand with \\parindent and \\parskip"), lengthRange)
            }
        }
    }

    private mutating func readRunning(_ preamble: Preamble) {
        let varies = String(localized: "Different on left and right pages")
        for statement in preamble.statements {
            let isConditional = statement.isConditional
            switch statement.command {
            case "pagenumbering" where preamble.value(statement.argument(0)) == "gobble":
                running = isConditional ? .unclear(Self.conditional, statement.range) : .unclear(String(localized: "Numbers turned off with \\pagenumbering{gobble}"), statement.range)
            case "pagestyle":
                let name = preamble.value(statement.argument(0)) ?? ""
                if isConditional {
                    running = .unclear(Self.conditional, statement.range)
                } else if let style = RunningStyle(rawValue: name) {
                    running = .set(style)
                } else {
                    running = .unclear(String(localized: "A style called “\(name)”"), statement.range)
                }
            case "lhead", "chead", "rhead", "lfoot", "cfoot", "rfoot":
                guard let place = RunningPlace.allCases.first(where: { $0.oldCommand == statement.command }) else { continue }
                let value = preamble.value(statement.argument(1)) ?? ""
                runningText[place] = isConditional ? .unclear(Self.conditional, statement.range) : statement.argument(0) != nil ? .unclear(varies, statement.range) : .set(value)
            case "fancyhf", "fancyhead", "fancyfoot":
                let value = preamble.value(statement.argument(1)) ?? ""
                for place in RunningPlace.allCases {
                    for part in Self.parts(of: statement, in: preamble) where Self.part(part, of: statement.command, covers: place) {
                        let differs = part.contains("E") != part.contains("O")
                        runningText[place] = isConditional ? .unclear(Self.conditional, statement.range) : differs ? .unclear(varies, statement.range) : .set(value)
                    }
                }
            default: break
            }
        }
    }

    /// The places a `\fancyhead[L,RO]` names, or one empty part for all of them.
    static func parts(of statement: PreambleStatement, in preamble: Preamble) -> [String] {
        let names = (preamble.value(statement.argument(0)) ?? "").uppercased().split(separator: ",").map(String.init)
        return names.isEmpty ? [""] : names
    }

    static func part(_ part: String, of command: String, covers place: RunningPlace) -> Bool {
        if command == "fancyhead" || part.contains("H"), !place.isHeader { return false }
        if command == "fancyfoot" || part.contains("F"), place.isHeader { return false }
        let sides = part.filter { "LCR".contains($0) }
        return sides.isEmpty || sides.contains(place.letter)
    }

    private mutating func readLanguage(_ preamble: Preamble, classOptions: [PreambleOption]) {
        if let index = preamble.indices(of: "setdefaultlanguage", "setmainlanguage").last {
            language = .unclear(String(localized: "\(SetupLanguage.title(of: preamble.value(preamble.statements[index].argument(1)) ?? "")), set with polyglossia"), preamble.statements[index].range)
            return
        }
        guard let index = preamble.statement(loading: "babel") else { return }
        if let (reason, range) = Self.obstacle(package: "babel", in: preamble) {
            language = .unclear(reason, range)
            return
        }
        let options = Self.packageOptions("babel", in: preamble)
        if let main = options.last(where: { $0.key == "main" })?.plainValue {
            language = .set(main)
        } else if let last = options.last(where: { SetupLanguage.names.contains($0.key) }) ?? classOptions.last(where: { SetupLanguage.names.contains($0.key) }) {
            language = .set(last.key)
        } else {
            language = .unclear(String(localized: "Chosen with options TexLab doesn’t know"), preamble.statements[index].range)
        }
    }

    private mutating func readFont(_ preamble: Preamble, names: Set<String>) {
        usesSystemFonts = names.contains("fontspec") || names.contains("unicode-math")
        if let index = preamble.indices(of: "setmainfont").last {
            let statement = preamble.statements[index]
            systemFont = statement.isConditional ? .unclear(Self.conditional, statement.range) : .set(preamble.value(statement.argument(1)) ?? "")
        }
        let used = preamble.packageNames.filter(DocumentFont.packages.contains)
        guard let first = used.first, let index = preamble.statement(loading: first) else { return }
        let draft = PreambleDraft(preamble)
        if let match = DocumentFont.all.first(where: { Set($0.packages) == Set(used) }), !used.contains(where: draft.isEntangled) {
            font = .set(match.id)
        } else {
            font = .unclear(String(localized: "Set by \(used.formatted(.list(type: .and)))"), preamble.statements[index].range)
        }
    }

    static let linkColourKeys: Set<String> = ["linkcolor", "urlcolor", "citecolor", "filecolor", "menucolor", "runcolor", "anchorcolor"]

    private mutating func readLinks(_ preamble: Preamble) {
        guard preamble.loads("hyperref") else { return }
        if let (reason, range) = Self.obstacle(package: "hyperref", command: "hypersetup", in: preamble) {
            links = .unclear(reason, range)
            return
        }
        links = .set(.boxed)
        var colours: [String: String] = [:]
        var range = NSRange(location: 0, length: 0)
        for layer in Self.layers(of: "hyperref", command: "hypersetup", in: preamble) {
            for option in Self.options(layer, in: preamble) {
                switch option.key {
                case "colorlinks", "ocgcolorlinks": links = .set(option.plainValue == "false" ? .boxed : .coloured)
                case "hidelinks": links = .set(.hidden)
                case "allcolors":
                    for key in Self.linkColourKeys { colours[key] = option.plainValue ?? "" }
                    range = preamble.statements[layer.statement].range
                case let key where Self.linkColourKeys.contains(key):
                    colours[key] = option.plainValue ?? ""
                    range = preamble.statements[layer.statement].range
                default: break
                }
            }
        }
        let main = ["linkcolor", "urlcolor", "citecolor"].map { colours[$0] }
        if let colour = main[0], main.allSatisfy({ $0 == colour }) {
            linkColour = .set(colour)
        } else if main.contains(where: { $0 != nil }) {
            linkColour = .unclear(String(localized: "Different colours for different links"), range)
        }
    }
}
