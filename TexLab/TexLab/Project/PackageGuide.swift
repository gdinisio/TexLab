//
//  PackageGuide.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

/// Plain words for what the packages used most have inside, and their options as choices.
nonisolated enum PackageGuide {
    static let commands: [String: String] = [
        // amsmath
        "dfrac": String(localized: "A full-size fraction, even in a line of text"), "tfrac": String(localized: "A small fraction, even in a displayed formula"),
        "cfrac": String(localized: "A continued fraction"), "binom": String(localized: "A binomial coefficient, n choose k"), "text": String(localized: "Ordinary words inside a formula"),
        "eqref": String(localized: "An equation’s number, in brackets"), "tag": String(localized: "A label of your own instead of an equation’s number"), "notag": String(localized: "No number on this line"),
        "operatorname": String(localized: "A function’s name set upright, like sin"), "DeclareMathOperator": String(localized: "Makes a command for a function’s name"),
        "boldsymbol": String(localized: "A bold symbol"), "overset": String(localized: "Puts something above a symbol"), "underset": String(localized: "Puts something below a symbol"),
        "substack": String(localized: "Several lines under a sum"), "iint": String(localized: "A double integral"), "iiint": String(localized: "A triple integral"),
        "xrightarrow": String(localized: "An arrow with text above it"), "intertext": String(localized: "A line of words between aligned equations"), "numberwithin": String(localized: "Numbers equations by section, like 2.1"),
        "allowdisplaybreaks": String(localized: "Lets long equations run onto the next page"),
        // mathtools
        "coloneqq": String(localized: "Defined as, :="), "DeclarePairedDelimiter": String(localized: "Makes a command for a pair of brackets, such as |x|"),
        "mathclap": String(localized: "Lets wide text under a sum take no width"), "shortintertext": String(localized: "Words between equations, with less space"), "prescript": String(localized: "Indices before a symbol"),
        // amsthm
        "theoremstyle": String(localized: "The look of the theorems defined after it"), "newtheoremstyle": String(localized: "Makes a look for theorems"), "qedhere": String(localized: "Puts the end-of-proof square on this line"),
        // graphicx
        "includegraphics": String(localized: "A picture from a file"), "graphicspath": String(localized: "The folders pictures are in"), "rotatebox": String(localized: "Turns something by an angle"),
        "scalebox": String(localized: "Makes something larger or smaller"), "resizebox": String(localized: "Fits something to a width and height"), "reflectbox": String(localized: "Mirrors something"),
        // enumitem, geometry, fancyhdr, float, mathrsfs
        "setlist": String(localized: "How every list looks"), "newlist": String(localized: "Makes a new kind of list"), "geometry": String(localized: "Sets margins and paper"),
        "newgeometry": String(localized: "Other margins from this page on"), "restoregeometry": String(localized: "Back to the usual margins"), "fancyhead": String(localized: "What is in the header"),
        "fancyfoot": String(localized: "What is in the footer"), "fancyhf": String(localized: "Header and footer together; empty clears them"), "fancypagestyle": String(localized: "A header and footer for some pages"),
        "headrulewidth": String(localized: "How thick the line under the header is"), "floatstyle": String(localized: "The look of new kinds of figure"), "newfloat": String(localized: "Makes a new kind of figure"),
        "restylefloat": String(localized: "Changes how figures look"), "mathscr": String(localized: "Script capitals"),
        // hyperref
        "href": String(localized: "Words that link to a web page"), "url": String(localized: "A web address that links"), "hypersetup": String(localized: "Settings for links and the PDF"),
        "autoref": String(localized: "A reference with its kind, like “Figure 2”"), "hyperlink": String(localized: "A link to a place you marked"), "hypertarget": String(localized: "Marks a place to link to"),
        "nameref": String(localized: "A section’s title as a reference"), "texorpdfstring": String(localized: "A plain version of a heading for the PDF’s sidebar"), "phantomsection": String(localized: "A place for a link to land"),
        // tikz and pgfplots
        "tikz": String(localized: "A small drawing in a line of text"), "usetikzlibrary": String(localized: "Loads more TikZ shapes and tools"), "tikzset": String(localized: "Styles for drawings"),
        "draw": String(localized: "Draws a line or shape"), "fill": String(localized: "Fills a shape"), "node": String(localized: "Text at a point"), "foreach": String(localized: "Repeats for each value in a list"),
        "pgfplotsset": String(localized: "Settings for every graph"), "addplot": String(localized: "Draws a curve or points on a graph"), "addlegendentry": String(localized: "A curve’s name in the legend"),
    ]

    static let environments: [String: String] = [
        "align": String(localized: "Equations lined up, each with a number"), "align*": String(localized: "Equations lined up, without numbers"), "gather": String(localized: "Equations centred one below another"),
        "equation*": String(localized: "One equation without a number"), "multline": String(localized: "One long equation over several lines"), "split": String(localized: "One equation in lined-up parts"),
        "aligned": String(localized: "Lined-up lines inside a formula"), "cases": String(localized: "Cases after a brace"), "pmatrix": String(localized: "A matrix in round brackets"),
        "bmatrix": String(localized: "A matrix in square brackets"), "vmatrix": String(localized: "A determinant"), "matrix": String(localized: "A matrix without brackets"), "smallmatrix": String(localized: "A matrix for a line of text"),
        "subequations": String(localized: "Equations numbered 1a, 1b, …"), "dcases": String(localized: "Cases with full-size formulas"), "proof": String(localized: "A proof, ending with a square"),
        "tikzpicture": String(localized: "A drawing"), "scope": String(localized: "Part of a drawing with its own settings"), "axis": String(localized: "A graph with axes"),
        "semilogyaxis": String(localized: "A graph with a logarithmic y axis"), "loglogaxis": String(localized: "A graph with both axes logarithmic"),
    ]

    /// Packages whose commands only work in a formula.
    static let mathPackages: Set<String> = ["amsmath", "amssymb", "amsfonts", "mathtools", "mathrsfs", "bm", "stmaryrd", "dsfont", "bbm", "physics", "cancel", "braket"]
    static let textCommands: Set<String> = ["eqref", "numberwithin", "allowdisplaybreaks", "DeclareMathOperator", "DeclarePairedDelimiter", "intertext", "shortintertext", "tag", "notag"]

    struct Choice: Identifiable, Hashable, Sendable {
        enum Kind: Hashable, Sendable {
            /// On when the option is there.
            case toggle
            /// One of these values.
            case values([String])
        }
        var key: String
        var title: String
        var kind: Kind = .toggle
        var id: String { key }
    }

    static let options: [String: [Choice]] = [
        "amsmath": [Choice(key: "fleqn", title: String(localized: "Equations on the left, not centred")), Choice(key: "leqno", title: String(localized: "Equation numbers on the left"))],
        "enumitem": [Choice(key: "shortlabels", title: String(localized: "Short labels, like [(a)] after \\begin{enumerate}")), Choice(key: "inline", title: String(localized: "Lists within a paragraph"))],
        "cleveref": [Choice(key: "capitalise", title: String(localized: "Capital letters: Figure 2, not figure 2")), Choice(key: "noabbrev", title: String(localized: "Names in full: figure, not fig.")), Choice(key: "nameinlink", title: String(localized: "The name is part of the link"))],
        "graphicx": [Choice(key: "draft", title: String(localized: "Empty frames instead of pictures, to typeset faster"))],
        "xcolor": [Choice(key: "dvipsnames", title: String(localized: "68 more colour names, like ForestGreen")), Choice(key: "svgnames", title: String(localized: "The web’s colour names")), Choice(key: "table", title: String(localized: "Colours in tables"))],
        "biblatex": [
            Choice(key: "style", title: String(localized: "Citation style"), kind: .values(["numeric", "numeric-comp", "alphabetic", "authoryear", "authortitle", "verbose"])),
            Choice(key: "sorting", title: String(localized: "Order of the list"), kind: .values(["nty", "nyt", "ydnt", "none"])),
        ],
        "caption": [Choice(key: "labelfont", title: String(localized: "“Figure 1” in"), kind: .values(["bf", "it", "sc", "sf"])), Choice(key: "font", title: String(localized: "Caption size"), kind: .values(["small", "footnotesize", "normalsize"]))],
        "csquotes": [Choice(key: "autostyle", title: String(localized: "Quotation marks follow the language"))],
        "ulem": [Choice(key: "normalem", title: String(localized: "Keep \\emph in italics"))],
        "todonotes": [Choice(key: "disable", title: String(localized: "Hide every note")), Choice(key: "colorinlistoftodos", title: String(localized: "Colours in the list of notes"))],
        "subcaption": [Choice(key: "labelformat", title: String(localized: "Labels like"), kind: .values(["parens", "simple", "brace"]))],
        "microtype": [Choice(key: "final", title: String(localized: "On even in drafts"))],
    ]

    /// The tab the settings of a package are on, in words.
    static func isOnPageTab(_ package: String) -> Bool {
        ["geometry", "hyperref", "babel", "fancyhdr", "setspace", "parskip", "polyglossia", "fontspec"].contains(package) || DocumentFont.packages.contains(package)
    }

    /// Packages that do nothing unless one of their commands or environments is used, so
    /// one without any can be said not to be used.
    static let onlyByCommand: Set<String> = [
        "amssymb", "mathrsfs", "bm", "dsfont", "bbm", "stmaryrd", "cancel", "braket", "booktabs", "multirow", "tikz", "pgfplots", "tikz-cd", "circuitikz", "siunitx",
        "minted", "subcaption", "xspace", "lipsum", "blindtext", "mhchem", "chemfig", "nicefrac", "xfrac", "pdfpages", "wrapfig", "tabularx", "longtable",
        "multicol", "algorithm", "algpseudocode", "todonotes", "cleveref", "mdframed", "qrcode", "eurosym", "forest", "graphicx", "listings",
    ]

    /// Packages that change how everything looks, with nothing to type.
    static let inBackground: Set<String> = ["geometry", "microtype", "fontenc", "inputenc", "babel", "parskip", "hyperref", "hypcap", "fancyhdr", "setspace", "caption", "csquotes", "titlesec", "fontspec"]

    /// Packages that can't be loaded together.
    static let conflicts: [Set<String>] = [["natbib", "biblatex"], ["subfig", "subcaption"], ["subfigure", "subcaption"], ["algorithm2e", "algorithm"], ["ntheorem", "amsthm"], ["babel", "polyglossia"], ["physics", "siunitx"]]
    static let needsModernEngine: Set<String> = ["fontspec", "unicode-math", "polyglossia"]
}
