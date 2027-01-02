//
//  SyntaxHighlighter.swift
//  TexLab
//

import AppKit
import CoreGraphics
import CoreText
import Foundation

extension NSAttributedString.Key {
    /// Marks characters that are LaTeX markup rather than prose. The value is the raw value
    /// of a `SyntaxKind`. The editor uses it to keep spelling checks on prose only.
    nonisolated static let texLabSyntax = NSAttributedString.Key("TexLabSyntax")
}

/// The colour schemes for LaTeX source. Each has light and dark variants, so the editor
/// follows the system appearance.
nonisolated enum SyntaxColorTheme: String, CaseIterable, Identifiable, Sendable {
    /// Xcode's default colours.
    case standard
    /// Blue commands and red comments, as in classic Mac TeX editors.
    case classic
    /// Muted colours for long writing sessions.
    case soft
    /// Stronger colours for legibility.
    case highContrast
    /// Shades of grey, so the text stands out rather than the markup.
    case monochrome

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: String(localized: "Xcode")
        case .classic: String(localized: "Classic")
        case .soft: String(localized: "Soft")
        case .highContrast: String(localized: "High Contrast")
        case .monochrome: String(localized: "Monochrome")
        }
    }

    func color(for kind: SyntaxKind) -> NSColor {
        if kind == .sectionTitle {
            return .textColor
        }
        if self == .monochrome {
            switch kind {
            case .comment: return .tertiaryLabelColor
            case .math, .verbatim, .reference: return .secondaryLabelColor
            default: return NSColor.labelColor.withAlphaComponent(0.72)
            }
        }
        let (light, dark) = hexColors(for: kind)
        return SyntaxPalette.dynamicColor(light: light, dark: dark)
    }

    private func hexColors(for kind: SyntaxKind) -> (UInt32, UInt32) {
        switch (self, kind) {
        case (.classic, .command), (.classic, .special): (0x0433FF, 0x6E9CFF)
        case (.classic, .environment): (0x7A1FA2, 0xC792EA)
        case (.classic, .math): (0x007A3D, 0x7FD88F)
        case (.classic, .comment): (0xB22222, 0xFF7B72)
        case (.classic, _): (0x8B4513, 0xE0A96D)

        case (.soft, .command): (0x8E5B9E, 0xC8A2D6)
        case (.soft, .environment): (0x4A7A94, 0x8FC1D9)
        case (.soft, .math): (0x5A6BB5, 0xA9B4E8)
        case (.soft, .comment): (0x8A939C, 0x7D858E)
        case (.soft, .special): (0x8C6A4F, 0xC9A889)
        case (.soft, _): (0xB0625A, 0xE0998F)

        case (.highContrast, .command): (0x7D007D, 0xFF6AC1)
        case (.highContrast, .environment): (0x00427A, 0x00D4FF)
        case (.highContrast, .math): (0x0000C8, 0xFFE45C)
        case (.highContrast, .comment): (0x3F4A54, 0xA8B3BD)
        case (.highContrast, .special): (0x5A2E00, 0xFFA657)
        case (.highContrast, _): (0xAE0000, 0xFF6159)

        case (_, .command): (0x9B2393, 0xFC5FA3)
        case (_, .environment): (0x0B4F79, 0x5DD8FF)
        case (_, .math): (0x1C00CF, 0xD0BF69)
        case (_, .comment): (0x5D6C79, 0x7F8C98)
        case (_, .special): (0x643820, 0xFD8F3F)
        case (_, _): (0xC41A16, 0xFC6A5D)
        }
    }
}

/// Colour helpers shared by the themes.
nonisolated enum SyntaxPalette {
    /// A subtle band behind the line containing the insertion point.
    static var currentLine: NSColor {
        dynamicColor(light: 0xECF5FF, dark: 0x23252B)
    }

    static func dynamicColor(light: UInt32, dark: UInt32) -> NSColor {
        let lightColor = color(hex: light)
        let darkColor = color(hex: dark)
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor
        }
    }

    private static func color(hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// Fonts, colours and paragraph style for the source editor.
struct SyntaxTheme {
    /// The font of ordinary text: the code font, or the Visual editor's typeface.
    let font: NSFont
    let boldFont: NSFont
    /// The font of markup — commands, math source, comments. The code font, sized to sit
    /// well beside `font`.
    let markupFont: NSFont
    let isVisual: Bool
    private let typeface: VisualTypeface
    /// The code font as configured: a family name, or empty for SF Mono.
    let codeFontName: String
    let paragraphStyle: NSParagraphStyle
    private let colors: [SyntaxKind: NSColor]

    init(configuration: EditorConfiguration) {
        let codeSize = CGFloat(AppSettings.clampedFontSize(configuration.fontSize))
        isVisual = configuration.isVisual
        typeface = configuration.visualTypeface
        codeFontName = configuration.fontName
        let visualSize = CGFloat(AppSettings.clampedFontSize(configuration.visualFontSize))

        if isVisual {
            let proseSize = visualSize
            font = Self.proseFont(configuration.visualTypeface, codeFontName: configuration.fontName, size: proseSize, weight: .regular)
            // Markup is set a little smaller than the text, as code often is in prose.
            markupFont = Self.codeFont(named: configuration.fontName, size: (proseSize * 0.86).rounded())
        } else {
            font = Self.codeFont(named: configuration.fontName, size: codeSize)
            markupFont = font
        }
        boldFont = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(.bold), size: font.pointSize) ?? font

        let style = NSMutableParagraphStyle()
        let spacing = CGFloat(min(max(configuration.lineSpacing, 0.9), 2.5))
        style.lineHeightMultiple = isVisual ? max(spacing, 1.3) : spacing
        let spaceWidth = (" " as NSString).size(withAttributes: [.font: markupFont]).width
        style.defaultTabInterval = spaceWidth * CGFloat(max(configuration.indentWidth, 1))
        style.tabStops = []
        paragraphStyle = style

        let theme = configuration.colorTheme
        let kinds: [SyntaxKind] = [.command, .environment, .math, .comment, .reference, .special, .verbatim, .sectionTitle]
        var colors: [SyntaxKind: NSColor] = [:]
        for kind in kinds {
            colors[kind] = theme.color(for: kind)
        }
        self.colors = colors
    }

    /// The Visual editor's typeface at a size and weight.
    private static func proseFont(_ typeface: VisualTypeface, codeFontName: String, size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: weight)
        switch typeface {
        case .serif:
            guard let descriptor = system.fontDescriptor.withDesign(.serif) else { return system }
            return NSFont(descriptor: descriptor, size: size) ?? system
        case .sans:
            return system
        case .code:
            let code = codeFont(named: codeFontName, size: size)
            guard weight != .regular else { return code }
            return NSFont(descriptor: code.fontDescriptor.withSymbolicTraits(.bold), size: size) ?? code
        }
    }

    /// The typeface of the text at `scale` times its size, for headings and the title.
    func proseFont(scale: CGFloat, weight: NSFont.Weight) -> NSFont {
        Self.proseFont(typeface, codeFontName: codeFontName, size: (font.pointSize * scale).rounded(), weight: weight)
    }

    /// The height of a line of text, with the line spacing.
    var lineHeight: CGFloat {
        ceil(font.ascender - font.descender + font.leading) * max(paragraphStyle.lineHeightMultiple, 1)
    }

    /// How far a theorem-like block's text is indented, for the bar beside it.
    static let blockIndent: CGFloat = 16

    /// How far a list's text is set in from its bullets and numbers.
    static func listHang(_ font: NSFont) -> CGFloat {
        (font.pointSize * 1.7).rounded()
    }

    /// The chosen code font, or SF Mono when it isn't installed.
    static func codeFont(named name: String, size: CGFloat) -> NSFont {
        if !name.isEmpty, let font = NSFont(name: name, size: size) {
            return font
        }
        if !name.isEmpty, let font = NSFontManager.shared.font(withFamily: name, traits: [], weight: 5, size: size) {
            return font
        }
        return .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    var baseAttributes: [NSAttributedString.Key: Any] {
        [
            .font: font,
            .foregroundColor: NSColor.textColor,
            .paragraphStyle: paragraphStyle,
        ]
    }

    func color(for kind: SyntaxKind) -> NSColor {
        colors[kind] ?? NSColor.textColor
    }
}

/// Applies syntax colouring to a text storage.
///
/// Edits are re-coloured one paragraph block at a time: LaTeX resets math mode at blank
/// lines, so scanning from the blank line before an edit to the blank line after it is
/// both correct and fast, whatever the length of the document.
final class SyntaxHighlighter {
    var theme: SyntaxTheme {
        didSet { styledFonts.removeAll() }
    }
    /// Shows the arguments of `\emph`, `\textbf` and similar commands in their style, for
    /// the live preview.
    var stylesFormatting = false
    /// The theorems and lists the project's other files define, as `VisualCatalog` reads them.
    var definitions = ""
    private var styledFonts: [String: NSFont] = [:]
    /// The theorem-like blocks of the text, in the Visual editor.
    private(set) var blocks: [VisualBlock] = []
    /// The centred, trailing and quoted paragraphs of the text, in the Visual editor.
    private var alignments: [VisualAlignment] = []
    // External TexLab specialist
    /// What the text's environments are, which decides the lines that are hidden.
    private var catalog: VisualCatalog?
    /// The code font's name, for `\texttt` in the Visual editor.
    private var codeFontName: String {
        theme.codeFontName
    }

    init(theme: SyntaxTheme) {
        self.theme = theme
    }

    /// Colours the whole document. Call outside of text storage editing.
    func highlightAll(_ storage: NSTextStorage) {
        let range = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        scanParagraphs(of: storage)
        apply(to: storage, in: range)
        storage.endEditing()
    }

    /// Colours the text affected by an edit, as its own attribute-only edit once the
    /// character change has been processed.
    func highlight(_ storage: NSTextStorage, editedRange: NSRange) {
        var region = Self.region(in: storage.mutableString, around: editedRange)
        // External TexLab specialist
        let commands = catalog?.commands
        let previous = blocks
        let previousAlignments = alignments
        scanParagraphs(of: storage)
        // External TexLab specialist
        if let commands, commands != catalog?.commands {
            // A command that changed can style text anywhere.
            region = NSRange(location: 0, length: storage.length)
        }
        apply(to: storage, in: region)
        // Opening or closing a block changes the layout of text the edit didn't touch.
        let changed = previous.filter { !blocks.contains($0) } + blocks.filter { !previous.contains($0) }
        let realigned = previousAlignments.filter { !alignments.contains($0) } + alignments.filter { !previousAlignments.contains($0) }
        for range in changed.map(\.range) + realigned.map(\.range) {
            styleParagraphs(of: storage, in: range)
        }
    }

    private func scanParagraphs(of storage: NSTextStorage) {
        guard stylesFormatting else {
            blocks = []
            alignments = []
            // External TexLab specialist
            catalog = nil
            return
        }
        let catalog = VisualCatalog(storage.mutableString, definitions: definitions)
        self.catalog = catalog
        blocks = VisualBlockScanner.scan(storage.mutableString, catalog: catalog)
        alignments = LayoutScanner.alignments(in: storage.mutableString, catalog: catalog)
    }

    private func apply(to storage: NSTextStorage, in region: NSRange) {
        guard region.length > 0 else { return }
        let scan = LaTeXTokenizer.scan(storage.mutableString, range: region)

        storage.addAttributes(theme.baseAttributes, range: region)
        storage.removeAttribute(.texLabSyntax, range: region)
        storage.removeAttribute(.underlineStyle, range: region)
        storage.removeAttribute(.strikethroughStyle, range: region)

        // In the Visual editor the text is set in its typeface and markup keeps the code
        // font, so commands and formulas being edited read as source.
        let markupFont = theme.isVisual ? theme.markupFont : nil
        for span in scan.regions {
            var attributes: [NSAttributedString.Key: Any] = [
                .foregroundColor: theme.color(for: .math),
                .texLabSyntax: SyntaxKind.math.rawValue,
            ]
            if let markupFont {
                attributes[.font] = markupFont
            }
            storage.addAttributes(attributes, range: span.range)
        }
        for span in scan.tokens {
            if span.kind == .sectionTitle {
                storage.addAttribute(.font, value: theme.boldFont, range: span.range)
            } else {
                var attributes: [NSAttributedString.Key: Any] = [
                    .foregroundColor: theme.color(for: span.kind),
                    .texLabSyntax: span.kind.rawValue,
                ]
                if let markupFont {
                    attributes[.font] = markupFont
                }
                storage.addAttributes(attributes, range: span.range)
            }
        }
        if stylesFormatting {
            applyFormatting(to: storage, in: region, scan: scan)
            styleParagraphs(of: storage, in: region)
        }
    }

    // MARK: - Paragraphs

    /// Keeps the blocks in step with an edit until the text is coloured again.
    func textWillChange(editedRange: NSRange, changeInLength delta: Int) {
        blocks = blocks.map { $0.adjusted(editedRange: editedRange, changeInLength: delta) }
        alignments = alignments.map { $0.adjusted(editedRange: editedRange, changeInLength: delta) }
    }

    /// Lays out the paragraphs in `range`: space around headings, and theorem-like blocks
    /// indented beside their bar with space around them.
    private func styleParagraphs(of storage: NSTextStorage, in range: NSRange) {
        let string = storage.mutableString
        let location = min(range.location, string.length)
        // External TexLab specialist
        var lines = string.lineRange(for: NSRange(location: location, length: min(range.length, string.length - location)))
        guard lines.length > 0 else { return }
        // Hidden lines are laid out with the line after them, so they are styled with it.
        while lines.location > 0 {
            let previous = string.lineRange(for: NSRange(location: lines.location - 1, length: 0))
            guard isHiddenLine(previous, in: string) else { break }
            lines = NSUnionRange(previous, lines)
        }
        while NSMaxRange(lines) < string.length, isHiddenLine(string.lineRange(for: NSRange(location: NSMaxRange(lines) - 1, length: 0)), in: string) {
            lines = NSUnionRange(lines, string.lineRange(for: NSRange(location: NSMaxRange(lines), length: 0)))
        }
        let lineHeight = theme.lineHeight
        storage.addAttribute(.paragraphStyle, value: theme.paragraphStyle, range: lines)

        func change(_ range: NSRange, _ body: (NSMutableParagraphStyle) -> Void) {
            let affected = NSIntersectionRange(range, lines)
            guard affected.length > 0 else { return }
            let current = storage.attribute(.paragraphStyle, at: affected.location, effectiveRange: nil) as? NSParagraphStyle
            guard let style = (current ?? theme.paragraphStyle).mutableCopy() as? NSMutableParagraphStyle else { return }
            body(style)
            storage.addAttribute(.paragraphStyle, value: style, range: affected)
        }

        for block in blocks where NSIntersectionRange(block.range, lines).length > 0 {
            let indent = CGFloat(block.depth + 1) * SyntaxTheme.blockIndent
            let whole = string.lineRange(for: block.range)
            change(whole) { style in
                style.firstLineHeadIndent = indent
                style.headIndent = indent
                style.paragraphSpacingBefore = 0
                style.paragraphSpacing = 0
            }
            change(string.lineRange(for: NSRange(location: block.range.location, length: 0))) { style in
                style.paragraphSpacingBefore = (lineHeight * 0.3).rounded()
            }
            change(string.lineRange(for: NSRange(location: max(NSMaxRange(block.range) - 1, block.range.location), length: 0))) { style in
                style.paragraphSpacing = (lineHeight * 0.45).rounded()
            }
        }
        for alignment in alignments where NSIntersectionRange(alignment.range, lines).length > 0 {
            if alignment.kind == .list {
                styleList(alignment, in: NSIntersectionRange(alignment.range, lines), of: string, change: change)
                continue
            }
            // Each paragraph keeps the rest of its style: a theorem in a centred part, say.
            var runs: [NSRange] = []
            storage.enumerateAttribute(.paragraphStyle, in: NSIntersectionRange(alignment.range, lines)) { _, run, _ in
                runs.append(run)
            }
            for run in runs {
                change(run) { style in
                    switch alignment.kind {
                    case .centred: style.alignment = .center
                    case .trailing: style.alignment = .right
                    case .source: style.alignment = .natural
                    case .list: break
                    case .quoted:
                        let indent = (theme.font.pointSize * 2).rounded()
                        style.firstLineHeadIndent += indent
                        style.headIndent += indent
                        style.tailIndent -= indent
                    }
                }
            }
        }
        for heading in VisualScanner.headingLines(in: string, range: lines) where heading.level <= 4 {
            change(heading.line) { style in
                style.paragraphSpacingBefore = (lineHeight * (heading.level <= 2 ? 0.7 : 0.45)).rounded()
                style.paragraphSpacing = (lineHeight * 0.25).rounded()
            }
        }
        // External TexLab specialist
        styleHiddenLines(of: storage, in: lines)
    }

    /// Gives hidden lines the style of the line that shows after them. Their line breaks are
    /// hidden too, so TextKit sets the two as one paragraph, in the style of its start.
    private func styleHiddenLines(of storage: NSTextStorage, in lines: NSRange) {
        let string = storage.mutableString
        var hiddenStart: Int?
        var location = lines.location
        while location < NSMaxRange(lines) {
            let line = string.lineRange(for: NSRange(location: location, length: 0))
            if isHiddenLine(line, in: string) {
                hiddenStart = hiddenStart ?? line.location
            } else if let start = hiddenStart {
                if let style = storage.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) {
                    storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: line.location - start))
                }
                hiddenStart = nil
            }
            location = max(NSMaxRange(line), location + 1)
        }
    }

    private func isHiddenLine(_ line: NSRange, in string: NSString) -> Bool {
        guard let catalog else { return false }
        return LayoutScanner.isHiddenLine(line, in: string, catalog: catalog)
    }

    /// Sets a list in, its items hanging beside their labels. A list in another is set in
    /// by both.
    private func styleList(_ list: VisualAlignment, in range: NSRange, of string: NSString, change: (NSRange, (NSMutableParagraphStyle) -> Void) -> Void) {
        let indent = (theme.font.pointSize * 0.5).rounded()
        let hang = SyntaxTheme.listHang(theme.font)
        let inner = alignments.filter { $0.kind == .list && $0.range.length < list.range.length && NSIntersectionRange($0.range, list.range).length > 0 }
        var location = range.location
        while location < NSMaxRange(range) {
            let line = string.lineRange(for: NSRange(location: location, length: 0))
            // External TexLab specialist
            let isItem = !inner.contains { NSLocationInRange(line.location, $0.range) } && LayoutScanner.startsWithItem(line, in: string)
            change(line) { style in
                style.firstLineHeadIndent += isItem ? indent : indent + hang
                style.headIndent += indent + hang
            }
            location = max(NSMaxRange(line), location + 1)
        }
    }

    // MARK: - Formatting preview

    private func applyFormatting(to storage: NSTextStorage, in region: NSRange, scan: SyntaxScan) {
        let string = storage.mutableString
        let excluded = scan.regions.map(\.range) + scan.tokens.filter { $0.kind == .verbatim || $0.kind == .comment }.map(\.range)
        // Outer commands come first, so nested ones combine: \textbf{\emph{…}} is bold italic.
        for element in VisualScanner.scan(string, range: region, excluding: excluded, stylesOnly: true, catalog: catalog) {
            guard let content = element.contentRange, content.length > 0, NSMaxRange(content) <= NSMaxRange(region) else { continue }
            switch element.role {
            case .plain:
                break
            case .heading(let level):
                storage.addAttributes([.font: roleFont(size: Self.headingScale(level), weight: .semibold), .foregroundColor: NSColor.labelColor], range: content)
            case .title:
                storage.addAttributes([.font: roleFont(size: Self.titleScale, weight: .semibold), .foregroundColor: NSColor.labelColor], range: content)
            case .author:
                storage.addAttributes([.font: roleFont(size: 1.1, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor], range: content)
            case .link:
                storage.addAttributes([
                    .foregroundColor: NSColor.linkColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                ], range: content)
            case .footnote:
                storage.addAttributes([.font: roleFont(size: 0.85, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor], range: content)
            }
            if let scale = element.scale {
                storage.enumerateAttribute(.font, in: content) { value, run, _ in
                    let font = (value as? NSFont) ?? theme.font
                    let base = font.fontName == theme.markupFont.fontName ? theme.markupFont.pointSize : theme.font.pointSize
                    let size = (base * CGFloat(scale)).rounded()
                    storage.addAttribute(.font, value: NSFont(descriptor: font.fontDescriptor, size: size) ?? font, range: run)
                }
            }
            // External TexLab specialist
            if let colour = element.colour {
                storage.addAttribute(.foregroundColor, value: VisualColours.colour(colour), range: content)
            }
            guard !element.style.isEmpty else { continue }
            storage.enumerateAttribute(.font, in: content) { value, run, _ in
                let font = (value as? NSFont) ?? theme.font
                storage.addAttribute(.font, value: styledFont(font, element.style), range: run)
            }
            if element.style.contains(.underline) {
                storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: content)
            }
            if element.style.contains(.strikethrough) {
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: content)
            }
        }
    }

    /// The size of the document's title relative to the text.
    static let titleScale: CGFloat = 1.6

    /// Heading sizes relative to the text, a little larger than it as in print, from `\part` down to `\subparagraph`.
    static func headingScale(_ level: Int) -> CGFloat {
        [1.6, 1.45, 1.25, 1.12, 1, 1, 1][min(max(level, 0), 6)]
    }

    /// The text typeface at `size` times the text size, for headings and the title.
    private func roleFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let key = "role|\(size)|\(weight.rawValue)|\(theme.font.fontName)|\(theme.font.pointSize)"
        if let cached = styledFonts[key] {
            return cached
        }
        let font = theme.proseFont(scale: size, weight: weight)
        styledFonts[key] = font
        return font
    }

    /// `font` changed to show `style`, keeping its size and any bold or italic it has.
    private func styledFont(_ font: NSFont, _ style: TextStyle) -> NSFont {
        let key = "\(font.fontName)|\(font.pointSize)|\(font.fontDescriptor.symbolicTraits.rawValue)|\(style.rawValue)"
        if let cached = styledFonts[key] {
            return cached
        }
        let size = font.pointSize
        var descriptor = font.fontDescriptor
        var traits = descriptor.symbolicTraits.intersection([.bold, .italic])
        if style.contains(.monospace) {
            descriptor = SyntaxTheme.codeFont(named: codeFontName, size: size).fontDescriptor
        } else if style.contains(.sansSerif) {
            descriptor = NSFont.systemFont(ofSize: size).fontDescriptor
        } else if style.contains(.serif) {
            let system = NSFont.systemFont(ofSize: size).fontDescriptor
            descriptor = system.withDesign(.serif) ?? system
        } else if style.contains(.smallCaps) {
            let system = NSFont.systemFont(ofSize: size).fontDescriptor
            descriptor = system.addingAttributes([
                .featureSettings: [[
                    NSFontDescriptor.FeatureKey.typeIdentifier: kLowerCaseType,
                    NSFontDescriptor.FeatureKey.selectorIdentifier: kLowerCaseSmallCapsSelector,
                ]],
            ])
        }
        if style.contains(.bold) { traits.insert(.bold) }
        if style.contains(.italic) { traits.insert(.italic) }
        if style.contains(.upright) { traits.remove(.italic) }
        if style.contains(.medium) { traits.remove(.bold) }
        let styled = NSFont(descriptor: descriptor.withSymbolicTraits(traits), size: size)
            ?? NSFont(descriptor: descriptor, size: size)
            ?? font
        styledFonts[key] = styled
        return styled
    }

    /// The paragraph block around `range`, extended to cover verbatim environments that
    /// may contain blank lines.
    static func region(in string: NSString, around range: NSRange) -> NSRange {
        let length = string.length
        let blankLine = "\n\n"

        var start = 0
        if range.location > 0 {
            let found = string.range(of: blankLine, options: .backwards, range: NSRange(location: 0, length: min(range.location, length)))
            if found.location != NSNotFound {
                start = found.location + 1
            }
        }
        var end = length
        let searchStart = min(NSMaxRange(range), length)
        if searchStart < length {
            let found = string.range(of: blankLine, options: [], range: NSRange(location: searchStart, length: length - searchStart))
            if found.location != NSNotFound {
                end = found.location + 1
            }
        }

        // Start earlier if the block begins inside a verbatim environment.
        for environment in LaTeXLanguage.verbatimEnvironments where start > 0 {
            let before = NSRange(location: 0, length: start)
            let begin = string.range(of: "\\begin{\(environment)}", options: .backwards, range: before)
            guard begin.location != NSNotFound else { continue }
            let close = string.range(of: "\\end{\(environment)}", options: .backwards, range: before)
            if close.location == NSNotFound || close.location < begin.location {
                start = min(start, begin.location)
            }
        }

        // Opening or closing a verbatim environment can change everything after it.
        let block = NSRange(location: start, length: end - start)
        for environment in LaTeXLanguage.verbatimEnvironments where end < length {
            let opens = string.range(of: "\\begin{\(environment)}", options: [], range: block)
            let closes = string.range(of: "\\end{\(environment)}", options: [], range: block)
            if opens.location != NSNotFound || closes.location != NSNotFound {
                end = length
            }
        }
        return NSRange(location: start, length: end - start)
    }
}
