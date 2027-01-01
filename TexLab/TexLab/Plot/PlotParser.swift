//
//  PlotParser.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

/// Why a function couldn't be read, and the characters to point at.
nonisolated struct PlotSyntaxError: Error, Equatable, Sendable {
    var message: String
    /// Offsets in characters. Empty, at the end, when something is missing there.
    var range: Range<Int>
}

/// Reads a function of x typed the way it is written by hand — `2sin x`, `e^(-x^2)`, `|x|` —
/// or as simple LaTeX.
///
/// A function without brackets takes what follows up to the next function or operator, so
/// `sin 2x cos x` is sin(2x)·cos(x).
nonisolated struct PlotParser {
    private enum Token: Equatable {
        case number(Double, String)
        case x, pi, e
        case function(PlotFunction)
        case frac
        /// `+ - * / ^ , ; _`
        case symbol(Character)
        /// `( [ {`, and the matching close.
        case open(Character), close(Character)
        case bar
    }

    private struct Lexeme {
        var token: Token
        var range: Range<Int>
    }

    private var tokens: [Lexeme] = []
    private var index = 0
    private var end = 0
    /// Whether a `|` met now closes a modulus.
    private var isInBars = false
    private var depth = 0
    private let allowsX: Bool

    /// Reads `text`. Decimals may have a comma if `decimalComma`, as they are typed in much
    /// of Europe.
    static func parse(_ text: String, decimalComma: Bool = false) throws(PlotSyntaxError) -> PlotExpression {
        try parse(text, decimalComma: decimalComma, allowsX: true)
    }

    /// Reads a number for the end of an axis, such as `2pi` or `-sqrt(2)`.
    static func parseNumber(_ text: String, decimalComma: Bool = false) throws(PlotSyntaxError) -> PlotExpression {
        try parse(text, decimalComma: decimalComma, allowsX: false)
    }

    private static func parse(_ text: String, decimalComma: Bool, allowsX: Bool) throws(PlotSyntaxError) -> PlotExpression {
        var parser = PlotParser(allowsX: allowsX)
        try parser.read(Array(text), decimalComma: decimalComma)
        let expression = try parser.sum()
        if let extra = parser.current {
            switch extra.token {
            case .close(let character):
                throw PlotSyntaxError(message: String(localized: "There is no opening bracket for this “\(String(character))”."), range: extra.range)
            case .symbol(","), .symbol(";"):
                throw PlotSyntaxError(message: String(localized: "A comma can't go here. Write decimals with a point, as in 0.5, and thousands without a comma."), range: extra.range)
            case .symbol("_"):
                throw PlotSyntaxError(message: String(localized: "Subscripts can't be plotted."), range: extra.range)
            default:
                throw PlotSyntaxError(message: String(localized: "This can't be read here."), range: extra.range)
            }
        }
        return expression
    }

    private init(allowsX: Bool) {
        self.allowsX = allowsX
    }

    // MARK: - Tokens

    /// Names in the order they are tried, longer ones before those they start with.
    private static let names: [(String, Token)] = [
        ("arcsin", .function(.arcsin)), ("arccos", .function(.arccos)), ("arctan", .function(.arctan)),
        ("asin", .function(.arcsin)), ("acos", .function(.arccos)), ("atan", .function(.arctan)),
        ("sinh", .function(.sinh)), ("cosh", .function(.cosh)), ("tanh", .function(.tanh)),
        ("cosec", .function(.csc)), ("csc", .function(.csc)), ("sec", .function(.sec)), ("cot", .function(.cot)),
        ("sin", .function(.sin)), ("cos", .function(.cos)), ("tan", .function(.tan)),
        ("sqrt", .function(.sqrt)), ("cbrt", .function(.root)), ("exp", .function(.exp)),
        ("log", .function(.log)), ("ln", .function(.ln)),
        ("abs", .function(.abs)), ("floor", .function(.floor)), ("ceil", .function(.ceil)),
        ("sign", .function(.sign)), ("sgn", .function(.sign)), ("min", .function(.min)), ("max", .function(.max)),
        ("pi", .pi), ("x", .x), ("e", .e)
    ]

    private static let superscripts: [Character: Character] = [
        "⁰": "0", "¹": "1", "²": "2", "³": "3", "⁴": "4", "⁵": "5", "⁶": "6", "⁷": "7", "⁸": "8", "⁹": "9", "⁻": "-"
    ]

    private mutating func add(_ token: Token, _ range: Range<Int>) {
        tokens.append(Lexeme(token: token, range: range))
    }

    private mutating func read(_ text: [Character], decimalComma: Bool) throws(PlotSyntaxError) {
        guard text.count <= 1000 else {
            throw PlotSyntaxError(message: String(localized: "This is too long to plot."), range: 0..<text.count)
        }
        end = text.count
        while end > 0, text[end - 1].isWhitespace || text[end - 1] == "$" { end -= 1 }
        var i = Self.startOfFormula(in: text)
        while i < end {
            let character = text[i]
            let here = i..<i + 1
            switch character {
            case _ where character.isWhitespace: i += 1
            case "$", "~": i += 1
            case "0"..."9", ".", "٫":
                i = try number(in: text, from: i, decimalComma: decimalComma)
            case ",":
                if decimalComma, i + 1 < end, Self.isDigit(text[i + 1]) {
                    i = try number(in: text, from: i, decimalComma: true)
                } else {
                    add(.symbol(","), here); i += 1
                }
            case "+", "/", "^", ";", "_": add(.symbol(character), here); i += 1
            case "-", "−", "–", "‐": add(.symbol("-"), here); i += 1
            case "*", "×", "·", "⋅", "∙", "∗": add(.symbol("*"), here); i += 1
            case "÷", "∕", "⁄": add(.symbol("/"), here); i += 1
            case "(", "[", "{": add(.open(character), here); i += 1
            case ")", "]", "}": add(.close(character), here); i += 1
            case "|": add(.bar, here); i += 1
            case "π", "Π": add(.pi, here); i += 1
            case "√": add(.function(.sqrt), here); i += 1
            case "∛": add(.function(.root), here); i += 1
            case _ where Self.superscripts[character] != nil:
                i = superscript(in: text, from: i)
            case "\\":
                i = try command(in: text, from: i)
            case _ where Self.isLetter(character):
                i = try letters(in: text, from: i, to: end)
            case "=":
                throw PlotSyntaxError(message: String(localized: "Type only the function itself, without an equals sign."), range: here)
            case "<", ">", "≤", "≥":
                throw PlotSyntaxError(message: String(localized: "Inequalities can't be plotted. Type a function of x."), range: here)
            default:
                throw PlotSyntaxError(message: String(localized: "“\(String(character))” can't be used in a function."), range: here)
            }
        }
    }

    private static func isDigit(_ character: Character) -> Bool { ("0"..."9").contains(character) }
    private static func isLetter(_ character: Character) -> Bool { character.isLetter }

    /// Where the function starts: after `y =` or `f(x) =`, which many people begin with.
    private static func startOfFormula(in text: [Character]) -> Int {
        guard let equals = text.firstIndex(of: "=") else { return 0 }
        let left = String(text[..<equals].filter { !$0.isWhitespace && $0 != "$" })
        let isName = left.count == 1 && left.first?.isLetter == true && left.lowercased() != "x"
        let isCall = left.count == 4 && left.first?.isLetter == true && left.hasSuffix("(x)")
        return isName || isCall ? equals + 1 : 0
    }

    private mutating func number(in text: [Character], from start: Int, decimalComma: Bool) throws(PlotSyntaxError) -> Int {
        var i = start
        var digits = ""
        var points = 0
        while i < end {
            if Self.isDigit(text[i]) {
                digits.append(text[i])
            } else if text[i] == "." || text[i] == "٫"
                        || (decimalComma && text[i] == "," && i + 1 < end && Self.isDigit(text[i + 1])) {
                digits.append(".")
                points += 1
            } else {
                break
            }
            i += 1
        }
        if digits.hasPrefix(".") { digits = "0" + digits }
        if digits.hasSuffix(".") { digits.removeLast() }
        guard points <= 1, let value = Double(digits), value.isFinite, digits.count < 40, start + 1 < i || points == 0 else {
            throw PlotSyntaxError(message: String(localized: "This isn't a number."), range: start..<i)
        }
        add(.number(value, digits), start..<i)
        return i
    }

    /// `x²` as `x^(2)`.
    private mutating func superscript(in text: [Character], from start: Int) -> Int {
        var i = start
        var digits = ""
        while i < end, let plain = Self.superscripts[text[i]] { digits.append(plain); i += 1 }
        let range = start..<i
        add(.symbol("^"), range)
        add(.open("("), range)
        for part in digits.split(separator: "-", omittingEmptySubsequences: false).enumerated() {
            if part.offset > 0 { add(.symbol("-"), range) }
            if let value = Double(part.element) { add(.number(value, String(part.element)), range) }
        }
        add(.close(")"), range)
        return i
    }

    /// A run of letters, which may be several names: `xsinx`.
    private mutating func letters(in text: [Character], from start: Int, to limit: Int) throws(PlotSyntaxError) -> Int {
        var stop = start
        while stop < limit, Self.isLetter(text[stop]) { stop += 1 }
        // Capitals come from correcting as you type.
        let run = text[start..<stop].map { Character($0.lowercased().first.map(String.init) ?? String($0)) }
        var i = 0
        var found: [Lexeme] = []
        while i < run.count {
            guard let (name, token) = Self.names.first(where: { run[i...].starts(with: Array($0.0)) }) else {
                if run[i] == "π" {
                    found.append(Lexeme(token: .pi, range: start + i..<start + i + 1))
                    i += 1
                    continue
                }
                let word = String(text[start..<stop])
                let message = word.count == 1
                    ? String(localized: "“\(word)” isn't known. Use x as the variable, and numbers for anything else.")
                    : String(localized: "“\(word)” isn't a function that can be plotted.")
                throw PlotSyntaxError(message: message, range: start..<stop)
            }
            if token == .x, !allowsX {
                throw PlotSyntaxError(message: String(localized: "This must be a number, without x."), range: start + i..<start + i + 1)
            }
            found.append(Lexeme(token: token, range: start + i..<start + i + name.count))
            i += name.count
        }
        tokens += found
        return stop
    }

    private mutating func command(in text: [Character], from start: Int) throws(PlotSyntaxError) -> Int {
        var i = start + 1
        while i < end, Self.isLetter(text[i]) { i += 1 }
        guard i > start + 1 else {
            // Spaces such as \, and \!, and \| and \{.
            let next = i < end ? text[i] : " "
            guard i < end, ",;:! |{}".contains(next) else {
                throw PlotSyntaxError(message: String(localized: "A command's name is missing after “\\”."), range: start..<i)
            }
            switch next {
            case "{": add(.open("{"), start..<i + 1)
            case "}": add(.close("}"), start..<i + 1)
            case "|": add(.bar, start..<i + 1)
            default: break
            }
            return i + 1
        }
        let name = String(text[start + 1..<i])
        let range = start..<i
        switch name {
        case "left", "right", "big", "Big", "bigl", "bigr", "Bigl", "Bigr", "bigg", "Bigg",
             "quad", "qquad", "displaystyle", "limits":
            break
        case "cdot", "times", "ast": add(.symbol("*"), range)
        case "div": add(.symbol("/"), range)
        case "frac", "dfrac", "tfrac", "cfrac": add(.frac, range)
        case "lvert", "rvert", "vert", "mid": add(.bar, range)
        case "lfloor": add(.function(.floor), range); add(.open("("), range)
        case "lceil": add(.function(.ceil), range); add(.open("("), range)
        case "rfloor", "rceil": add(.close(")"), range)
        case "operatorname", "mathrm", "text", "mathit", "textrm":
            // \operatorname{cosec}: the name inside, without the braces.
            guard i < end, text[i] == "{", let close = text[i..<end].firstIndex(of: "}"), close > i + 1,
                  text[i + 1..<close].allSatisfy(Self.isLetter) else {
                throw PlotSyntaxError(message: String(localized: "\\\(name) needs a function's name in braces."), range: range)
            }
            _ = try letters(in: text, from: i + 1, to: close)
            return close + 1
        default:
            guard let (_, token) = Self.names.first(where: { $0.0 == name }), name.count > 1 else {
                throw PlotSyntaxError(message: String(localized: "“\\\(name)” can't be plotted."), range: range)
            }
            add(token, range)
        }
        return i
    }

    // MARK: - Grammar

    private var current: Lexeme? { index < tokens.count ? tokens[index] : nil }

    private func at(_ symbol: Character) -> Bool { current?.token == .symbol(symbol) }

    private func at(_ symbol: Character, offset: Int) -> Bool {
        index + offset < tokens.count && tokens[index + offset].token == .symbol(symbol)
    }

    private mutating func sum() throws(PlotSyntaxError) -> PlotExpression {
        // Far deeper than anyone writes, and well within the stack.
        depth += 1
        defer { depth -= 1 }
        guard depth < 60 else {
            throw PlotSyntaxError(message: String(localized: "This is nested too deeply to plot."), range: current?.range ?? end..<end)
        }
        var left = try product()
        while true {
            if at("+") {
                index += 1
                left = .sum(left, try product())
            } else if at("-") {
                index += 1
                left = .difference(left, try product())
            } else {
                return left
            }
        }
    }

    private mutating func product() throws(PlotSyntaxError) -> PlotExpression {
        var left = try signed()
        while let next = current {
            switch next.token {
            case .symbol("*"):
                index += 1
                left = .product(left, try signed())
            case .symbol("/"):
                index += 1
                left = .quotient(left, try signed())
            case .number:
                // “2 3” is more likely a slip than 6.
                if case .number = tokens[index - 1].token {
                    throw PlotSyntaxError(message: String(localized: "Something is missing between these numbers."), range: tokens[index - 1].range.lowerBound..<next.range.upperBound)
                }
                left = .product(left, try power())
            case .x, .pi, .e, .function, .frac, .open:
                left = .product(left, try power())
            case .bar where !isInBars:
                left = .product(left, try power())
            default:
                return left
            }
        }
        return left
    }

    private mutating func signed() throws(PlotSyntaxError) -> PlotExpression {
        depth += 1
        defer { depth -= 1 }
        guard depth < 60 else {
            throw PlotSyntaxError(message: String(localized: "This is nested too deeply to plot."), range: current?.range ?? end..<end)
        }
        if at("-") {
            index += 1
            return .negative(try signed())
        }
        if at("+") {
            index += 1
            return try signed()
        }
        return try power()
    }

    private mutating func power() throws(PlotSyntaxError) -> PlotExpression {
        let base = try primary()
        guard at("^") else { return base }
        index += 1
        return .power(base, try exponent())
    }

    /// An exponent: right to left, so x^2^3 is x^(2^3), and with its own sign, as in e^-x.
    private mutating func exponent() throws(PlotSyntaxError) -> PlotExpression {
        depth += 1
        defer { depth -= 1 }
        guard depth < 60 else {
            throw PlotSyntaxError(message: String(localized: "This is nested too deeply to plot."), range: current?.range ?? end..<end)
        }
        if at("-") {
            index += 1
            return .negative(try exponent())
        }
        if at("+") { index += 1 }
        return try power()
    }

    private mutating func primary() throws(PlotSyntaxError) -> PlotExpression {
        guard let lexeme = current else {
            let message = tokens.isEmpty ? String(localized: "Type a function of x.") : String(localized: "Something is missing at the end.")
            throw PlotSyntaxError(message: message, range: end..<end)
        }
        switch lexeme.token {
        case .number(let value, let text): index += 1; return .number(value, text)
        case .x: index += 1; return .x
        case .pi: index += 1; return .pi
        case .e: index += 1; return .e
        case .open: return try group()
        case .bar:
            index += 1
            return .call(.abs, [try inside(bars: true, openedBy: lexeme) { parser throws(PlotSyntaxError) in try parser.sum() }])
        case .frac:
            index += 1
            let top = try fractionPart(of: lexeme)
            return .quotient(top, try fractionPart(of: lexeme))
        case .function(let function):
            index += 1
            return try call(function, lexeme)
        case .close, .symbol:
            if index > 0, case .symbol(let before) = tokens[index - 1].token {
                throw PlotSyntaxError(message: String(localized: "Something is missing after “\(String(before))”."), range: tokens[index - 1].range)
            }
            if case .close = lexeme.token, index > 0, case .open = tokens[index - 1].token {
                throw PlotSyntaxError(message: String(localized: "There is nothing in these brackets."), range: tokens[index - 1].range.lowerBound..<lexeme.range.upperBound)
            }
            if case .symbol(let symbol) = lexeme.token {
                throw PlotSyntaxError(message: String(localized: "Something is missing before “\(String(symbol))”."), range: lexeme.range)
            }
            throw PlotSyntaxError(message: String(localized: "There is no opening bracket for this."), range: lexeme.range)
        }
    }

    /// Reads what is between brackets or bars, and the closing one.
    private mutating func inside<Result>(
        bars: Bool, openedBy opening: Lexeme, _ read: (inout PlotParser) throws(PlotSyntaxError) -> Result
    ) throws(PlotSyntaxError) -> Result {
        let wasInBars = isInBars
        isInBars = bars
        let result = try read(&self)
        isInBars = wasInBars
        if let lexeme = current {
            switch (opening.token, lexeme.token) {
            case (.bar, .bar): index += 1; return result
            case (.open(let open), .close(let close)):
                guard ["(": ")", "[": "]", "{": "}"][open] == close else {
                    throw PlotSyntaxError(message: String(localized: "“\(String(open))” is closed by “\(String(close))”. Use a matching pair."), range: lexeme.range)
                }
                index += 1
                return result
            case (_, .symbol(",")), (_, .symbol(";")):
                throw PlotSyntaxError(message: String(localized: "A comma can't go here. Write decimals with a point, as in 0.5, and thousands without a comma."), range: lexeme.range)
            case (_, .symbol("_")):
                throw PlotSyntaxError(message: String(localized: "Subscripts can't be plotted."), range: lexeme.range)
            default: break
            }
        }
        let message = bars ? String(localized: "This “|” needs another to close it.") : String(localized: "This bracket isn't closed.")
        throw PlotSyntaxError(message: message, range: opening.range)
    }

    private mutating func group() throws(PlotSyntaxError) -> PlotExpression {
        let opening = tokens[index]
        index += 1
        return try inside(bars: false, openedBy: opening) { parser throws(PlotSyntaxError) in try parser.sum() }
    }

    /// `{…}`, or the single thing TeX takes: \frac12 is a half.
    private mutating func fractionPart(of command: Lexeme) throws(PlotSyntaxError) -> PlotExpression {
        if case .open("{")? = current?.token { return try group() }
        if case .number(_, let digits)? = current?.token, digits.allSatisfy(Self.isDigit), let first = digits.first {
            let range = tokens[index].range
            let rest = String(digits.dropFirst())
            if let value = Double(rest) {
                tokens[index] = Lexeme(token: .number(value, rest), range: range.lowerBound + 1..<range.upperBound)
            } else {
                index += 1
            }
            return .number(Double(String(first)) ?? 0, String(first))
        }
        if let token = current?.token, token == .x || token == .pi || token == .e { return try primary() }
        throw PlotSyntaxError(message: String(localized: "A fraction needs a top and a bottom, as in \\frac{1}{x}."), range: command.range)
    }

    private mutating func call(_ function: PlotFunction, _ name: Lexeme) throws(PlotSyntaxError) -> PlotExpression {
        var function = function
        var extra: PlotExpression?
        // \sqrt[3]{x}, and cbrt.
        if function == .sqrt, case .open("[")? = current?.token {
            extra = try group()
            function = .root
        } else if function == .root {
            extra = .number(3, "3")
        }
        // log_2 x, \log_{10} x, and log2(x).
        if function == .log {
            if at("_") {
                index += 1
                extra = try primary()
                function = .logBase
            } else if case .number(let base, let digits)? = current?.token, base == 2 || base == 10,
                      tokens[index].range.lowerBound == name.range.upperBound,
                      index + 1 < tokens.count, case .open = tokens[index + 1].token {
                index += 1
                extra = .number(base, digits)
                function = .logBase
            }
            if extra == .number(10, "10") {
                extra = nil
                function = .log
            }
        }
        // sin^2 x is the square of sin x, but sin^{-1} x is the inverse.
        var power: PlotExpression?
        if at("^") {
            index += 1
            let written = try exponent()
            if case .negative(.number(1, _)) = written {
                let inverses: [PlotFunction: PlotFunction] = [.sin: .arcsin, .cos: .arccos, .tan: .arctan]
                guard let inverse = inverses[function] else {
                    throw PlotSyntaxError(message: String(localized: "This could mean two things. Write 1/… or the inverse function's name."), range: name.range)
                }
                function = inverse
            } else {
                power = written
            }
        }
        var arguments = try self.arguments(of: function, name)
        if let extra { arguments.append(extra) }
        let value = PlotExpression.call(function, arguments)
        return power.map { .power(value, $0) } ?? value
    }

    private mutating func arguments(of function: PlotFunction, _ name: Lexeme) throws(PlotSyntaxError) -> [PlotExpression] {
        func missing() -> PlotSyntaxError {
            PlotSyntaxError(message: String(localized: "This needs something to work on, as in \(function.example)."), range: name.range)
        }
        guard let next = current else { throw missing() }
        if case .open = next.token {
            index += 1
            if case .close? = current?.token { throw missing() }
            let takesList = function == .min || function == .max
            return try inside(bars: false, openedBy: next) { parser throws(PlotSyntaxError) in
                var list = [try parser.sum()]
                while takesList, parser.at(",") || parser.at(";") {
                    parser.index += 1
                    list.append(try parser.sum())
                }
                return list
            }
        }
        guard function != .min, function != .max else { throw missing() }
        switch next.token {
        case .close, .symbol("*"), .symbol("/"), .symbol("^"), .symbol(","), .symbol(";"), .symbol("_"), .symbol("+"): throw missing()
        case .bar where isInBars: throw missing()
        default: break
        }
        if at("-") {
            index += 1
            return [.negative(try self.arguments(of: function, name)[0])]
        }
        var argument = try power()
        // A root sign written without braces covers one thing: √2x is (√2)x.
        if function == .sqrt || function == .root { return [argument] }
        // sin 2x, sin πx, sin 2(x + 1); but sin x (x + 1) is a product.
        while let next = current {
            switch next.token {
            case .x, .pi, .e, .frac:
                argument = .product(argument, try power())
            case .open:
                guard case .number = argument else { return [argument] }
                argument = .product(argument, try power())
            default:
                return [argument]
            }
        }
        return [argument]
    }
}

nonisolated private extension PlotFunction {
    /// How it is typed, for a message.
    var example: String {
        switch self {
        case .min, .max: rawValue + "(x, 1)"
        case .logBase: "log_2(x)"
        case .root: "cbrt(x)"
        default: rawValue + "(x)"
        }
    }
}
