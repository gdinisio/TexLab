//
//  PlotPreview.swift
//  TexLab
//
//  External TexLab specialist
//

import SwiftUI

/// A plot drawn as pgfplots will typeset it, on white like the page in light and dark.
struct PlotPreview: View {
    var plot: Plot

    var body: some View {
        Canvas { context, size in
            PlotPainter(plot: plot, size: size).draw(in: context)
        }
        .background(.white)
        .clipShape(.rect(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6).strokeBorder(.separator)
        }
        // As wide to high as the code makes it.
        .aspectRatio(0.8 / 0.55, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Preview of the plot")
        .accessibilityValue(plot.curves.map(\.expression.reading).joined(separator: ", "))
    }
}

private struct PlotPainter {
    var plot: Plot
    /// The axes' rectangle.
    var box: CGRect

    init(plot: Plot, size: CGSize) {
        self.plot = plot
        let isBox = plot.specification.axes == .box
        // Room for the numbers outside the axes, when they're along the edge.
        let left = isBox ? 46.0 : plot.window.x.lowerBound > -0.1 * plot.window.width ? 36 : 16
        let bottom = isBox ? 40.0 : plot.window.y.lowerBound > -0.08 * plot.window.height ? 24 : 16
        box = CGRect(x: left, y: 18, width: max(size.width - left - 16, 1), height: max(size.height - 18 - bottom, 1))
    }

    private func x(_ value: Double) -> Double {
        box.minX + (value - plot.window.x.lowerBound) / plot.window.width * box.width
    }

    private func y(_ value: Double) -> Double {
        // Far outside is as good as just outside, and safe to draw.
        let share = (value - plot.window.y.lowerBound) / plot.window.height
        return box.maxY - min(max(share, -30), 30) * box.height
    }

    func draw(in context: GraphicsContext) {
        let xTicks = PlotWindow.ticks(in: plot.window.x), yTicks = PlotWindow.ticks(in: plot.window.y)
        if plot.specification.showsGrid {
            var grid = Path()
            for tick in xTicks { grid.addLines([CGPoint(x: x(tick), y: box.minY), CGPoint(x: x(tick), y: box.maxY)]) }
            for tick in yTicks { grid.addLines([CGPoint(x: box.minX, y: y(tick)), CGPoint(x: box.maxX, y: y(tick))]) }
            context.stroke(grid, with: .color(Color(white: 0.8)), lineWidth: 0.5)
        }
        drawAxes(in: context, xTicks: xTicks, yTicks: yTicks)

        var inside = context
        inside.clip(to: Path(box))
        for curve in plot.curves {
            var path = Path()
            for line in curve.lines where line.count > 1 {
                path.addLines(line.map { CGPoint(x: x($0.x), y: y($0.y)) })
            }
            inside.stroke(path, with: .color(curve.function.color.color), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        if plot.hasLegend { drawLegend(in: context) }
    }

    // MARK: - Axes

    private func drawAxes(in context: GraphicsContext, xTicks: [Double], yTicks: [Double]) {
        let black = GraphicsContext.Shading.color(.black)
        let isBox = plot.specification.axes == .box
        // Through the origin, or along the nearest edge when that's out of sight.
        let acrossY = isBox ? box.maxY : min(max(y(0), box.minY), box.maxY)
        let upX = isBox ? box.minX : min(max(x(0), box.minX), box.maxX)
        var axes = Path()
        if isBox {
            axes.addRect(box)
        } else {
            axes.addLines([CGPoint(x: box.minX, y: acrossY), CGPoint(x: box.maxX, y: acrossY)])
            axes.addLines([CGPoint(x: upX, y: box.maxY), CGPoint(x: upX, y: box.minY)])
            axes.addLines([CGPoint(x: box.maxX - 5, y: acrossY - 3), CGPoint(x: box.maxX, y: acrossY), CGPoint(x: box.maxX - 5, y: acrossY + 3)])
            axes.addLines([CGPoint(x: upX - 3, y: box.minY + 5), CGPoint(x: upX, y: box.minY), CGPoint(x: upX + 3, y: box.minY + 5)])
        }
        for tick in xTicks { axes.addLines([CGPoint(x: x(tick), y: acrossY - 2.5), CGPoint(x: x(tick), y: acrossY + 2.5)]) }
        for tick in yTicks { axes.addLines([CGPoint(x: upX - 2.5, y: y(tick)), CGPoint(x: upX + 2.5, y: y(tick))]) }
        context.stroke(axes, with: black, lineWidth: 0.75)

        let xPower = Self.power(of: xTicks), yPower = Self.power(of: yTicks)
        for tick in xTicks where isBox || abs(x(tick) - upX) > 1 {
            write(Self.number(tick, power: xPower), at: CGPoint(x: x(tick), y: acrossY + 4), anchor: .top, in: context)
        }
        for tick in yTicks where isBox || abs(y(tick) - acrossY) > 1 {
            write(Self.number(tick, power: yPower), at: CGPoint(x: upX - 5, y: y(tick)), anchor: .trailing, in: context)
        }
        // Large numbers share a power of ten.
        if xPower != 0 { write("·10\(Self.superscript(xPower))", at: CGPoint(x: box.maxX, y: min(acrossY + 16, box.maxY + 16)), anchor: .topTrailing, in: context) }
        if yPower != 0 { write("·10\(Self.superscript(yPower))", at: CGPoint(x: upX, y: box.minY - 3), anchor: .bottom, in: context) }

        let xLabel = Self.plain(plot.specification.xLabel), yLabel = Self.plain(plot.specification.yLabel)
        if isBox {
            write(xLabel, at: CGPoint(x: box.midX, y: box.maxY + 20), anchor: .top, size: 12, isName: true, in: context)
            var turned = context
            turned.translateBy(x: 8, y: box.midY)
            turned.rotate(by: .degrees(-90))
            write(yLabel, at: .zero, anchor: .center, size: 12, isName: true, in: turned)
        } else {
            write(xLabel, at: CGPoint(x: box.maxX - 2, y: acrossY - 4), anchor: .bottomTrailing, size: 12, isName: true, in: context)
            write(yLabel, at: CGPoint(x: upX + 6, y: box.minY), anchor: .topLeading, size: 12, isName: true, in: context)
        }
    }

    private func drawLegend(in context: GraphicsContext) {
        let entries = plot.curves.filter { !$0.drawing.commands.isEmpty }
            .map { ($0.function.color.color, Self.plain($0.function.legend)) }.filter { !$0.1.isEmpty }
            .map { ($0.0, context.resolve(Text($0.1).font(.system(size: 11, design: .serif)).foregroundStyle(.black))) }
        let sizes = entries.map { $0.1.measure(in: CGSize(width: box.width / 2, height: 40)) }
        let size = CGSize(width: (sizes.map(\.width).max() ?? 0) + 34, height: sizes.map(\.height).reduce(8, +))
        let corner = plot.legendCorner
        let frame = CGRect(
            x: corner == .northEast || corner == .southEast ? box.maxX - size.width - 8 : box.minX + 8,
            y: corner == .northEast || corner == .northWest ? box.minY + 8 : box.maxY - size.height - 8,
            width: size.width, height: size.height
        )
        context.fill(Path(frame), with: .color(.white))
        context.stroke(Path(frame), with: .color(.black), lineWidth: 0.75)
        var top = frame.minY + 4
        for ((color, text), size) in zip(entries, sizes) {
            var line = Path()
            line.addLines([CGPoint(x: frame.minX + 6, y: top + size.height / 2), CGPoint(x: frame.minX + 24, y: top + size.height / 2)])
            context.stroke(line, with: .color(color), lineWidth: 1.5)
            context.draw(text, in: CGRect(origin: CGPoint(x: frame.minX + 28, y: top), size: size))
            top += size.height
        }
    }

    // MARK: - Words and numbers

    private func write(_ text: String, at point: CGPoint, anchor: UnitPoint, size: Double = 10, isName: Bool = false, in context: GraphicsContext) {
        guard !text.isEmpty else { return }
        var label = Text(text).font(.system(size: size, design: text.hasPrefix("·") ? .default : .serif)).foregroundStyle(.black)
        if isName && text.count < 3 { label = label.italic() }
        context.draw(label, at: point, anchor: anchor)
    }

    /// The power of ten to take out of the numbers on an axis.
    private static func power(of ticks: [Double]) -> Int {
        guard let largest = ticks.map(abs).max(), largest > 0 else { return 0 }
        let power = Int(Foundation.log10(largest * (1 + 1e-9)).rounded(.down))
        return power >= 4 || power <= -3 ? power : 0
    }

    private static func number(_ value: Double, power: Int) -> String {
        PlotNumber.text(value / Foundation.pow(10, Double(power))).replacingOccurrences(of: "-", with: "−")
    }

    private static func superscript(_ power: Int) -> String {
        let digits: [Character: Character] = ["-": "⁻", "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹"]
        return String(String(power).map { digits[$0] ?? $0 })
    }

    /// LaTeX near enough for a small preview: without dollars, braces and backslashes.
    private static func plain(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces).filter { !"$\\{}".contains($0) }
    }
}

extension PlotColor {
    var color: Color {
        Color(.sRGB, red: components.red, green: components.green, blue: components.blue)
    }
}
