//
//  PlotExpression.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

/// The functions a plot can use.
nonisolated enum PlotFunction: String, Sendable {
    case sin, cos, tan, sec, csc, cot
    case arcsin, arccos, arctan
    case sinh, cosh, tanh
    case exp, ln
    /// To base 10, as school calculators have it.
    case log
    /// `logBase(x, b)`.
    case logBase
    case sqrt
    /// `root(x, n)`: the real one, so an odd root of a negative number is negative.
    case root
    case abs, floor, ceil, sign, min, max

    /// Whether pgfmath works it out with angles, in degrees unless told otherwise.
    var usesAngles: Bool {
        switch self {
        case .sin, .cos, .tan, .sec, .csc, .cot, .arcsin, .arccos, .arctan: true
        default: false
        }
    }
}

/// A function of x, as read from what was typed.
///
/// It is worked out two ways: here, for the preview, and by pgfplots, from `pgf`.
nonisolated indirect enum PlotExpression: Equatable, Sendable {
    /// A number, and as it is written with a decimal point.
    case number(Double, String)
    case x
    case pi
    case e
    case negative(PlotExpression)
    case sum(PlotExpression, PlotExpression)
    case difference(PlotExpression, PlotExpression)
    case product(PlotExpression, PlotExpression)
    case quotient(PlotExpression, PlotExpression)
    case power(PlotExpression, PlotExpression)
    case call(PlotFunction, [PlotExpression])

    // MARK: - Evaluation

    /// The value at `x`, or a value that isn't finite where there is none.
    ///
    /// With `roughly`, each step is rounded about as coarsely as TeX's arithmetic rounds
    /// it, which shows where taking away nearly equal numbers would put a bump in the plot.
    func value(at x: Double, roughly: Bool = false) -> Double {
        switch self {
        case .number(let value, _): return value
        case .x: return x
        case .pi: return .pi
        case .e: return M_E
        case .negative(let a): return -a.value(at: x, roughly: roughly)
        case .sum(let a, let b): return a.value(at: x, roughly: roughly) + b.value(at: x, roughly: roughly)
        case .difference(let a, let b): return a.value(at: x, roughly: roughly) - b.value(at: x, roughly: roughly)
        case .product(let a, let b): return a.value(at: x, roughly: roughly) * b.value(at: x, roughly: roughly)
        case .quotient(let a, let b): return a.value(at: x, roughly: roughly) / b.value(at: x, roughly: roughly)
        case .power(let a, let b):
            let base = a.value(at: x, roughly: roughly)
            if let (top, bottom) = b.fraction, bottom > 1, bottom % 2 == 1, base < 0 {
                let size = Foundation.pow(-base, Double(top) / Double(bottom))
                return top % 2 == 0 ? size : -size
            }
            return Foundation.pow(base, b.value(at: x, roughly: roughly))
        case .call(let function, let arguments):
            let values = arguments.map { $0.value(at: x, roughly: roughly) }
            // `min` and `max` would quietly leave out a missing value.
            guard !values.contains(where: \.isNaN), let a = values.first else { return .nan }
            let b = values.count > 1 ? values[1] : 0
            let result: Double = switch function {
            case .sin: Foundation.sin(a)
            case .cos: Foundation.cos(a)
            case .tan: Foundation.tan(a)
            case .sec: 1 / Foundation.cos(a)
            case .csc: 1 / Foundation.sin(a)
            case .cot: 1 / Foundation.tan(a)
            case .arcsin: Foundation.asin(a)
            case .arccos: Foundation.acos(a)
            case .arctan: Foundation.atan(a)
            case .sinh: Foundation.sinh(a)
            case .cosh: Foundation.cosh(a)
            case .tanh: Foundation.tanh(a)
            case .exp: Foundation.exp(a)
            case .ln: a > 0 ? Foundation.log(a) : .nan
            case .log: a > 0 ? Foundation.log10(a) : .nan
            case .logBase: a > 0 && b > 0 ? Foundation.log(a) / Foundation.log(b) : .nan
            case .sqrt: a.squareRoot()
            case .root:
                a < 0 && b == b.rounded() && b.truncatingRemainder(dividingBy: 2) != 0
                    ? -Foundation.pow(-a, 1 / b) : Foundation.pow(a, 1 / b)
            case .abs: Swift.abs(a)
            case .floor: a.rounded(.down)
            case .ceil: a.rounded(.up)
            case .sign: a > 0 ? 1 : a < 0 ? -1 : 0
            case .min: values.min() ?? .nan
            case .max: values.max() ?? .nan
            }
            guard roughly, result.isFinite, function != .abs, function != .floor, function != .ceil else { return result }
            let step = Swift.max(Swift.abs(result), 1) * 2e-5
            return (result / step).rounded() * step
        }
    }

    /// A whole number or fraction written out, such as 1/3, in lowest terms.
    private var fraction: (Int, Int)? {
        switch self {
        case .number(let value, _):
            return value == value.rounded() && Swift.abs(value) < 1e6 ? (Int(value), 1) : nil
        case .negative(let a):
            return a.fraction.map { (-$0.0, $0.1) }
        case .quotient(let a, let b):
            guard case let (top, 1)? = a.fraction, case let (bottom, 1)? = b.fraction, top != 0, bottom != 0 else { return nil }
            var (m, n) = (Swift.abs(top), Swift.abs(bottom))
            while n != 0 { (m, n) = (n, m % n) }
            let sign = bottom < 0 ? -1 : 1
            return (sign * top / m, sign * bottom / m)
        default:
            return nil
        }
    }

    /// Whether `isMatch` holds for any part of the expression.
    func contains(where isMatch: (PlotExpression) -> Bool) -> Bool {
        if isMatch(self) { return true }
        switch self {
        case .number, .x, .pi, .e: return false
        case .negative(let a): return a.contains(where: isMatch)
        case .sum(let a, let b), .difference(let a, let b), .product(let a, let b), .quotient(let a, let b), .power(let a, let b):
            return a.contains(where: isMatch) || b.contains(where: isMatch)
        case .call(_, let arguments): return arguments.contains { $0.contains(where: isMatch) }
        }
    }

    var usesAngles: Bool {
        contains { if case .call(let function, _) = $0 { function.usesAngles } else { false } }
    }

    // MARK: - Writing

    /// The expression for pgfplots. Trigonometry needs `trig format plots=rad`.
    var pgf: String { written(as: .pgf) }

    /// The expression as it was understood, for people: implicit brackets and products shown.
    var reading: String { written(as: .reading) }

    private enum Style { case pgf, reading }

    /// How tightly the outermost operation binds.
    private enum Level: Int { case sum = 1, product, negative, power, atom }

    private func written(as style: Style) -> String {
        text(style, leads: true).text
    }

    /// The text, bracketed unless it binds at least as tightly as `level`. A minus sign is
    /// only left bare where it `leads`: pgfmath and people both misread it after an operator.
    private func text(_ style: Style, atLeast level: Level, leads: Bool = false) -> String {
        let own = text(style, leads: leads)
        let isBare = own.level.rawValue >= level.rawValue && (leads || !own.text.hasPrefix("-"))
        return isBare ? own.text : "(" + text(style, leads: true).text + ")"
    }

    private func text(_ style: Style, leads: Bool) -> (text: String, level: Level) {
        switch self {
        case .number(_, let text): return (text, .atom)
        case .x: return ("x", .atom)
        case .pi: return (style == .pgf ? "pi" : "π", .atom)
        case .e: return ("e", .atom)
        case .negative(let a):
            return ("-" + a.text(style, atLeast: .power), .negative)
        case .sum(let a, let b):
            return (a.text(style, atLeast: .sum, leads: leads) + " + " + b.text(style, atLeast: .product), .sum)
        case .difference(let a, let b):
            return (a.text(style, atLeast: .sum, leads: leads) + " - " + b.text(style, atLeast: .product), .sum)
        case .product(let a, let b):
            let left = a.text(style, atLeast: .product, leads: leads)
            // a*(b*c) needs no brackets, and a*(b/c) is clearer with them.
            let right = b.text(style, atLeast: .power)
            if style == .reading {
                if case .number = b {} else if let last = left.last, last.isNumber || last == "π", right.first?.isNumber != true {
                    return (left + right, .product)
                }
                return (left + "·" + right, .product)
            }
            return (left + "*" + right, .product)
        case .quotient(let a, let b):
            return (a.text(style, atLeast: .product, leads: leads) + "/" + b.text(style, atLeast: .power), .product)
        case .power(let a, let b):
            if a == .e, style == .pgf {
                return ("exp(" + b.written(as: style) + ")", .atom)
            }
            // A negative number has no fractional power to pgfmath, even where there is a
            // real one, as for the cube root.
            if style == .pgf, let (top, bottom) = b.fraction, bottom > 1, bottom % 2 == 1 {
                return Self.oddRoot(of: a, power: b.written(as: style), isEven: top % 2 == 0)
            }
            return (a.text(style, atLeast: .atom) + "^" + b.text(style, atLeast: .atom), .power)
        case .call(let function, let arguments):
            return call(function, arguments, style)
        }
    }

    private static func oddRoot(of a: PlotExpression, power: String, isEven: Bool) -> (text: String, level: Level) {
        let base = a.written(as: .pgf)
        let size = "abs(\(base))^(\(power))"
        return isEven ? (size, .power) : ("sign(\(base))*" + size, .product)
    }

    private func call(_ function: PlotFunction, _ arguments: [PlotExpression], _ style: Style) -> (text: String, level: Level) {
        let inner = arguments.map { $0.written(as: style) }
        let first = inner.first ?? ""
        if style == .reading {
            switch function {
            case .sqrt: return ("√(\(first))", .atom)
            case .abs: return ("|\(first)|", .atom)
            case .root: return ("root(\(first), \(inner[1]))", .atom)
            case .logBase: return ("log base \(inner[1]) of (\(first))", .product)
            default: return (function.rawValue + "(" + inner.joined(separator: ", ") + ")", .atom)
            }
        }
        switch function {
        case .sec: return ("1/cos(\(first))", .product)
        case .csc: return ("1/sin(\(first))", .product)
        // Not 1/tan, which has no value where the cotangent is 0.
        case .cot: return ("cos(\(first))/sin(\(first))", .product)
        case .arcsin: return ("asin(\(first))", .atom)
        case .arccos: return ("acos(\(first))", .atom)
        case .arctan: return ("atan(\(first))", .atom)
        case .log: return ("log10(\(first))", .atom)
        case .logBase: return ("ln(\(first))/ln(\(inner[1]))", .product)
        case .root:
            let power = "1/" + arguments[1].text(.pgf, atLeast: .power)
            if case let (index, 1)? = arguments[1].fraction, index % 2 != 0 {
                return Self.oddRoot(of: arguments[0], power: power, isEven: false)
            }
            return (arguments[0].text(.pgf, atLeast: .atom) + "^(\(power))", .power)
        case .min, .max:
            return (function.rawValue + "(" + inner.joined(separator: ", ") + ")", .atom)
        default:
            return (function.rawValue + "(\(first))", .atom)
        }
    }
}
