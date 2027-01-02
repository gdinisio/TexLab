//
//  SetupPageView.swift
//  TexLab
//
//  External TexLab specialist
//

import AppKit
import SwiftUI

/// How the pages look, with a drawing of one that follows each choice.
struct SetupPageView: View {
    var session: DocumentSession
    var model: DocumentSetupModel

    @State private var isWide = false
    @State private var ownMargins = false

    private var page: PageSetup { model.page }

    var body: some View {
        let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            if !isWide { drawing.frame(height: 190).padding(.top, 12) }
            form
            if isWide { drawing.frame(width: 210, height: 290).padding(.top, 24).padding(.trailing, 20) }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width > 680 } action: { isWide = $0 }
    }

    private var drawing: some View {
        PageDrawing(page: page)
    }

    private var form: some View {
        Form {
            if !page.otherFiles.isEmpty {
                Label("\(page.otherFiles.formatted(.list(type: .and))) is part of this preamble too. What it sets isn’t shown here.", systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if page.isSlides {
                Section {
                    Text("These are slides, so their theme sets the page, its margins, headers and links.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("Paper") {
                    paperRows
                    marginRows
                }
            }
            Section("Text") {
                fontRow
                reading(page.textSize, "Text size", "The size of ordinary text. Headings follow it.") { value in
                    Picker(selection: binding(value ?? "", String(localized: "Text Size")) { $0.setTextSize($1) }) {
                        if value == nil { Text(page.isSlides ? "Usual (11 pt)" : "Usual (10 pt)").tag("") }
                        ForEach(page.textSizes + (value.map { page.textSizes.contains($0) ? [] : [$0] } ?? []), id: \.self) { Text(verbatim: $0.replacingOccurrences(of: "pt", with: " pt")).tag($0) }
                    } label: { SetupLabel(title: "Text size", explanation: "The size of ordinary text. Headings follow it.") }
                }
                if !page.isSlides {
                    spacingRow
                    reading(page.paragraphs, "New paragraphs", "How you can tell where one starts.") { value in
                        Picker(selection: binding(value ?? .indent, String(localized: "Paragraphs")) { $0.setParagraphs($1) }) {
                            Text("Start with an indent").tag(ParagraphStyle.indent)
                            Text("Have a space above").tag(ParagraphStyle.space)
                        } label: { SetupLabel(title: "New paragraphs", explanation: "How you can tell where one starts.") }
                    }
                }
                languageRow
            }
            if !page.isSlides { runningSection }
            if !page.isSlides { linkSection }
        }
        .formStyle(.grouped)
    }

    // MARK: - Rows

    /// A control for a setting that can be read, or who sets it when it can't.
    @ViewBuilder
    private func reading<Value: Hashable & Sendable>(_ reading: SetupReading<Value>, _ title: LocalizedStringKey, _ explanation: LocalizedStringKey, @ViewBuilder control: (Value?) -> some View) -> some View {
        if case .unclear(let reason, let range) = reading {
            LabeledContent { SetupUnclear(session: session, reason: reason, range: range) } label: { SetupLabel(title: title, explanation: explanation) }
        } else {
            control(reading.value)
        }
    }

    private func binding<Value: Hashable>(_ value: Value, _ name: String, _ set: @escaping (inout PreambleDraft, Value) -> Bool) -> Binding<Value> {
        Binding(get: { value }, set: { new in
            guard new != value, (new as? String) != "" else { return }
            model.change(session, String(localized: "Change \(name)")) { set(&$0, new) }
        })
    }

    @ViewBuilder
    private var paperRows: some View {
        reading(page.paper, "Size", "The paper it’s printed on.") { value in
            Picker(selection: binding(value ?? "", String(localized: "Paper")) { $0.setPaper($1) }) {
                if value == nil { Text(page.hasGeometry ? "Usual (US Letter)" : "Usual").tag("") }
                ForEach(PageSetup.papers) { Text(verbatim: $0.title).tag($0.id) }
            } label: { SetupLabel(title: "Size", explanation: "The paper it’s printed on.") }
        }
        Toggle(isOn: binding(page.isLandscape, String(localized: "Paper")) { $0.setLandscape($1) }) {
            SetupLabel(title: "Sideways", explanation: "Wider than it is tall (landscape).")
        }
        .disabled(page.paper.isUnclear)
        reading(page.isTwoSided, "Printed on both sides", "Left and right pages mirror each other, as in a book.") { _ in
            Toggle(isOn: binding(page.facesPages, String(localized: "Sides")) { $0.setTwoSided($1) }) {
                SetupLabel(title: "Printed on both sides", explanation: "Left and right pages mirror each other, as in a book.")
            }
        }
    }

    private static let margins = ["1.5cm", "2cm", "2.5cm", "3cm", "3.5cm"]

    private var sameMargin: String? {
        let values = PageSide.allCases.map { page.margins[$0]?.value }
        return values.allSatisfy { $0 == values[0] } ? values[0] : nil
    }

    @ViewBuilder
    private var marginRows: some View {
        let unclear = PageSide.allCases.compactMap { side -> (String, NSRange)? in
            if case .unclear(let reason, let range)? = page.margins[side] { (reason, range) } else { nil }
        }.first
        if let unclear {
            LabeledContent { SetupUnclear(session: session, reason: unclear.0, range: unclear.1) } label: { SetupLabel(title: "Margins", explanation: "The space around the text.") }
        } else {
            let isOwn = ownMargins || (sameMargin == nil && page.margins.contains { $0.value.value != nil })
            Picker(selection: Binding(get: { isOwn ? "own" : sameMargin ?? "" }, set: { new in
                ownMargins = new == "own"
                if new != "own", !new.isEmpty { model.change(session, String(localized: "Change Margins")) { $0.setMargins(new) } }
            })) {
                if sameMargin == nil, !isOwn { Text("Usual (wide)").tag("") }
                ForEach(Self.margins + (sameMargin.map { Self.margins.contains($0) ? [] : [$0] } ?? []), id: \.self) { Text("\(Self.spaced($0)) all round").tag($0) }
                Divider()
                Text("Different on each side").tag("own")
            } label: { SetupLabel(title: "Margins", explanation: "The space around the text.") }
            if isOwn {
                ForEach(PageSide.allCases, id: \.self) { side in
                    SetupField(label: sideTitle(side), value: page.margins[side]?.value.map(Self.spaced) ?? "", prompt: String(localized: "Usual"), check: TeXInput.length) { length in
                        ownMargins = true
                        model.change(session, String(localized: "Change Margins")) { $0.setMargin(side, to: length) }
                    }
                    .padding(.leading, 16)
                }
            }
        }
    }

    private static func spaced(_ length: String) -> String {
        length.replacing(#/^([\d.]+)([a-z]+)$/#) { "\($0.1) \($0.2)" }
    }

    private func sideTitle(_ side: PageSide) -> LocalizedStringKey {
        switch side {
        case .top: "Top"
        case .bottom: "Bottom"
        case .left: page.facesPages ? "Inside, at the spine" : "Left"
        case .right: page.facesPages ? "Outside" : "Right"
        }
    }

    @ViewBuilder
    private var fontRow: some View {
        if page.usesSystemFonts {
            reading(page.systemFont, "Font", "Any font on this Mac.") { value in
                Picker(selection: binding(value ?? "", String(localized: "Font")) { $0.setSystemFont($1) }) {
                    if value == nil { Text("Latin Modern").tag("") }
                    ForEach(Self.families.contains(value ?? "") || value == nil ? Self.families : [value!] + Self.families, id: \.self) { Text(verbatim: $0).tag($0) }
                } label: { SetupLabel(title: "Font", explanation: "Any font on this Mac.") }
            }
        } else {
            reading(page.font, "Font", "For the text and, with most of them, the formulas.") { value in
                Picker(selection: binding(value ?? "cm", String(localized: "Font")) { draft, id in DocumentFont.all.first { $0.id == id }.map { draft.setFont($0) } ?? false }) {
                    ForEach(DocumentFont.all.filter { font in font.id == value || font.packages.allSatisfy { model.libraryByName[$0] != nil } }) { Text(verbatim: $0.title).tag($0.id) }
                } label: { SetupLabel(title: "Font", explanation: "For the text and, with most of them, the formulas.") }
            }
        }
    }

    private static let families = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }

    private var spacingRow: some View {
        reading(page.spacing, "Line spacing", "The space between lines.") { value in
            let usual: [LineSpacing] = [.single, .factor("1.15"), .oneAndAHalf, .double]
            Picker(selection: binding(value ?? .single, String(localized: "Line Spacing")) { $0.setSpacing($1) }) {
                Text("Single").tag(LineSpacing.single)
                Text("A little wider (1.15)").tag(LineSpacing.factor("1.15"))
                Text("One and a half").tag(LineSpacing.oneAndAHalf)
                Text("Double").tag(LineSpacing.double)
                if let value, !usual.contains(value), case .factor(let number) = value { Text("\(number) times").tag(value) }
            } label: { SetupLabel(title: "Line spacing", explanation: "The space between lines.") }
        }
    }

    private var languageRow: some View {
        reading(page.language, "Language", "For “Chapter”, “Figure”, dates and where words break.") { value in
            Picker(selection: binding(value ?? "", String(localized: "Language")) { $0.setLanguage($1) }) {
                if value == nil { Text("Usual (English, US)").tag("") }
                if let value, !SetupLanguage.all.contains(where: { $0.id == value }) { Text(verbatim: SetupLanguage.title(of: value)).tag(value) }
                ForEach(SetupLanguage.all) { Text(verbatim: $0.title).tag($0.id) }
            } label: { SetupLabel(title: "Language", explanation: "For “Chapter”, “Figure”, dates and where words break.") }
        }
    }

    // MARK: - Header and footer

    private var runningSection: some View {
        Section("Header and Footer") {
            reading(page.running, "Above and below the text", "On every page but the title’s.") { value in
                Picker(selection: binding(value ?? (page.documentClass.contains("book") ? .headings : .plain), String(localized: "Header and Footer")) { $0.setRunningStyle($1) }) {
                    Text("Page number at the bottom").tag(RunningStyle.plain)
                    Text("Headings and page number at the top").tag(RunningStyle.headings)
                    Text("Nothing").tag(RunningStyle.empty)
                    Text("My own").tag(RunningStyle.fancy)
                } label: { SetupLabel(title: "Above and below the text", explanation: "On every page but the title’s.") }
            }
            if page.running == .set(.fancy) {
                runningGrid(String(localized: "Header"), [.headerLeft, .headerCentre, .headerRight])
                runningGrid(String(localized: "Footer"), [.footerLeft, .footerCentre, .footerRight])
            }
        }
    }

    private func runningGrid(_ title: String, _ places: [RunningPlace]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title)
            HStack(alignment: .top, spacing: 8) {
                ForEach(places, id: \.self) { place in
                    runningPlace(place, in: title)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    @ViewBuilder
    private func runningPlace(_ place: RunningPlace, in title: String) -> some View {
        let name = title + ", " + (place.letter == "L" ? String(localized: "left") : place.letter == "C" ? String(localized: "middle") : String(localized: "right"))
        if case .unclear(let reason, let range)? = page.runningText[place] {
            SetupUnclear(session: session, reason: reason, range: range)
        } else {
            let value = page.runningText[place]?.value
            HStack(spacing: 2) {
                SetupField(label: LocalizedStringKey(name), value: Self.words(for: value ?? ""), prompt: value == nil ? String(localized: "Usual") : place.letter == "L" ? String(localized: "Left") : place.letter == "C" ? String(localized: "Middle") : String(localized: "Right"), check: { Self.latex(for: $0) != nil ? $0 : nil }) { words in
                    set(place, Self.latex(for: words) ?? "")
                }
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                Menu {
                    ForEach(Self.pieces, id: \.latex) { piece in
                        Button(piece.title) { set(place, piece.latex) }
                    }
                    Divider()
                    Button("Nothing") { set(place, "") }
                } label: {
                    Image(systemName: "plus.circle").accessibilityLabel("Put something in \(name)")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Page number, section, date…")
            }
        }
    }

    private static let pieces: [(title: String, latex: String)] = [
        (String(localized: "Page Number"), "\\thepage"), (String(localized: "Section or Chapter"), "\\nouppercase{\\leftmark}"), (String(localized: "Today’s Date"), "\\today"),
    ]

    private static func words(for latex: String) -> String {
        pieces.first { $0.latex == latex }?.title ?? latex
    }

    private static func latex(for words: String) -> String? {
        pieces.first { $0.title == words }?.latex ?? TeXInput.words(words)
    }

    private func set(_ place: RunningPlace, _ latex: String) {
        model.change(session, String(localized: place.isHeader ? "Change Header" : "Change Footer")) { $0.setRunningText(place, to: latex) }
    }

    // MARK: - Links

    private static let colours: [(id: String, title: String)] = [
        ("blue", String(localized: "Blue")), ("red", String(localized: "Red")), ("green", String(localized: "Green")), ("magenta", String(localized: "Pink")), ("cyan", String(localized: "Light Blue")), ("black", String(localized: "Black")),
    ]

    private var linkSection: some View {
        Section {
            reading(page.links, "Links", "References and web addresses you can click in the PDF.") { value in
                Picker(selection: Binding(get: { value?.rawValue ?? "" }, set: { new in
                    if let style = LinkStyle(rawValue: new), style != value { model.change(session, String(localized: "Change Links")) { $0.setLinkStyle(style) } }
                })) {
                    if value == nil { Text("Can’t be clicked").tag("") }
                    Text("In colour").tag(LinkStyle.coloured.rawValue)
                    Text("In boxes, on screen only").tag(LinkStyle.boxed.rawValue)
                    Text("Look like other text").tag(LinkStyle.hidden.rawValue)
                } label: { SetupLabel(title: "Links", explanation: "References and web addresses you can click in the PDF.") }
            }
            if page.links == .set(.coloured) {
                reading(page.linkColour, "Link colour", "For every kind of link.") { value in
                    Picker(selection: binding(value ?? "", String(localized: "Link Colour")) { $0.setLinkColour($1) }) {
                        if value == nil { Text("Usual (a colour for each kind)").tag("") }
                        if let value, !Self.colours.contains(where: { $0.id == value }) { Text(verbatim: value).tag(value) }
                        ForEach(Self.colours, id: \.id) { Text(verbatim: $0.title).tag($0.id) }
                    } label: { SetupLabel(title: "Link colour", explanation: "For every kind of link.") }
                }
            }
        }
    }
}

/// A small page that follows the settings, drawn to scale.
private struct PageDrawing: View {
    var page: PageSetup

    private var paper: (width: Double, height: Double) {
        let found = PageSetup.papers.first { $0.id == page.paper.value } ?? PageSetup.papers[page.hasGeometry ? 1 : 0]
        return page.isLandscape ? (found.height, found.width) : (found.width, found.height)
    }

    /// In millimetres; LaTeX's usual when nothing that can be read sets it.
    private func margin(_ side: PageSide) -> Double {
        if let value = page.margins[side]?.value, let points = TeXInput.points(value) { return min(points / 2.845, 100) }
        return side == .top || side == .bottom ? paper.height * 0.14 : paper.width * 0.2
    }

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / paper.width, (size.height - 2) / paper.height)
            let sheet = CGRect(x: (size.width - paper.width * scale) / 2, y: 1, width: paper.width * scale, height: paper.height * scale)
            context.fill(Path(sheet), with: .color(.white))
            context.stroke(Path(sheet), with: .color(Color(nsColor: .separatorColor)))
            let text = CGRect(x: sheet.minX + margin(.left) * scale, y: sheet.minY + margin(.top) * scale, width: (paper.width - margin(.left) - margin(.right)) * scale, height: (paper.height - margin(.top) - margin(.bottom)) * scale)
            guard text.width > 8, text.height > 8 else { return }
            let ink = Color.black.opacity(0.35)
            let points = Double(page.textSize.value?.dropLast(2) ?? "10") ?? 10
            let line = max(points * 0.16 * scale * 1.5, 1)
            let factor: Double = switch page.spacing.value {
            case .oneAndAHalf: 1.3
            case .double: 1.65
            case .factor(let number): Double(number) ?? 1
            default: 1
            }
            func bar(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ colour: Color) {
                context.fill(Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: height / 2), with: .color(colour))
            }
            bar(text.minX, text.minY, text.width * 0.5, line * 1.6, .black.opacity(0.65))
            var y = text.minY + line * 4.5
            var count = 0
            let step = line * 2.4 * factor
            let hasLinks = page.links == .set(.coloured)
            while y + line < text.maxY {
                let place = count % 6
                let indent = place == 0 && page.paragraphs.value != .space && count > 0 ? line * 4 : 0
                bar(text.minX + indent, y, (place == 5 ? text.width * 0.6 : text.width) - indent, line, ink)
                if hasLinks, count == 3 { bar(text.minX + text.width * 0.3, y, text.width * 0.25, line, Self.colour(page.linkColour.value)) }
                count += 1
                y += step + (place == 5 && page.paragraphs.value == .space ? line * 2 : 0)
            }
            // Header and footer.
            let above = (sheet.minY + text.minY) / 2, below = (sheet.maxY + text.maxY) / 2
            func mark(_ letter: String, _ y: Double, _ isNumber: Bool) {
                let width = isNumber ? line * 2 : text.width * 0.24
                let x = letter == "L" ? text.minX : letter == "C" ? text.midX - width / 2 : text.maxX - width
                bar(x, y, width, line, ink)
            }
            switch page.running {
            case .set(.fancy):
                for place in RunningPlace.allCases {
                    if let value = page.runningText[place]?.value, !value.isEmpty { mark(place.letter, place.isHeader ? above : below, value == "\\thepage") }
                }
                context.fill(Path(CGRect(x: text.minX, y: above + line * 2, width: text.width, height: 0.5)), with: .color(ink))
            case .set(.headings):
                mark("L", above, false)
                mark("R", above, true)
            case .usual, .set(.plain): mark("C", below, true)
            default: break
            }
        }
        .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
        .accessibilityElement()
        .accessibilityLabel("A drawing of a page with these settings")
        .help("A sketch of a page with these settings. Typeset to see the real thing.")
    }

    private static func colour(_ name: String?) -> Color {
        switch name {
        case "red", nil: .red
        case "green": .green
        case "magenta": .pink
        case "cyan": .cyan
        case "black": .black
        default: .blue
        }
    }
}
