//
//  Artwork.swift
//  TexLab
//

import AppKit
import CoreGraphics
import Foundation

/// Draws the pictures the editor shows in the text, sharply.
///
/// `NSImage` draws a PDF through a cached bitmap, made for a whole number of pixels; placed
/// between pixels or scaled a little, it blurs. Here a PDF — every formula, drawing and
/// table TeX makes, and most figures — is drawn as the vector artwork it is, at whatever
/// size and place, and bitmaps are placed on whole pixels.
enum Artwork {
    /// The PDF page an image is made of, kept with its document, or nil for a bitmap.
    private final class Source {
        let document: CGPDFDocument?
        let page: CGPDFPage?

        init(document: CGPDFDocument?, page: CGPDFPage?) {
            self.document = document
            self.page = page
        }
    }

    private static let sources = NSMapTable<NSImage, Source>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory
    )

    private static func page(of image: NSImage) -> CGPDFPage? {
        if let known = sources.object(forKey: image) {
            return known.page
        }
        var source = Source(document: nil, page: nil)
        if let representation = image.representations.compactMap({ $0 as? NSPDFImageRep }).first,
           let provider = CGDataProvider(data: representation.pdfRepresentation as CFData),
           let document = CGPDFDocument(provider),
           let page = document.page(at: 1) {
            let box = page.getBoxRect(.cropBox)
            // A rotated page, or one whose size AppKit reads another way, is left to AppKit.
            if page.rotationAngle == 0, abs(box.width - image.size.width) < 1, abs(box.height - image.size.height) < 1,
               box.width > 0, box.height > 0 {
                source = Source(document: document, page: page)
            }
        }
        sources.setObject(source, forKey: image)
        return source.page
    }

    // External TexLab specialist
    /// Whether a PDF has pictures or other PDFs placed in it.
    static func holdsPictures(_ image: NSImage) -> Bool {
        guard let dictionary = page(of: image)?.dictionary else { return true }
        var resources: CGPDFDictionaryRef?
        var objects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources,
              CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return false }
        return CGPDFDictionaryGetCount(objects) > 0
    }

    /// Draws `image` filling `rect`, the right way up in flipped and unflipped views.
    static func draw(_ image: NSImage, in rect: NSRect) {
        guard rect.width > 0, rect.height > 0, let graphics = NSGraphicsContext.current else { return }
        guard let page = page(of: image) else {
            image.draw(in: aligned(rect), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                       hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
            return
        }
        let context = graphics.cgContext
        let box = page.getBoxRect(.cropBox)
        context.saveGState()
        context.clip(to: rect)
        if graphics.isFlipped {
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: rect.width / box.width, y: -rect.height / box.height)
        } else {
            context.translateBy(x: rect.minX, y: rect.minY)
            context.scaleBy(x: rect.width / box.width, y: rect.height / box.height)
        }
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        context.restoreGState()
    }

    /// `rect` with its edges on whole pixels of the screen being drawn to.
    static func aligned(_ rect: NSRect) -> NSRect {
        let transform = NSGraphicsContext.current?.cgContext.userSpaceToDeviceSpaceTransform
        let scale = max(abs(transform?.a ?? 2), 1)
        let x = (rect.minX * scale).rounded() / scale
        let y = (rect.minY * scale).rounded() / scale
        let width = max((rect.width * scale).rounded(), 1) / scale
        let height = max((rect.height * scale).rounded(), 1) / scale
        return NSRect(x: x, y: y, width: width, height: height)
    }
}
