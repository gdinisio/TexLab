//
//  DocumentSession+Pictures.swift
//  TexLab
//
//  External TexLab specialist
//

import AppKit
import Foundation
import PDFKit

/// A picture, drawing or PDF shown large in place of the text.
struct ShownPicture {
    var title: String
    var systemImage: String
    /// Where it is on disk; nil for a drawing or table typeset from the text.
    var url: URL?
    var document: PDFDocument

    /// Nil when AppKit can't read the file, as with EPS.
    init?(url: URL) {
        let kind = ProjectFileKind(url: url, isDirectory: false)
        switch kind {
        case .pdf:
            guard let document = PDFDocument(url: url), document.pageCount > 0 else { return nil }
            self.document = document
        case .image:
            guard let image = NSImage(contentsOf: url), let document = Self.document(showing: image) else { return nil }
            self.document = document
        default:
            return nil
        }
        title = ProjectFileKind.displayName(of: url)
        systemImage = kind.systemImage
        self.url = url
    }

    init?(image: NSImage, title: String) {
        guard let document = Self.document(showing: image) else { return nil }
        self.document = document
        self.title = title
        systemImage = "photo"
    }

    private static func document(showing image: NSImage) -> PDFDocument? {
        if let pdf = image.representations.compactMap({ $0 as? NSPDFImageRep }).first {
            return PDFDocument(data: pdf.pdfRepresentation)
        }
        guard image.size.width > 0, image.size.height > 0, let page = PDFPage(image: image) else { return nil }
        let document = PDFDocument()
        document.insert(page, at: 0)
        return document
    }
}

/// Figures opened from the navigator, from `\includegraphics` or by double-clicking one in
/// the text: shown in the window, in place of the text, until closed.
extension DocumentSession {
    /// Shows the picture or PDF at `url`. Returns false for files TexLab can't draw.
    @discardableResult
    func showPicture(_ url: URL) -> Bool {
        guard let picture = ShownPicture(url: url) else { return false }
        shownPicture = picture
        return true
    }

    /// Shows a picture double-clicked in the text.
    func showPicture(_ image: NSImage, title: String, url: URL?) {
        if let url, showPicture(url) { return }
        guard let picture = ShownPicture(image: image, title: title) else {
            NSSound.beep()
            return
        }
        shownPicture = picture
    }

    func closePicture() {
        guard shownPicture != nil else { return }
        shownPicture = nil
        // Once the text is back in the window.
        DispatchQueue.main.async { [weak self] in
            self?.editor.focus()
        }
    }
}
