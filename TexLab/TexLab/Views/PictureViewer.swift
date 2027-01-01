//
//  PictureViewer.swift
//  TexLab
//
//  External TexLab specialist
//

import PDFKit
import SwiftUI

/// A figure shown large in place of the text: pinch to zoom, and Escape or Done to go back.
struct PictureViewer: View {
    var session: DocumentSession
    var picture: ShownPicture

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Spacer(minLength: 8)
                if let url = picture.url {
                    Button("Show in Finder") {
                        session.showInFinder([url])
                    }
                    Button("Open in Default App") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Done") {
                    session.closePicture()
                }
                .keyboardShortcut(.cancelAction)
                .help("Go back to the text (Esc)")
            }
            .buttonStyle(.borderless)
            .font(.callout)
            .padding(.horizontal, 12)
            .frame(height: 32)
            Divider()
            PictureCanvas(document: picture.document)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct PictureCanvas: NSViewRepresentable {
    var document: PDFDocument

    func makeNSView(context: Context) -> FittingScrollView {
        let scrollView = FittingScrollView()
        scrollView.contentView = CentringClipView()
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.05
        scrollView.maxMagnification = 20
        scrollView.documentView = PagesView(document)
        return scrollView
    }

    func updateNSView(_ scrollView: FittingScrollView, context: Context) {
        guard (scrollView.documentView as? PagesView)?.document !== document else { return }
        scrollView.documentView = PagesView(document)
        scrollView.needsFitting = true
        scrollView.needsLayout = true
    }
}

/// The pages one below another, each on white, as printed.
private final class PagesView: NSView {
    let document: PDFDocument
    private var pages: [(page: PDFPage, frame: NSRect)] = []
    private static let gap: CGFloat = 12

    init(_ document: PDFDocument) {
        self.document = document
        super.init(frame: .zero)
        let found = (0..<document.pageCount).compactMap { document.page(at: $0) }
        let sizes = found.map { page in
            let size = page.bounds(for: .cropBox).size
            return page.rotation % 180 == 0 ? size : NSSize(width: size.height, height: size.width)
        }
        let width = sizes.map(\.width).max() ?? 1
        var y = Self.gap
        for (page, size) in zip(found, sizes) {
            pages.append((page, NSRect(x: Self.gap + (width - size.width) / 2, y: y, width: size.width, height: size.height)))
            y += size.height + Self.gap
        }
        setFrameSize(NSSize(width: width + 2 * Self.gap, height: y))
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for (page, frame) in pages where frame.intersects(dirtyRect) {
            context.saveGState()
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(frame)
            context.clip(to: frame)
            context.interpolationQuality = .high
            context.translateBy(x: frame.minX, y: frame.maxY)
            context.scaleBy(x: 1, y: -1)
            page.draw(with: .cropBox, to: context)
            context.restoreGState()
        }
    }
}

/// Keeps a picture smaller than the window in its middle.
private final class CentringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var bounds = super.constrainBoundsRect(proposedBounds)
        guard let size = documentView?.frame.size else { return bounds }
        if size.width < bounds.width { bounds.origin.x = (size.width - bounds.width) / 2 }
        if size.height < bounds.height { bounds.origin.y = (size.height - bounds.height) / 2 }
        return bounds
    }
}

/// Starts with the picture fitted to the window, without enlarging a small one too much.
private final class FittingScrollView: NSScrollView {
    var needsFitting = true

    override func layout() {
        super.layout()
        guard needsFitting, frame.width > 50, frame.height > 50, let size = documentView?.frame.size, size.width > 0, size.height > 0 else { return }
        needsFitting = false
        let isLong = ((documentView as? PagesView)?.document.pageCount ?? 1) > 1
        let fit = min(frame.width / size.width, isLong ? .greatestFiniteMagnitude : frame.height / size.height)
        magnification = min(fit, 2.5)
        documentView?.scroll(.zero)
    }
}
