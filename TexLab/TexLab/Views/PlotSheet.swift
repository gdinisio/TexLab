//
//  PlotSheet.swift
//  TexLab
//
//  External TexLab specialist
//

import AppKit
import SwiftUI

/// Insert ▸ Plot…: type functions as you'd write them, see the plot as you type, and get
/// pgfplots code.
struct PlotSheet: View {
    var session: DocumentSession

    @Environment(\.dismiss) private var dismiss
    @State private var specification: PlotSpecification
    @State private var plot: Plot
    /// The last plot without mistakes, which stays in the preview while a function is half
    /// typed instead of coming and going with every key.
    @State private var shownPlot: Plot
    @FocusState private var focus: Plot.Field?

    /// How decimals are typed on this Mac. The code always has a point.
    private static let decimalComma = Locale.current.decimalSeparator == ","

    init(session: DocumentSession, specification: PlotSpecification? = nil) {
        self.session = session
        var start = specification ?? PlotSpecification()
        if start.label.isEmpty { start.label = session.unusedPlotLabel }
        _specification = State(initialValue: start)
        let plot = Plot(start, decimalComma: Self.decimalComma)
        _plot = State(initialValue: plot)
        _shownPlot = State(initialValue: plot)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Form {
                    functions
                    axes
                    figure
                }
                .formStyle(.grouped)
                .frame(width: 400)
                Divider()
                preview
            }
            Divider()
            footer
        }
        .frame(width: 820, height: 560)
        .navigationTitle("Insert Plot")
        .onChange(of: specification) { _, specification in
            plot = Plot(specification, decimalComma: Self.decimalComma)
            if plot.isReadable { shownPlot = plot }
        }
        .onAppear { focus = specification.functions.first.map { .function($0.id) } }
    }

    // MARK: - Fields

    private var functions: some View {
        Section {
            ForEach($specification.functions) { $function in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        colorMenu($function.color)
                        field("Function of x", text: $function.text, prompt: "x^2 - 3x + 1", .function(function.id))
                            .fontDesign(.monospaced)
                        field("Name in the legend", text: $function.legend, prompt: "Legend", .legend(function.id))
                            .frame(width: 96)
                        Button("Remove Function", systemImage: "minus.circle") {
                            specification.functions.removeAll { $0.id == function.id }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .disabled(specification.functions.count == 1)
                        .help("Remove this function")
                    }
                    notes(for: function)
                }
            }
            Button("Add Function", systemImage: "plus") {
                let function = PlotSpecification.Function(color: specification.unusedColor)
                specification.functions.append(function)
                focus = .function(function.id)
            }
            .buttonStyle(.borderless)
            .disabled(specification.functions.count >= 12)
        } header: {
            Text("Functions of x")
        } footer: {
            Text("Write them as you would by hand: 2sin x, e^(-x^2), |x|, sqrt(1-x^2), or LaTeX such as \\frac{1}{x}. Angles are in radians, and log is to base 10.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// What is wrong with a function, or how it was read when that isn't just as typed.
    @ViewBuilder
    private func notes(for function: PlotSpecification.Function) -> some View {
        if let problem = plot.problems[.function(function.id)] {
            ProblemNote(text: function.text, problem: problem)
        } else if let remark = plot.remarks[function.id] {
            Label(remark, systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if let curve = plot.curves.first(where: { $0.function.id == function.id }) {
            let reading = curve.expression.reading
            if reading.filter({ !$0.isWhitespace }) != function.text.filter({ !$0.isWhitespace }) {
                Text("Read as \(reading)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        if let problem = plot.problems[.legend(function.id)] {
            ProblemNote(text: function.legend, problem: problem)
        }
    }

    private func colorMenu(_ color: Binding<PlotColor>) -> some View {
        Menu {
            Picker("Colour", selection: color) {
                ForEach(PlotColor.allCases) { choice in
                    Label {
                        Text(choice.title)
                    } icon: {
                        Image(nsImage: Self.swatch(choice))
                    }
                    .tag(choice)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Image(nsImage: Self.swatch(color.wrappedValue))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Line colour: \(color.wrappedValue.title)")
        .accessibilityLabel("Line colour")
        .accessibilityValue(color.wrappedValue.title)
    }

    /// Drawn as a picture: menus show symbols in one colour.
    private static func swatch(_ color: PlotColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            let (red, green, blue) = color.components
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            NSColor(srgbRed: red, green: green, blue: blue, alpha: 1).setFill()
            circle.fill()
            NSColor.tertiaryLabelColor.setStroke()
            circle.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }

    private var axes: some View {
        Section("Axes") {
            range("x from", $specification.xLow, $specification.xHigh, .xLow, .xHigh, prompts: ("-5", "5"))
            range("y from", $specification.yLow, $specification.yHigh, .yLow, .yHigh, prompts: (automatic(\.lowerBound), automatic(\.upperBound)))
            LabeledContent("Labels") {
                HStack {
                    field("x axis label", text: $specification.xLabel, prompt: "x", .xLabel)
                    field("y axis label", text: $specification.yLabel, prompt: "y", .yLabel)
                }
            }
            problem(.xLabel, specification.xLabel)
            problem(.yLabel, specification.yLabel)
            Picker("Style", selection: $specification.axes) {
                Text("Through the Origin").tag(PlotSpecification.Axes.origin)
                Text("Boxed").tag(PlotSpecification.Axes.box)
            }
            .pickerStyle(.segmented)
            Toggle("Grid", isOn: $specification.showsGrid)
        }
    }

    /// The y range chosen for the functions, as the prompt of an empty field.
    private func automatic(_ end: KeyPath<ClosedRange<Double>, Double>) -> String {
        String(localized: "Auto (\(PlotNumber.text(plot.window.y[keyPath: end])))")
    }

    @ViewBuilder
    private func range(
        _ title: LocalizedStringKey, _ low: Binding<String>, _ high: Binding<String>,
        _ lowField: Plot.Field, _ highField: Plot.Field, prompts: (String, String)
    ) -> some View {
        LabeledContent(title) {
            HStack {
                field("Start", text: low, prompt: prompts.0, lowField)
                Text("to")
                field("End", text: high, prompt: prompts.1, highField)
            }
        }
        problem(lowField, low.wrappedValue)
        problem(highField, high.wrappedValue)
    }

    @ViewBuilder
    private var figure: some View {
        Section {
            Toggle("Numbered figure with caption", isOn: $specification.isFigure)
            if specification.isFigure {
                LabeledContent("Caption") {
                    field("Caption", text: $specification.caption, prompt: String(localized: "Write it later"), .caption)
                }
                problem(.caption, specification.caption)
                LabeledContent("Label") {
                    field("Label", text: $specification.label, prompt: String(localized: "None"), .label)
                }
                problem(.label, specification.label)
            }
        }
    }

    private func field(_ title: LocalizedStringKey, text: Binding<String>, prompt: String, _ field: Plot.Field) -> some View {
        TextField(title, text: text, prompt: Text(verbatim: prompt))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.leading)
            .autocorrectionDisabled()
            .focused($focus, equals: field)
            .accessibilityLabel(title)
    }

    @ViewBuilder
    private func problem(_ field: Plot.Field, _ text: String) -> some View {
        if let problem = plot.problems[field] {
            ProblemNote(text: text, problem: problem)
        }
    }

    // MARK: - Preview

    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            PlotPreview(plot: shownPlot)
                .layoutPriority(1)
                .opacity(plot.isReadable ? 1 : 0.5)
                .overlay {
                    if plot.curves.isEmpty && plot.isReadable {
                        Text("Type a function to see it here")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.regularMaterial, in: .capsule)
                    }
                }
            Text("LaTeX to insert")
                .font(.headline)
                .opacity(plot.canInsert ? 1 : 0)
                .accessibilityHidden(!plot.canInsert)
            ScrollView([.horizontal, .vertical]) {
                Text(plot.canInsert ? plot.tikzPicture.replacingOccurrences(of: "\t", with: "  ") : " ")
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            Text("pgfplots, the package this needs, is added to the preamble if it isn't there.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Insert") {
                session.insertPlot(plot)
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!plot.canInsert)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

/// What is wrong with something typed, and the text again with the place marked.
private struct ProblemNote: View {
    var text: String
    var problem: PlotSyntaxError

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(problem.message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            if !text.allSatisfy(\.isWhitespace) {
                Text(marked)
                    .fontDesign(.monospaced)
                    .lineLimit(2)
            }
        }
        .font(.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(problem.message)
    }

    private var marked: AttributedString {
        let characters = Array(text)
        let start = min(problem.range.lowerBound, characters.count)
        let end = min(max(problem.range.upperBound, start), characters.count)
        // Something missing has no characters of its own to mark.
        var wrong = AttributedString(start == end ? "\u{a0}\u{a0}" : String(characters[start..<end]))
        wrong.foregroundColor = .red
        wrong.backgroundColor = .red.opacity(0.15)
        wrong.underlineStyle = .single
        return AttributedString(String(characters[..<start])) + wrong + AttributedString(String(characters[end...]))
    }
}
