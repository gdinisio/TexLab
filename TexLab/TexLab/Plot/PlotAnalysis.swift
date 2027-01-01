//
//  PlotAnalysis.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

/// Where a function is defined, and where its graph breaks.
///
/// pgfplots joins the points it works out, so left alone it draws a vertical line through
/// each asymptote, leaves gaps at the ends of a semicircle, and stops with an error at
/// asin(2). Finding those places first lets the plot be drawn in parts that avoid them.
nonisolated struct PlotAnalysis: Sendable {
    /// Part of the x range where the function is defined, without jumps.
    struct Stretch: Sendable {
        var start: Double
        var end: Double
        /// Whether the function runs off to infinity at that end.
        var isUnboundedAtStart = false
        var isUnboundedAtEnd = false
        /// Asymptotes inside it, where the function is defined on both sides.
        var poles: [Double] = []
    }

    let function: @Sendable (Double) -> Double
    let range: ClosedRange<Double>
    private(set) var stretches: [Stretch] = []
    /// Values spread evenly over the range, where there are any.
    private(set) var values: [Double] = []
    /// The middle 80% of the values: what the graph looks like away from its asymptotes.
    private(set) var typical: ClosedRange<Double> = 0...0

    private var width: Double { range.upperBound - range.lowerBound }

    private enum Break {
        case pole(Double)
        /// Defined up to the first place and again from the second.
        case gap(Double, Double)
    }

    init(_ range: ClosedRange<Double>, _ function: @escaping @Sendable (Double) -> Double) {
        self.function = function
        self.range = range
        let count = 1200
        let xs = (0...count).map { $0 == count ? range.upperBound : range.lowerBound + width * Double($0) / Double(count) }
        let ys = xs.map(function)
        values = ys.filter(\.isFinite)
        guard !values.isEmpty else { return }
        let sorted = values.sorted()
        typical = sorted[sorted.count / 10]...sorted[sorted.count - 1 - sorted.count / 10]
        // Jumps too small to see aren't worth breaking a line for.
        let visible = 1e-4 * max(typical.upperBound - typical.lowerBound, 1e-9 * max(abs(typical.lowerBound), 1e-300))

        var breaks: [Break] = []
        var i = 0
        // Undefined at the start.
        var start = range.lowerBound
        if !ys[0].isFinite {
            guard let first = ys.firstIndex(where: \.isFinite) else { return }
            start = edge(defined: xs[first], undefined: xs[first - 1])
            i = first
        }
        var end = range.upperBound
        while i < count {
            if !ys[i + 1].isFinite {
                let left = edge(defined: xs[i], undefined: xs[i + 1])
                guard let next = ys[(i + 1)...].firstIndex(where: \.isFinite) else {
                    end = left
                    break
                }
                breaks += breakAround(left, edge(defined: xs[next], undefined: xs[next - 1]), visible: visible)
                i = next
                continue
            }
            let change = abs(ys[i + 1] - ys[i])
            let before = i > 0 && ys[i - 1].isFinite ? abs(ys[i] - ys[i - 1]) : .infinity
            let after = i + 2 <= count && ys[i + 2].isFinite ? abs(ys[i + 2] - ys[i + 1]) : .infinity
            var isBroken = false
            if change > visible, change > 2 * min(before, after) || (before.isInfinite && after.isInfinite) {
                if let place = jump(from: xs[i], to: xs[i + 1], visible: visible) {
                    breaks.append(place)
                    isBroken = true
                }
            }
            // An asymptote with the same sign on both sides, such as 1/x², shows as a peak.
            if !isBroken, i > 0, ys[i - 1].isFinite, abs(ys[i]) > abs(ys[i - 1]), abs(ys[i]) >= abs(ys[i + 1]) {
                let peak = peak(from: xs[i - 1], to: xs[min(i + 2, count)])
                if peak > xs[i - 1], peak < xs[min(i + 2, count)], isUnbounded(at: peak, side: -1), isUnbounded(at: peak, side: 1) {
                    breaks.append(.pole(peak))
                }
            }
            i += 1
        }

        var stretch = Stretch(start: start, end: end)
        stretch.isUnboundedAtStart = start > range.lowerBound && isUnbounded(at: start, side: 1)
        func finish(at place: Double) {
            stretch.end = place
            stretch.isUnboundedAtEnd = place < range.upperBound && isUnbounded(at: place, side: -1)
            // An asymptote at the very end of the range, as tan x has at π/2.
            if let pole = stretch.poles.first, pole - stretch.start < 1e-6 * width {
                stretch.poles.removeFirst()
                stretch.isUnboundedAtStart = true
            }
            if let pole = stretch.poles.last, stretch.end - pole < 1e-6 * width {
                stretch.poles.removeLast()
                stretch.isUnboundedAtEnd = true
            }
            if stretch.end > stretch.start { stretches.append(stretch) }
        }
        for place in breaks {
            switch place {
            case .pole(let x):
                if x - (stretch.poles.last ?? -.infinity) > 1e-6 * width { stretch.poles.append(x) }
            case .gap(let left, let right):
                finish(at: left)
                stretch = Stretch(start: right, end: end)
                stretch.isUnboundedAtStart = isUnbounded(at: right, side: 1)
            }
        }
        finish(at: end)
    }

    /// Whether the graph has an asymptote.
    var isUnbounded: Bool {
        stretches.contains { !$0.poles.isEmpty || $0.isUnboundedAtStart || $0.isUnboundedAtEnd }
    }

    // MARK: - Finding breaks

    /// The last place from `defined` towards `undefined` with a value.
    private func edge(defined: Double, undefined: Double) -> Double {
        var (inside, outside) = (defined, undefined)
        for _ in 0..<100 {
            let middle = (inside + outside) / 2
            if middle == inside || middle == outside { break }
            if function(middle).isFinite { inside = middle } else { outside = middle }
        }
        return inside
    }

    /// What a stretch without values means: a real gap, an asymptote, or a single missing
    /// point such as sin(x)/x at 0, which the graph passes over.
    private func breakAround(_ left: Double, _ right: Double, visible: Double) -> [Break] {
        guard right - left < 1e-7 * width else { return [.gap(left, right)] }
        let middle = (left + right) / 2
        let isPole = (isUnbounded(at: middle, side: -1), isUnbounded(at: middle, side: 1))
        switch isPole {
        case (true, true): return [.pole(middle)]
        case (false, false):
            let before = function(middle - 1e-5 * width), after = function(middle + 1e-5 * width)
            // Either side of a point, a graph moves a little; a jump is far more.
            let usual = max(visible, abs(function(middle + 2e-5 * width) - after) * 8)
            return abs(after - before) <= usual ? [] : [.gap(middle, middle)]
        default: return [.gap(left, right)]
        }
    }

    /// The jump or asymptote between two places, or nil if the graph is only steep.
    private func jump(from a: Double, to b: Double, visible: Double) -> Break? {
        var (a, b) = (a, b)
        var (ya, yb) = (function(a), function(b))
        let first = abs(yb - ya)
        var change = first
        for step in 0..<80 {
            let middle = (a + b) / 2
            if middle == a || middle == b { break }
            let y = function(middle)
            guard y.isFinite else { break }
            if abs(y - ya) >= abs(yb - y) { (b, yb) = (middle, y) } else { (a, ya) = (middle, y) }
            change = abs(yb - ya)
            // Close enough to tell, before rounding errors can look like a jump.
            if step == 14, change < 0.2 * first || change < visible { return nil }
        }
        let middle = (a + b) / 2
        switch (isUnbounded(at: middle, side: -1), isUnbounded(at: middle, side: 1)) {
        case (true, true): return .pole(middle)
        case (false, false): return change > visible ? .gap(a, b) : nil
        default: return .gap(a, b)
        }
    }

    /// Where |f| is largest.
    private func peak(from a: Double, to b: Double) -> Double {
        func size(_ x: Double) -> Double {
            let y = abs(function(x))
            return y.isNaN ? .infinity : y
        }
        var (a, b) = (a, b)
        for _ in 0..<80 {
            let third = (b - a) / 3
            if size(a + third) < size(b - third) { a += third } else { b -= third }
        }
        return (a + b) / 2
    }

    /// Whether |f| keeps growing towards `x`, rather than settling.
    private func isUnbounded(at x: Double, side: Double) -> Bool {
        func size(_ distance: Double) -> Double { abs(function(x + side * distance * width)) }
        let (far, near, nearest) = (size(1e-3), size(1e-5), size(1e-7))
        guard nearest.isFinite else { return !nearest.isNaN && near > 1 }
        guard far.isFinite, near.isFinite else { return false }
        // Growth in the last few digits is only rounding.
        return near > far && nearest - near > 0.5 * (near - far) && nearest - near > 1e-3 * near
    }
}

/// A rectangle of the plane: what the axes show.
nonisolated struct PlotWindow: Equatable, Sendable {
    var x: ClosedRange<Double>
    var y: ClosedRange<Double>

    var width: Double { x.upperBound - x.lowerBound }
    var height: Double { y.upperBound - y.lowerBound }

    /// The heights shown, and a share of them more above and below.
    func y(widenedBy share: Double) -> ClosedRange<Double> {
        y.lowerBound - share * height...y.upperBound + share * height
    }

    /// A y range that shows every graph, or for one with asymptotes, its middle part.
    /// `low` and `high` are the ends already chosen.
    static func yRange(for graphs: [PlotAnalysis], low: Double?, high: Double?) -> ClosedRange<Double> {
        var lower = Double.infinity, upper = -Double.infinity
        for graph in graphs where !graph.values.isEmpty {
            var (least, most) = (graph.values.min()!, graph.values.max()!)
            if graph.isUnbounded {
                let typical = graph.typical
                let margin = typical.upperBound > typical.lowerBound
                    ? 0.6 * (typical.upperBound - typical.lowerBound) : max(abs(typical.lowerBound), 1)
                least = max(least, typical.lowerBound - margin)
                most = min(most, typical.upperBound + margin)
            }
            (lower, upper) = (min(lower, least), max(upper, most))
        }
        if lower > upper { (lower, upper) = (-4.5, 4.5) }
        // Show the x axis if it's nearly in sight anyway.
        if lower > 0, lower < upper - lower { lower = 0 }
        if upper < 0, -upper < upper - lower { upper = 0 }
        lower = low ?? lower
        upper = high ?? upper
        if upper - lower <= 1e-9 * max(abs(upper), abs(lower)) {
            let margin = max(abs(upper), 1)
            if high == nil { upper = lower + margin }
            if low == nil { lower = upper - (high == nil ? 2 : 1) * margin }
        }
        // A little room, ending at a round number.
        let margin = 0.04 * (upper - lower)
        let step = niceStep(upper - lower, parts: 5) / 2
        return (low ?? ((lower - margin) / step).rounded(.down) * step)...(high ?? ((upper + margin) / step).rounded(.up) * step)
    }

    /// 1, 2 or 5 times a power of ten, dividing `length` into about `parts`.
    static func niceStep(_ length: Double, parts: Double) -> Double {
        let rough = length / parts
        guard rough > 0, rough.isFinite else { return 1 }
        let power = Foundation.pow(10, Foundation.log10(rough).rounded(.down))
        let lead = rough / power
        return power * (lead < 1.5 ? 1 : lead < 3.5 ? 2 : lead < 7.5 ? 5 : 10)
    }

    /// Where the numbers go along an axis.
    static func ticks(in range: ClosedRange<Double>) -> [Double] {
        let step = niceStep(range.upperBound - range.lowerBound, parts: 5)
        let first = (range.lowerBound / step - 1e-9).rounded(.up), last = (range.upperBound / step + 1e-9).rounded(.down)
        guard last >= first, last - first < 50 else { return [] }
        return stride(from: first, through: last, by: 1).map { $0 == 0 ? 0 : $0 * step }
    }
}

/// One `\addplot`.
nonisolated struct PlotCommand: Equatable, Sendable {
    /// nil for the whole x range.
    var domain: ClosedRange<Double>?
    var samples: Int
    /// Values outside are left out, which breaks the line at asymptotes.
    var limits: ClosedRange<Double>?
}

/// How to draw one function in a window: here, and with pgfplots.
nonisolated struct PlotDrawing: Sendable {
    /// Parts of the x range over which the graph is one unbroken line, inside the window or
    /// not far outside it.
    private(set) var branches: [ClosedRange<Double>] = []
    private(set) var commands: [PlotCommand] = []
    /// Whether the graph breaks in too many places to draw them all.
    private(set) var isIncomplete = false

    private let analysis: PlotAnalysis
    private let window: PlotWindow
    private let roughly: @Sendable (Double) -> Double

    /// More branches than this can't be told apart anyway.
    private static let mostBranches = 60

    /// `roughly` is the function as TeX's arithmetic gives it.
    init(_ analysis: PlotAnalysis, in window: PlotWindow, roughly: @escaping @Sendable (Double) -> Double) {
        self.analysis = analysis
        self.window = window
        self.roughly = roughly
        for stretch in analysis.stretches {
            guard let whole = trimmed(stretch) else { continue }
            let parts = self.parts(of: stretch)
            guard !parts.isEmpty else { continue }
            branches += parts
            if stretch.poles.isEmpty && !leavesFarBehind(whole) {
                commands.append(PlotCommand(domain: domain(whole), samples: samples(over: whole).count))
            } else if let command = limitedCommand(over: whole, poles: stretch.poles) {
                commands.append(command)
            } else {
                commands += parts.map { PlotCommand(domain: domain($0), samples: samples(over: $0).count) }
            }
        }
        if commands.count > Self.mostBranches || branches.count > 400 {
            isIncomplete = true
            commands = Array(commands.prefix(Self.mostBranches))
            branches = Array(branches.prefix(400))
        }
    }

    /// Points along `branch` close enough to look smooth, with more towards its ends, where
    /// graphs such as √x are steepest.
    func points(along branch: ClosedRange<Double>, count: Int = 500) -> [(x: Double, y: Double)] {
        let width = branch.upperBound - branch.lowerBound
        return (0...count).compactMap { i in
            let t = Double(i) / Double(count)
            let eased = count > 2 ? 0.5 * t + 0.5 * (1 - Foundation.cos(.pi * t)) / 2 : t
            let x = i == count ? branch.upperBound : branch.lowerBound + width * eased
            let y = analysis.function(x)
            return y.isFinite ? (x, y) : nil
        }
    }

    // MARK: - Ends

    private func domain(_ part: ClosedRange<Double>) -> ClosedRange<Double>? {
        part == window.x ? nil : part
    }

    /// The stretch without the ends that run off out of sight.
    private func trimmed(_ stretch: PlotAnalysis.Stretch) -> ClosedRange<Double>? {
        let start = end(stretch.start, towards: 1, isUnbounded: stretch.isUnboundedAtStart, limit: stretch.poles.first ?? stretch.end)
        let end = end(stretch.end, towards: -1, isUnbounded: stretch.isUnboundedAtEnd, limit: stretch.poles.last ?? stretch.start)
        guard let start, let end, start < end else { return nil }
        return start...end
    }

    /// Where a plot can start (`side` 1) or end (-1): the end of a stretch, rounded to a few
    /// decimals without leaving it, or the place it comes into sight.
    private func end(_ x: Double, towards side: Double, isUnbounded: Bool, limit: Double) -> Double? {
        let isRangeEnd = x == (side > 0 ? window.x.lowerBound : window.x.upperBound)
        if isRangeEnd && !isUnbounded && analysis.function(x).isFinite { return x }
        guard isUnbounded else {
            // Exactly the end if it's a round number there, such as 1 for √(1 - x²).
            let fine = Self.step(window.width, places: 6)
            let nearest = Self.clean((x / fine).rounded() * fine)
            if abs(nearest - x) < 1e-6 * fine, isSameBranch(nearest, as: x + side * 1e-3 * fine) { return nearest }
            let inside = Self.clean((x / fine).rounded(side > 0 ? .up : .down) * fine)
            if abs(inside - x) > 1e-6 * fine, isSameBranch(inside, as: inside + side * 1e-3 * fine) { return inside }
            // The far side of a jump: a hair before it.
            return Self.clean(nearest + side * fine)
        }
        let limits = window.y(widenedBy: 0.3)
        // Outwards from the asymptote until the graph is in sight.
        var hidden = x
        var distance = 1e-9 * window.width
        while distance < abs(limit - x) {
            let place = x + side * distance
            if limits.contains(analysis.function(place)) {
                var seen = place
                for _ in 0..<50 {
                    let middle = (hidden + seen) / 2
                    if limits.contains(analysis.function(middle)) { seen = middle } else { hidden = middle }
                }
                let step = Self.step(Swift.min(window.width, max(abs(seen - x) * 10, 1e-4 * window.width)), places: 4)
                let rounded = (seen / step).rounded(side > 0 ? .up : .down) * step
                return Self.clean(rounded)
            }
            hidden = place
            distance *= 1.1
        }
        return nil
    }

    private func isSameBranch(_ x: Double, as other: Double) -> Bool {
        let (a, b) = (analysis.function(x), analysis.function(other))
        return a.isFinite && b.isFinite && abs(a - b) < 0.01 * window.height
    }

    /// A power of ten `places` places below `length`.
    private static func step(_ length: Double, places: Double) -> Double {
        Foundation.pow(10, Foundation.log10(length).rounded(.up) - places)
    }

    /// As it reads back from the few digits it is written with.
    private static func clean(_ value: Double) -> Double { Double(PlotNumber.text(value)) ?? value }

    /// Whether the graph goes so far out of sight that TeX can't work out the place.
    private func leavesFarBehind(_ part: ClosedRange<Double>) -> Bool {
        let limits = window.y(widenedBy: 20)
        return points(along: part, count: 400).contains { !limits.contains($0.y) }
            || !analysis.function(part.lowerBound).isFinite || !analysis.function(part.upperBound).isFinite
    }

    // MARK: - Branches

    /// The unbroken parts of a stretch that are in sight.
    private func parts(of stretch: PlotAnalysis.Stretch) -> [ClosedRange<Double>] {
        let edges = [stretch.start] + stretch.poles + [stretch.end]
        var parts: [ClosedRange<Double>] = []
        for (i, pair) in zip(edges, edges.dropFirst()).enumerated() {
            let piece = PlotAnalysis.Stretch(
                start: pair.0, end: pair.1,
                isUnboundedAtStart: i > 0 || stretch.isUnboundedAtStart,
                isUnboundedAtEnd: i < stretch.poles.count || stretch.isUnboundedAtEnd
            )
            guard let part = trimmed(piece) else { continue }
            parts += leavesFarBehind(part) ? visibleRuns(of: part) : [part]
        }
        return parts
    }

    /// Where a graph that leaves the window by a long way is in sight.
    private func visibleRuns(of part: ClosedRange<Double>) -> [ClosedRange<Double>] {
        let limits = window.y(widenedBy: 0.3)
        let count = 1200
        let width = part.upperBound - part.lowerBound
        func isSeen(_ x: Double) -> Bool { limits.contains(analysis.function(x)) }
        func crossing(seen: Double, hidden: Double) -> Double {
            var (seen, hidden) = (seen, hidden)
            for _ in 0..<50 {
                let middle = (seen + hidden) / 2
                if isSeen(middle) { seen = middle } else { hidden = middle }
            }
            let step = Self.step(window.width, places: 4)
            let rounded = (seen / step).rounded(seen < hidden ? .down : .up) * step
            return part.contains(rounded) && isSeen(rounded) ? Self.clean(rounded) : seen
        }
        var runs: [ClosedRange<Double>] = []
        var start: Double?
        var last = part.lowerBound
        for i in 0...count {
            let x = i == count ? part.upperBound : part.lowerBound + width * Double(i) / Double(count)
            if isSeen(x) {
                if start == nil { start = i == 0 ? x : crossing(seen: x, hidden: last) }
            } else if let from = start {
                let to = crossing(seen: last, hidden: x)
                if from < to { runs.append(from...to) }
                start = nil
            }
            last = x
        }
        if let start, start < part.upperBound { runs.append(start...part.upperBound) }
        return runs
    }

    // MARK: - Samples

    /// As far as the line may stray from the graph, as a share of the plot's height.
    private static let tolerance = 0.0012
    /// Odd first: with a symmetric range they include the middle, where a corner often is.
    /// The even ones miss it, as 1/x and sin(x)/x need.
    private static let counts = [51, 50, 101, 100, 201, 200, 401, 400, 801, 800, 1601, 1600]

    private static func places(_ count: Int, over part: ClosedRange<Double>) -> [Double] {
        let width = part.upperBound - part.lowerBound
        return (0..<count).map { $0 == count - 1 ? part.upperBound : part.lowerBound + width * Double($0) / Double(count - 1) }
    }

    /// The fewest samples that look smooth, and how far off they are.
    private func samples(over part: ClosedRange<Double>) -> (count: Int, error: Double) {
        if error(of: 2, over: part, limits: nil) < 1e-7, isStraight(part) { return (2, 0) }
        // If none do, as for sin(1/x), the closest of those with enough to show its shape.
        var best = (count: 400, error: Double.infinity)
        for count in Self.counts {
            let error = error(of: count, over: part, limits: nil)
            if error < Self.tolerance { return (count, error) }
            if count >= 400, error < best.error { best = (count, error) }
        }
        return best
    }

    private func isStraight(_ part: ClosedRange<Double>) -> Bool {
        let (a, b) = (part.lowerBound, part.upperBound)
        let (ya, yb) = (analysis.function(a), analysis.function(b))
        return Self.places(40, over: part).allSatisfy { x in
            abs(analysis.function(x) - (ya + (yb - ya) * (x - a) / (b - a))) < 1e-7 * window.height
        }
    }

    /// A single plot over a stretch with asymptotes, leaving out the values beyond some
    /// limits, if there are limits and samples with which it breaks at each of them. That is
    /// easier to read and change than a plot for each branch.
    private func limitedCommand(over part: ClosedRange<Double>, poles: [Double]) -> PlotCommand? {
        // A little rougher is fine where the line is nearly upright.
        for (share, tolerance) in [1.0, 2, 0.5, 0.25].flatMap({ [($0, Self.tolerance * 1.5)] }) + [(1, 0.006), (2, 0.006), (0.5, 0.006)] {
            let wide = window.y(widenedBy: share)
            let step = Self.step(wide.upperBound - wide.lowerBound, places: 1) / 2
            let low = (wide.lowerBound / step).rounded(.down) * step, high = (wide.upperBound / step).rounded(.up) * step
            let limits = Self.clean(low)...Self.clean(high)
            for count in [101, 100, 201, 200, 401, 400, 801, 800] where breaks(count, over: part, at: poles, limits: limits) {
                if error(of: count, over: part, limits: limits) < tolerance {
                    return PlotCommand(domain: domain(part), samples: count, limits: limits)
                }
            }
        }
        return nil
    }

    /// Whether the samples kept within `limits` leave a gap at each pole, and reach the edge
    /// of the window wherever the graph leaves it.
    private func breaks(_ count: Int, over part: ClosedRange<Double>, at poles: [Double], limits: ClosedRange<Double>) -> Bool {
        let xs = Self.places(count, over: part)
        let step = xs[1] - xs[0]
        // TeX's numbers are rough, so a value almost outside might be either.
        let margin = 0.02 * (limits.upperBound - limits.lowerBound)
        let surely = limits.lowerBound + margin...limits.upperBound - margin
        let maybe = limits.lowerBound - margin...limits.upperBound + margin
        for pole in poles {
            let i = Int(((pole - xs[0]) / step).rounded(.down))
            guard i >= 0, i + 1 < count else { return false }
            if maybe.contains(analysis.function(xs[i])) && maybe.contains(analysis.function(xs[i + 1])) { return false }
        }
        let edge = window.y(widenedBy: 0.005)
        let ys = xs.map(analysis.function)
        for (a, b) in zip(ys, ys.dropFirst()) where surely.contains(a) != surely.contains(b) {
            if edge.contains(surely.contains(a) ? a : b) { return false }
        }
        return true
    }

    /// How far the line through `count` samples strays from the graph, in plot heights.
    /// Infinite if a sample falls where there is no value.
    private func error(of count: Int, over part: ClosedRange<Double>, limits: ClosedRange<Double>?) -> Double {
        // pgfplots' axes are about 1.5 times as wide as high.
        let across = 1.5 / window.width, up = 1 / window.height
        let edge = window.y(widenedBy: 0.02)
        let kept = limits ?? -Double.infinity...Double.infinity
        let xs = Self.places(count, over: part)
        let hair = 1e-9 * window.width
        var worst = 0.0
        var previous: (x: Double, y: Double)?
        for (i, x) in xs.enumerated() {
            // TeX adds up the steps, so it can land on a missing point we'd just miss.
            let round = (x / hair).rounded() * hair
            let y = analysis.function(x)
            guard y.isFinite, i == 0 || i == count - 1 || analysis.function(round).isFinite else {
                if limits != nil && !y.isNaN { previous = nil; continue }
                return .infinity
            }
            if edge.contains(y) {
                let rough = roughly(x)
                guard rough.isFinite else { return .infinity }
                worst = max(worst, abs(rough - y) * up / 2)
            }
            defer { previous = kept.contains(y) ? (x, y) : nil }
            guard let last = previous, kept.contains(y) else { continue }
            let run = (x - last.x) * across, rise = (y - last.y) * up
            let length = (run * run + rise * rise).squareRoot()
            for share in [0.25, 0.5, 0.75] {
                let between = last.x + (x - last.x) * share
                let value = analysis.function(between)
                guard value.isFinite, edge.contains(value) else { continue }
                let (dx, dy) = ((between - last.x) * across, (value - last.y) * up)
                worst = max(worst, abs(run * dy - rise * dx) / length)
            }
        }
        return worst
    }
}

/// Numbers as TeX reads them, whatever the Mac's language writes.
nonisolated enum PlotNumber {
    /// Up to six digits, always with a decimal point.
    static func text(_ value: Double) -> String {
        var text = String(format: "%.6g", value)
        // 0.0000018 rather than 1.8e-06.
        if text.contains("e-"), abs(value) >= 1e-7 {
            text = String(format: "%.11f", value)
            while text.hasSuffix("0") { text.removeLast() }
        }
        return text == "-0" ? "0" : text
    }
}
