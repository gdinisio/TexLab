//
//  NumberDrawing.swift
//  TexLab
//

import AppKit
import Foundation

// External TexLab specialist
/// The number of display math, at the trailing edge as it is printed.
final class EquationNumber {
    private let text: NSAttributedString
    private let size: NSSize

    init(_ number: VisualNumber, font: NSFont) {
        text = NSAttributedString(string: number.text, attributes: [
            .font: font, .foregroundColor: number.isStale ? NSColor.tertiaryLabelColor : NSColor.textColor,
        ])
        size = text.size()
    }

    /// The width it takes from the formula.
    var room: CGFloat { ceil(size.width) + 12 }

    func draw(trailingAt x: CGFloat, middle y: CGFloat) {
        text.draw(at: NSPoint(x: x - ceil(size.width), y: y - size.height / 2))
    }
}

// External TexLab specialist
extension RenderedPaper {
    /// Draws the artwork with parts of it, such as a caption's number, dimmed.
    static func draw(_ image: NSImage, in rect: NSRect, dimming parts: [CGRect]) {
        guard !parts.isEmpty, let context = NSGraphicsContext.current?.cgContext else {
            draw(image, in: rect)
            return
        }
        let artwork = rect.insetBy(dx: padding, dy: padding)
        let dimmed = parts.map { part in
            CGRect(x: artwork.minX + part.minX * artwork.width, y: artwork.minY + part.minY * artwork.height, width: part.width * artwork.width, height: part.height * artwork.height)
        }
        context.saveGState()
        context.addRect(rect)
        context.addRects(dimmed)
        context.clip(using: .evenOdd)
        draw(image, in: rect)
        context.restoreGState()
        context.saveGState()
        context.clip(to: dimmed)
        context.setAlpha(0.35)
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        draw(image, in: rect)
        context.endTransparencyLayer()
        context.restoreGState()
    }
}

// External TexLab specialist
extension SourceTextView {
    /// The image to show for `region`, and the region as the image has it. Until a float is
    /// typeset with a new number it shows as it was, its old number dimmed.
    func rendered(_ region: MathRegion) -> (math: MathImage, region: MathRegion)? {
        if let math = renderedMath[region.key] { return (math, region) }
        guard region.isFloat else { return nil }
        var other = region
        other.captionNumbers = []
        if let math = renderedMath[other.key] { return (math, other) }
        let ending = "]{" + (region.snippet.components(separatedBy: "\\TexLabFloat{").last ?? region.snippet)
        guard let key = renderedMath.keys.first(where: { $0.contains("\\TexLabFloat[") && $0.hasSuffix(ending) }) else { return nil }
        other = region
        other.numberIsStale = true
        return renderedMath[key].map { ($0, other) }
    }

    /// What the document's own commands show, by where each is drawn, and the uses that show
    /// their source: a formula in them isn't typeset, or they don't fit on a line.
    func commandDrawings(font: NSFont, room: (Int) -> CGFloat) -> (drawings: [Int: VisualRunDrawing], unfinished: Set<Int>) {
        var drawings: [Int: VisualRunDrawing] = [:]
        var unfinished: Set<Int> = []
        guard let storage = textStorage else { return (drawings, unfinished) }
        for element in visualElements {
            guard let label = element.label, !label.runs.isEmpty, NSMaxRange(element.range) <= storage.length else { continue }
            // As large, bold and slanted as the command is in the source.
            let styled = storage.attribute(.font, at: label.range.location, effectiveRange: nil) as? NSFont ?? font
            let markup = highlighter.theme.markupFont
            let scale = styled.pointSize / (styled.familyName == markup.familyName ? markup.pointSize : font.pointSize)
            let traits = styled.fontDescriptor.symbolicTraits.intersection([.bold, .italic])
            let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits))
            let own = NSFont(descriptor: descriptor, size: (font.pointSize * scale).rounded()) ?? font
            if let drawing = VisualRunDrawing.make(label.runs, font: own, formula: { renderedMath[$0] }), drawing.size.width <= room(label.range.location) {
                drawings[label.range.location] = drawing
            } else {
                unfinished.insert(element.range.location)
            }
        }
        return (drawings, unfinished)
    }
}
