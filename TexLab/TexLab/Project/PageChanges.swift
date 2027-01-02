//
//  PageChanges.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

/// Changes to how the pages look. Each returns false, and changes nothing, when the preamble
/// has the setting in a form TexLab doesn't take apart.
nonisolated extension PreambleDraft {
    /// The paper a new geometry needs named, since it would otherwise turn A4 into US Letter.
    static var usualPaper: String {
        Locale.current.region?.identifier == "US" ? "letterpaper" : "a4paper"
    }

    private func layer(of package: String, command: String, having keys: Set<String>) -> PageSetup.Layer? {
        PageSetup.layers(of: package, command: command, in: preamble).last { layer in
            PageSetup.options(layer, in: preamble).contains { keys.contains($0.key) }
        }
    }

    private mutating func removeEverywhere(_ keys: Set<String>, of package: String, command: String) {
        for layer in PageSetup.layers(of: package, command: command, in: preamble).reversed() {
            removeOptions(keys, statement: layer.statement, slot: layer.slot)
        }
    }

    /// Puts `option` where the last of `keys` is, or adds it.
    private mutating func swapOption(_ keys: Set<String>, for option: String, in layer: PageSetup.Layer) {
        if let existing = PageSetup.options(layer, in: preamble).last(where: { keys.contains($0.key) }) {
            replace(existing.range, with: option)
        } else {
            addOption(option, statement: layer.statement, slot: layer.slot)
        }
    }

    private var classLayer: PageSetup.Layer? {
        guard let index = preamble.documentClassIndex, preamble.options(in: preamble.statements[index].argument(0)) != nil else { return nil }
        return PageSetup.Layer(statement: index, slot: 0)
    }

    private var geometryIsReadable: Bool {
        PageSetup.obstacle(package: "geometry", command: "geometry", in: preamble) == nil
    }

    // MARK: - Paper and margins

    @discardableResult
    mutating func setPaper(_ paper: String) -> Bool {
        let setup = PageSetup(preamble)
        guard !setup.paper.isUnclear, geometryIsReadable, let classLayer else { return false }
        let keys = PageSetup.paperNames.union(["paper", "papername"])
        if let layer = layer(of: "geometry", command: "geometry", having: keys) {
            swapOption(keys, for: paper, in: layer)
            return true
        }
        let isInClass = PageSetup.options(classLayer, in: preamble).contains { keys.contains($0.key) }
        if preamble.loads("geometry"), !isInClass || paper == "a3paper" {
            return setPackageOption(paper, to: nil, package: "geometry")
        }
        if isInClass || setup.isStandard, paper != "a3paper" {
            let isKoma = PageSetup.komaClasses.contains(setup.documentClass)
            swapOption(keys, for: isKoma ? "paper=" + paper.replacingOccurrences(of: "paper", with: "") : paper, in: classLayer)
            // The class lays the text out for the paper; it takes geometry or hyperref to
            // tell the PDF its size. `pass` leaves the margins as they are.
            if !preamble.loads("geometry"), !preamble.loads("hyperref"), !isKoma { addPackage("geometry", options: "pass") }
            return true
        }
        addPackage("geometry", options: paper)
        return true
    }

    @discardableResult
    mutating func setLandscape(_ isLandscape: Bool) -> Bool {
        let setup = PageSetup(preamble)
        guard geometryIsReadable, let classLayer else { return false }
        guard setup.isLandscape != isLandscape else { return true }
        if isLandscape {
            if preamble.loads("geometry") {
                removeEverywhere(["pass"], of: "geometry", command: "geometry")
                return setPackageOption("landscape", to: nil, package: "geometry")
            }
            addPackage("geometry", options: paperOption(setup) + "landscape")
            return true
        }
        removeOptions(["landscape"], statement: classLayer.statement, slot: classLayer.slot)
        removeEverywhere(["landscape", "portrait"], of: "geometry", command: "geometry")
        return true
    }

    private func paperOption(_ setup: PageSetup) -> String {
        setup.paper == .usual ? Self.usualPaper + ", " : ""
    }

    private func canSetMargins(_ setup: PageSetup) -> Bool {
        geometryIsReadable && !PageSide.allCases.contains { setup.margins[$0]?.isUnclear == true }
    }

    /// The same margin on every side.
    @discardableResult
    mutating func setMargins(_ length: String) -> Bool {
        let setup = PageSetup(preamble)
        guard canSetMargins(setup) else { return false }
        guard preamble.loads("geometry") else {
            addPackage("geometry", options: paperOption(setup) + "margin=\(length)")
            return true
        }
        let keys = PageSetup.allMarginKeys.union(["pass"])
        guard let target = layer(of: "geometry", command: "geometry", having: keys) else {
            return setPackageOption("margin", to: length, package: "geometry")
        }
        // `margin` takes the place of whatever set them last; the rest go.
        let options = PageSetup.options(target, in: preamble)
        if let place = options.last(where: { $0.key == "margin" }) ?? options.first(where: { keys.contains($0.key) }) {
            replace(place.range, with: "margin=\(length)")
        }
        for layer in PageSetup.layers(of: "geometry", command: "geometry", in: preamble).reversed() {
            removeOptions(layer.statement == target.statement ? keys.subtracting(["margin"]) : keys, statement: layer.statement, slot: layer.slot)
        }
        return true
    }

    @discardableResult
    mutating func setMargin(_ side: PageSide, to length: String) -> Bool {
        let setup = PageSetup(preamble)
        guard canSetMargins(setup) else { return false }
        let usesInner = layer(of: "geometry", command: "geometry", having: ["inner", "outer"]) != nil || setup.facesPages
        let name = side == .left && usesInner ? "inner" : side == .right && usesInner ? "outer" : side.rawValue
        guard preamble.loads("geometry") else {
            addPackage("geometry", options: paperOption(setup) + "\(name)=\(length)")
            return true
        }
        removeEverywhere(["pass"], of: "geometry", command: "geometry")
        guard let target = layer(of: "geometry", command: "geometry", having: PageSetup.allMarginKeys) else {
            return setPackageOption(name, to: length, package: "geometry")
        }
        // The side's own option counts only after the last one that sets several sides.
        let options = PageSetup.options(target, in: preamble)
        let group = options.lastIndex { $0.key == "margin" || $0.key == (side == .top || side == .bottom ? "vmargin" : "hmargin") } ?? -1
        if let own = options.lastIndex(where: { PageSetup.marginKeys[side]!.contains($0.key) }), own > group {
            replace(options[own].range, with: "\(options[own].key)=\(length)")
            return true
        }
        return addOption("\(name)=\(length)", statement: target.statement, slot: target.slot)
    }

    // MARK: - Text

    @discardableResult
    mutating func setTextSize(_ size: String) -> Bool {
        guard let classLayer, !PageSetup(preamble).textSize.isUnclear else { return false }
        if let existing = PageSetup.options(classLayer, in: preamble).last(where: { $0.key.wholeMatch(of: #/\d+pt/#) != nil || $0.key == "fontsize" }) {
            replace(existing.valueRange ?? existing.range, with: size)
            return true
        }
        return addOption(size, statement: classLayer.statement, slot: classLayer.slot)
    }

    @discardableResult
    mutating func setTwoSided(_ isTwoSided: Bool) -> Bool {
        guard let classLayer, !PageSetup(preamble).isTwoSided.isUnclear, layer(of: "geometry", command: "geometry", having: ["twoside"]) == nil else { return false }
        swapOption(["oneside", "twoside"], for: isTwoSided ? "twoside" : "oneside", in: classLayer)
        return true
    }

    @discardableResult
    mutating func setSpacing(_ spacing: LineSpacing) -> Bool {
        guard !PageSetup(preamble).spacing.isUnclear else { return false }
        removePackageOptions(["onehalfspacing", "doublespacing", "singlespacing"], package: "setspace")
        let found = preamble.statements.indices.filter { index in
            let statement = preamble.statements[index]
            return ["onehalfspacing", "doublespacing", "singlespacing", "setstretch", "linespread"].contains(statement.command)
                || statement.command == "renewcommand" && preamble.value(statement.argument(0)) == "\\baselinestretch"
        }
        let command: String
        switch spacing {
        case .single:
            for index in found.reversed() { removeStatement(index) }
            return true
        case .oneAndAHalf: command = "\\onehalfspacing"
        case .double: command = "\\doublespacing"
        case .factor(let number): command = "\\setstretch{\(number)}"
        }
        if let last = found.last {
            if case .factor(let number) = spacing, let argument = preamble.statements[last].arguments.last ?? nil {
                replace(argument.content, with: number)
                return true
            }
            replace(preamble.statements[last].range, with: command)
            addPackage("setspace")
            return true
        }
        addPackage("setspace")
        guard let index = preamble.statement(loading: "setspace") else { return false }
        insertLines([command], at: nextLine(after: NSMaxRange(preamble.statements[index].range)))
        return true
    }

    @discardableResult
    mutating func setParagraphs(_ style: ParagraphStyle) -> Bool {
        let setup = PageSetup(preamble)
        guard !setup.paragraphs.isUnclear else { return false }
        guard (setup.paragraphs.value ?? .indent) != style else { return true }
        for index in preamble.statements.indices.reversed() where !preamble.statements[index].isConditional {
            if ["parindent", "parskip"].contains(PageSetup.length(setBy: preamble.statements[index], in: preamble)) { removeStatement(index) }
        }
        if style == .space {
            addPackage("parskip")
        } else {
            removePackage("parskip")
            if let classLayer { removeOptions(["parskip"], statement: classLayer.statement, slot: classLayer.slot) }
        }
        return true
    }

    // MARK: - Headers and footers

    private static let runningCommands: Set<String> = ["fancyhf", "fancyhead", "fancyfoot", "lhead", "chead", "rhead", "lfoot", "cfoot", "rfoot"]

    @discardableResult
    mutating func setRunningStyle(_ style: RunningStyle) -> Bool {
        let setup = PageSetup(preamble)
        guard !setup.running.isUnclear else { return false }
        if style == .fancy {
            addPackage("fancyhdr")
            // Room for a line of the document's text, or LaTeX warns on every page.
            if preamble.loads("geometry"), layer(of: "geometry", command: "geometry", having: ["headheight", "head", "pass"]) == nil {
                setPackageOption("headheight", to: "15pt", package: "geometry")
            }
        }
        let existing = preamble.statements.indices.first { Self.runningCommands.contains(preamble.statements[$0].command) }
        // Just the page number to start with, as it was.
        let start = existing == nil && style == .fancy ? ["\\fancyhf{}", "\\fancyfoot[C]{\\thepage}"] : []
        if let index = preamble.indices(of: "pagestyle").last, let argument = preamble.statements[index].argument(0) {
            replace(argument.content, with: style.rawValue)
            if !start.isEmpty { insertLines(start, at: nextLine(after: NSMaxRange(preamble.statements[index].range))) }
        } else if style == .fancy, let existing {
            insertLines(["\\pagestyle{fancy}"], at: preamble.string.lineRange(for: preamble.statements[existing].range).location)
        } else {
            insertSettings(["\\pagestyle{\(style.rawValue)}"] + start)
        }
        return true
    }

    /// Changes what is in one place of the header or footer. `text` is LaTeX.
    @discardableResult
    mutating func setRunningText(_ place: RunningPlace, to text: String) -> Bool {
        let setup = PageSetup(preamble)
        guard setup.runningText[place]?.isUnclear != true, TeXInput.isBalanced(text) else { return false }
        if setup.runningText[place]?.value == text { return true }
        let all = preamble.statements.indices.filter { Self.runningCommands.contains(preamble.statements[$0].command) }
        let command = place.isHeader ? "fancyhead" : "fancyfoot"
        // The command with the last word on this place, if it's about nothing else.
        let owner = all.last { index in
            let statement = preamble.statements[index]
            return statement.command == place.oldCommand
                || statement.command.hasPrefix("fancy") && PageSetup.parts(of: statement, in: preamble).contains { PageSetup.part($0, of: statement.command, covers: place) }
        }
        if let owner, let argument = preamble.statements[owner].argument(1) {
            let statement = preamble.statements[owner]
            if statement.command == place.oldCommand || statement.command == command && PageSetup.parts(of: statement, in: preamble) == [place.letter] {
                replace(argument.content, with: text)
                return true
            }
        }
        let line = "\\\(command)[\(place.letter)]{\(text)}"
        let previous = all.last { !place.isHeader || !["fancyfoot", "lfoot", "cfoot", "rfoot"].contains(preamble.statements[$0].command) || $0 == owner }
        if let index = previous ?? preamble.indices(of: "pagestyle").last {
            insertLines([line], at: nextLine(after: NSMaxRange(preamble.statements[index].range)))
        } else {
            insertSettings([line])
        }
        return true
    }

    // MARK: - Language, font and links

    @discardableResult
    mutating func setLanguage(_ language: String) -> Bool {
        let setup = PageSetup(preamble)
        guard !setup.language.isUnclear else { return false }
        guard preamble.loads("babel") else {
            addPackage("babel", options: language)
            return true
        }
        guard setup.language.value != language else { return true }
        let options = PageSetup.packageOptions("babel", in: preamble)
        let main = options.last { $0.key == "main" }
        if let current = main?.valueRange ?? options.last(where: { SetupLanguage.names.contains($0.key) })?.range {
            // A language already there changes places, so both stay loaded.
            var changes = [(range: current, text: language)]
            if let other = options.last(where: { $0.key == language }), let old = setup.language.value { changes.append((other.range, old)) }
            for change in changes.sorted(by: { $0.range.location > $1.range.location }) { replace(change.range, with: change.text) }
            return true
        }
        if let classLayer, let option = PageSetup.options(classLayer, in: preamble).last(where: { SetupLanguage.names.contains($0.key) }) {
            replace(option.range, with: language)
            return true
        }
        return setPackageOption(language, to: nil, package: "babel")
    }

    @discardableResult
    mutating func setFont(_ font: DocumentFont) -> Bool {
        let setup = PageSetup(preamble)
        guard !setup.font.isUnclear, !setup.usesSystemFonts else { return false }
        for package in preamble.packageNames where DocumentFont.packages.contains(package) && !font.packages.contains(package) { removePackage(package) }
        for package in font.packages where !preamble.loads(package) {
            if package == "lmodern", let encoding = preamble.statement(loading: "fontenc") {
                insertLines(["\\usepackage{lmodern}"], at: nextLine(after: NSMaxRange(preamble.statements[encoding].range)))
                continue
            }
            // After the maths packages, which a font's own maths builds on.
            let maths = preamble.statements.indices.last { index in
                !preamble.statements[index].isConditional && preamble.packages(ofStatement: index).contains { Self.mathPackages.contains($0.key) || font.packages.contains($0.key) }
            }
            if let maths {
                insertLines(["\\usepackage{\(package)}"], at: nextLine(after: NSMaxRange(preamble.statements[maths].range)))
            } else {
                addPackage(package)
            }
        }
        return true
    }

    /// Sets the font of a XeLaTeX or LuaLaTeX document, by its name on the Mac.
    @discardableResult
    mutating func setSystemFont(_ name: String) -> Bool {
        guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || " -.".contains($0) }), !PageSetup(preamble).systemFont.isUnclear else { return false }
        if let index = preamble.indices(of: "setmainfont").last, let argument = preamble.statements[index].argument(1) {
            replace(argument.content, with: name)
            // The options were for the font there was.
            for slot in [2, 0] {
                if let options = preamble.statements[index].argument(slot) { replace(options.range, with: "") }
            }
            return true
        }
        guard let index = preamble.statement(loading: "unicode-math") ?? preamble.statement(loading: "fontspec") else { return false }
        insertLines(["\\setmainfont{\(name)}"], at: nextLine(after: NSMaxRange(preamble.statements[index].range)))
        return true
    }

    @discardableResult
    mutating func setLinkStyle(_ style: LinkStyle) -> Bool {
        let setup = PageSetup(preamble)
        guard !setup.links.isUnclear, !isLoadedByClass("hyperref") else { return false }
        guard preamble.loads("hyperref") else {
            addPackage("hyperref", options: style == .coloured ? "colorlinks=true, allcolors=blue" : style == .hidden ? "hidelinks" : "")
            return true
        }
        guard !isEntangled("hyperref") else { return false }
        switch style {
        case .coloured:
            removeEverywhere(["hidelinks"], of: "hyperref", command: "hypersetup")
            if let layer = layer(of: "hyperref", command: "hypersetup", having: ["colorlinks"]) {
                setOption("colorlinks", to: "true", statement: layer.statement, slot: layer.slot)
            } else {
                setPackageOption("colorlinks", to: "true", package: "hyperref")
            }
            if setup.linkColour == .usual { setPackageOption("allcolors", to: "blue", package: "hyperref") }
        case .hidden:
            removeEverywhere(["colorlinks", "ocgcolorlinks"], of: "hyperref", command: "hypersetup")
            if layer(of: "hyperref", command: "hypersetup", having: ["hidelinks"]) == nil { setPackageOption("hidelinks", to: nil, package: "hyperref") }
        case .boxed:
            removeEverywhere(["colorlinks", "ocgcolorlinks", "hidelinks"], of: "hyperref", command: "hypersetup")
        }
        return true
    }

    @discardableResult
    mutating func setLinkColour(_ colour: String) -> Bool {
        guard !PageSetup(preamble).links.isUnclear, preamble.loads("hyperref"), !isEntangled("hyperref") else { return false }
        if let layer = layer(of: "hyperref", command: "hypersetup", having: ["allcolors"]) {
            setOption("allcolors", to: colour, statement: layer.statement, slot: layer.slot)
        } else {
            setPackageOption("allcolors", to: colour, package: "hyperref")
        }
        // Colours for one kind of link would still win over it.
        removeEverywhere(PageSetup.linkColourKeys, of: "hyperref", command: "hypersetup")
        return true
    }
}
