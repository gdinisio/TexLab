//
//  VisualRunDrawing.swift
//  TexLab
//

import AppKit
import Foundation

// External TexLab specialist
extension VisualColours {
    /// The colour `name` stands for, which stays readable in Dark Mode.
    @MainActor static func colour(_ name: String) -> NSColor {
        switch name {
        case "red": .systemRed
        case "blue": .systemBlue
        case "green": .systemGreen
        case "orange": .systemOrange
        case "purple", "violet": .systemPurple
        case "brown": .systemBrown
        case "gray": .systemGray
        case "teal": .systemTeal
        case "cyan": .systemCyan
        case "magenta": .systemPink
        default: .textColor
        }
    }
}

// External TexLab specialist
/// What a command of the document stands for, in several styles or with formulas, set on
/// one line. It's an image so the labels that hold it are handled like the others.
final class VisualRunDrawing: NSImage {
    private enum Part {
        case text(NSAttributedString, ascender: CGFloat)
        case formula(MathImage, scale: CGFloat)
    }

    private var parts: [(part: Part, width: CGFloat)] = []
    private(set) var descent: CGFloat = 0
    /// What tells it apart from another that looks different.
    private(set) var identity = ""

    /// Nil while one of its formulas isn't typeset.
    static func make(_ runs: [VisualRun], font: NSFont, formula: (String) -> MathImage?) -> VisualRunDrawing? {
        var parts: [(part: Part, width: CGFloat)] = []
        var ascent = font.ascender
        var descent = -font.descender
        var identity = "\(font.fontName) \(font.pointSize)"
        for run in runs {
            if let region = run.region {
                guard let math = formula(region.key) else { return nil }
                let scale = font.pointSize / 10 * min(max(font.xHeight / font.pointSize / 0.431, 1), 1.12)
                let border = MathImage.border
                parts.append((.formula(math, scale: scale), max(math.size.width - 2 * border, 0) * scale))
                descent = max(descent, (math.depth - border) * scale)
                ascent = max(ascent, (math.size.height - math.depth - border) * scale)
                identity += "|$\(region.key) \(math.size)"
            } else {
                let styled = Self.font(font, run.style)
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: styled, .foregroundColor: run.colour.map { VisualColours.colour($0) } ?? NSColor.textColor,
                ]
                if run.style.contains(.underline) { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                if run.style.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                let text = NSAttributedString(string: run.text, attributes: attributes)
                parts.append((.text(text, ascender: styled.ascender), text.size().width))
                ascent = max(ascent, styled.ascender)
                descent = max(descent, -styled.descender)
                identity += "|\(run.style.rawValue) \(run.colour ?? "") \(run.text)"
            }
        }
        // A little spare width, so rounding can never clip the last letter.
        let width = ceil(parts.reduce(0) { $0 + $1.width }) + 2
        let drawing = VisualRunDrawing(size: NSSize(width: width, height: ceil(ascent + descent)))
        drawing.parts = parts
        drawing.descent = descent
        drawing.identity = identity
        return drawing
    }

    /// Draws it in `rect`, in flipped coordinates.
    func paint(in rect: NSRect) {
        let baseline = rect.maxY - descent
        var x = rect.minX
        for (part, width) in parts {
            switch part {
            case .text(let text, let ascender):
                text.draw(at: NSPoint(x: x, y: baseline - ascender))
            case .formula(let math, let scale):
                let size = CGSize(width: math.size.width * scale, height: math.size.height * scale)
                let origin = NSPoint(x: x - MathImage.border * scale, y: baseline + math.depth * scale - size.height)
                Replacement.drawTinted(math.image, in: NSRect(origin: origin, size: size))
            }
            x += width
        }
    }

    /// `font` in `style`, as the text beside it is styled.
    private static func font(_ font: NSFont, _ style: TextStyle) -> NSFont {
        guard !style.isEmpty else { return font }
        let size = font.pointSize
        var descriptor = font.fontDescriptor
        var traits = descriptor.symbolicTraits.intersection([.bold, .italic])
        let system = NSFont.systemFont(ofSize: size).fontDescriptor
        if style.contains(.monospace) {
            descriptor = NSFont.monospacedSystemFont(ofSize: size, weight: .regular).fontDescriptor
        } else if style.contains(.sansSerif) {
            descriptor = system
        } else if style.contains(.serif) {
            descriptor = system.withDesign(.serif) ?? system
        } else if style.contains(.smallCaps) {
            descriptor = system.addingAttributes([.featureSettings: [[
                NSFontDescriptor.FeatureKey.typeIdentifier: kLowerCaseType,
                NSFontDescriptor.FeatureKey.selectorIdentifier: kLowerCaseSmallCapsSelector,
            ]]])
        }
        if style.contains(.bold) { traits.insert(.bold) }
        if style.contains(.italic) { traits.insert(.italic) }
        if style.contains(.upright) { traits.remove(.italic) }
        if style.contains(.medium) { traits.remove(.bold) }
        return NSFont(descriptor: descriptor.withSymbolicTraits(traits), size: size) ?? NSFont(descriptor: descriptor, size: size) ?? font
    }
}
