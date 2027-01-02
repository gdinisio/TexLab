//
//  FinalCheckPages.swift
//  TexLab
//
//  External TexLab specialist
//

import CoreGraphics
import Foundation

// External TexLab specialist
/// Text or a picture that reaches past the edge of its page.
nonisolated struct FinalCheckOverhang: Hashable, Sendable {
    nonisolated enum Edge: Hashable, Sendable { case left, right, top, bottom }
    var isPicture: Bool
    /// 0-based.
    var page: Int
    var edge: Edge
    /// How far past the edge, in points.
    var amount: CGFloat
    /// A point of it that is still on the page, from the page's top left as SyncTeX has it.
    var point: CGPoint
}

/// Reads the drawing commands of a PDF's pages for what falls outside them. PDFKit can't
/// say: it leaves out characters that aren't on the page.
nonisolated enum FinalCheckPages {
    static func overhangs(in data: Data) -> [FinalCheckOverhang] {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider) else { return [] }
        var results: [FinalCheckOverhang] = []
        for number in 1...max(document.numberOfPages, 1) {
            guard !Task.isCancelled, let page = document.page(at: number) else { break }
            let box = page.getBoxRect(.cropBox)
            guard !box.isEmpty else { continue }
            let reader = PageReader()
            reader.read(CGPDFContentStreamCreateWithPage(page))
            for mark in reader.marks {
                guard let overhang = overhang(mark, page: number - 1, box: box) else { continue }
                // One per line of text, the furthest.
                if let index = results.lastIndex(where: {
                    $0.page == overhang.page && $0.isPicture == overhang.isPicture && $0.edge == overhang.edge && !overhang.isPicture && abs($0.point.y - overhang.point.y) < 4
                }) {
                    if results[index].amount < overhang.amount { results[index] = overhang }
                } else {
                    results.append(overhang)
                }
            }
            if results.count > 200 { break }
        }
        return results
    }

    private static func overhang(_ mark: PageReader.Mark, page: Int, box: CGRect) -> FinalCheckOverhang? {
        let rect = mark.rect
        // A picture over the whole page, or a background wider than it, is meant to be.
        if mark.isPicture, rect.intersection(box).width * rect.intersection(box).height > box.width * box.height * 0.9 { return nil }
        // Far outside, where no slip would put it: how beamer and others hide what isn't to be seen.
        let reach = max(box.width, box.height)
        if !mark.isPicture, !rect.intersects(box.insetBy(dx: -reach, dy: -reach)) { return nil }
        let past: [(FinalCheckOverhang.Edge, CGFloat)] = [
            (.right, rect.maxX - box.maxX), (.left, box.minX - rect.minX),
            (.bottom, box.minY - rect.minY), (.top, rect.maxY - box.maxY),
        ]
        // Below 1 point nobody can see it; the height of a letter is only estimated.
        guard let worst = past.filter({ $0.1 > (mark.isPicture || $0.0 == .right || $0.0 == .left ? 1 : 3) }).max(by: { $0.1 < $1.1 }) else { return nil }
        let x = min(max(rect.midX, box.minX + 1), box.maxX - 1)
        let inside = CGPoint(x: worst.0 == .right ? max(min(rect.minX + 2, x), box.minX) : x, y: min(max(rect.midY, box.minY + 1), box.maxY - 1))
        return FinalCheckOverhang(isPicture: mark.isPicture, page: page, edge: worst.0, amount: worst.1, point: CGPoint(x: inside.x - box.minX, y: box.maxY - inside.y))
    }
}

/// Follows a page's content, keeping the positions of text and pictures.
nonisolated private final class PageReader {
    struct Mark {
        var rect: CGRect
        var isPicture: Bool
    }

    private struct State {
        var matrix = CGAffineTransform.identity
        var clip = CGRect.infinite
        var font: Font?
        var size: CGFloat = 0
        var characterSpace: CGFloat = 0
        var wordSpace: CGFloat = 0
        var scale: CGFloat = 1
        var leading: CGFloat = 0
        var rise: CGFloat = 0
        var mode = 0
    }

    private struct Font {
        var widths: [Int: CGFloat] = [:]
        var defaultWidth: CGFloat = 500
        var bytes = 1
        var unit: CGFloat = 0.001
    }

    private(set) var marks: [Mark] = []
    private var state = State()
    private var saved: [State] = []
    private var textMatrix = CGAffineTransform.identity
    private var lineMatrix = CGAffineTransform.identity
    private var path = CGRect.null
    private var clipsNext = false
    private var fonts: [String: Font] = [:]
    private var depth = 0

    func read(_ stream: CGPDFContentStreamRef) {
        guard let table = Self.table else { return }
        let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(self).toOpaque())
        CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
        CGPDFContentStreamRelease(stream)
    }

    // MARK: - Operators

    private static let table: CGPDFOperatorTableRef? = {
        guard let table = CGPDFOperatorTableCreate() else { return nil }
        func on(_ name: String, _ callback: @escaping CGPDFOperatorCallback) { CGPDFOperatorTableSetCallback(table, name, callback) }
        on("q") { _, info in reader(info).save() }
        on("Q") { _, info in reader(info).restore() }
        on("cm") { scanner, info in
            guard let m = matrix(scanner) else { return }
            reader(info).state.matrix = m.concatenating(reader(info).state.matrix)
        }
        on("BT") { _, info in reader(info).textMatrix = .identity; reader(info).lineMatrix = .identity }
        on("Tf") { scanner, info in
            let size = number(scanner)
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let name else { return }
            reader(info).setFont(String(cString: name), size: size, scanner: scanner)
        }
        on("Tc") { scanner, info in reader(info).state.characterSpace = number(scanner) }
        on("Tw") { scanner, info in reader(info).state.wordSpace = number(scanner) }
        on("Tz") { scanner, info in reader(info).state.scale = number(scanner) / 100 }
        on("TL") { scanner, info in reader(info).state.leading = number(scanner) }
        on("Ts") { scanner, info in reader(info).state.rise = number(scanner) }
        on("Tr") { scanner, info in reader(info).state.mode = Int(number(scanner)) }
        on("Tm") { scanner, info in
            guard let m = matrix(scanner) else { return }
            reader(info).textMatrix = m
            reader(info).lineMatrix = m
        }
        on("Td") { scanner, info in
            let y = number(scanner), x = number(scanner)
            reader(info).moveLine(x, y)
        }
        on("TD") { scanner, info in
            let y = number(scanner), x = number(scanner)
            reader(info).state.leading = -y
            reader(info).moveLine(x, y)
        }
        on("T*") { _, info in reader(info).moveLine(0, -reader(info).state.leading) }
        on("Tj") { scanner, info in reader(info).showString(scanner) }
        on("'") { scanner, info in
            reader(info).moveLine(0, -reader(info).state.leading)
            reader(info).showString(scanner)
        }
        on("TJ") { scanner, info in
            var array: CGPDFArrayRef?
            guard CGPDFScannerPopArray(scanner, &array), let array else { return }
            for index in 0..<CGPDFArrayGetCount(array) {
                var string: CGPDFStringRef?
                var value: CGPDFReal = 0
                if CGPDFArrayGetString(array, index, &string), let string {
                    reader(info).show(string)
                } else if CGPDFArrayGetNumber(array, index, &value) {
                    reader(info).advance(-value / 1000 * reader(info).state.size * reader(info).state.scale)
                }
            }
        }
        on("Do") { scanner, info in
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let name,
                  let object = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), "XObject", name) else { return }
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream else { return }
            reader(info).draw(stream, in: CGPDFScannerGetContentStream(scanner))
        }
        on("EI") { scanner, info in
            reader(info).add(CGRect(x: 0, y: 0, width: 1, height: 1).applying(reader(info).state.matrix), isPicture: true)
        }
        on("m") { scanner, info in reader(info).extendPath(scanner, points: 1) }
        on("l") { scanner, info in reader(info).extendPath(scanner, points: 1) }
        on("c") { scanner, info in reader(info).extendPath(scanner, points: 3) }
        on("v") { scanner, info in reader(info).extendPath(scanner, points: 2) }
        on("y") { scanner, info in reader(info).extendPath(scanner, points: 2) }
        on("re") { scanner, info in
            let height = number(scanner), width = number(scanner), y = number(scanner), x = number(scanner)
            reader(info).path = reader(info).path.union(CGRect(x: x, y: y, width: width, height: height).standardized.applying(reader(info).state.matrix))
        }
        on("W") { _, info in reader(info).clipsNext = true }
        on("W*") { _, info in reader(info).clipsNext = true }
        for name in ["n", "S", "s", "f", "F", "f*", "B", "B*", "b", "b*"] {
            on(name) { _, info in reader(info).endPath() }
        }
        return table
    }()

    private static func reader(_ info: UnsafeMutableRawPointer?) -> PageReader {
        Unmanaged<PageReader>.fromOpaque(info!).takeUnretainedValue()
    }

    private static func number(_ scanner: CGPDFScannerRef) -> CGFloat {
        var value: CGPDFReal = 0
        CGPDFScannerPopNumber(scanner, &value)
        return value
    }

    private static func matrix(_ scanner: CGPDFScannerRef) -> CGAffineTransform? {
        let f = number(scanner), e = number(scanner), d = number(scanner), c = number(scanner), b = number(scanner), a = number(scanner)
        return CGAffineTransform(a: a, b: b, c: c, d: d, tx: e, ty: f)
    }

    // MARK: - State

    private func save() {
        if saved.count < 500 { saved.append(state) }
    }

    private func restore() {
        if let last = saved.popLast() { state = last }
    }

    private func extendPath(_ scanner: CGPDFScannerRef, points: Int) {
        for _ in 0..<points {
            let y = Self.number(scanner), x = Self.number(scanner)
            path = path.union(CGRect(origin: CGPoint(x: x, y: y).applying(state.matrix), size: .zero))
        }
    }

    private func endPath() {
        if clipsNext { state.clip = state.clip.intersection(path) }
        clipsNext = false
        path = .null
    }

    private func moveLine(_ x: CGFloat, _ y: CGFloat) {
        lineMatrix = CGAffineTransform(translationX: x, y: y).concatenating(lineMatrix)
        textMatrix = lineMatrix
    }

    private func advance(_ x: CGFloat) {
        textMatrix = CGAffineTransform(translationX: x, y: 0).concatenating(textMatrix)
    }

    private func add(_ rect: CGRect, isPicture: Bool) {
        let visible = rect.intersection(state.clip)
        guard !visible.isNull, visible.width > 0.2, visible.height > 0.2 else { return }
        marks.append(Mark(rect: visible, isPicture: isPicture))
    }

    // MARK: - Text

    private func showString(_ scanner: CGPDFScannerRef) {
        var string: CGPDFStringRef?
        guard CGPDFScannerPopString(scanner, &string), let string else { return }
        show(string)
    }

    private func show(_ string: CGPDFStringRef) {
        let length = CGPDFStringGetLength(string)
        guard length > 0, let bytes = CGPDFStringGetBytePtr(string) else { return }
        let font = state.font ?? Font()
        var width: CGFloat = 0
        var index = 0
        while index < length {
            var code = Int(bytes[index])
            index += 1
            if font.bytes == 2, index < length {
                code = code << 8 | Int(bytes[index])
                index += 1
            }
            width += (font.widths[code] ?? font.defaultWidth) * font.unit * state.size + state.characterSpace
            if code == 32, font.bytes == 1 { width += state.wordSpace }
        }
        width *= state.scale
        let transform = textMatrix.concatenating(state.matrix)
        // Text TeX turns on purpose, such as a watermark, may reach over the edge.
        let isUpright = abs(transform.b) < 0.001 && abs(transform.c) < 0.001
        if isUpright, state.mode != 3 {
            // From the baseline up, a little under the height of a small letter.
            add(CGRect(x: 0, y: state.rise, width: width, height: abs(state.size) * 0.45).applying(transform), isPicture: false)
        }
        advance(width)
    }

    private func setFont(_ name: String, size: CGFloat, scanner: CGPDFScannerRef) {
        state.size = size
        let stream = CGPDFScannerGetContentStream(scanner)
        guard let object = CGPDFContentStreamGetResource(stream, "Font", name) else { state.font = nil; return }
        var dictionary: CGPDFDictionaryRef?
        guard CGPDFObjectGetValue(object, .dictionary, &dictionary), let dictionary else { state.font = nil; return }
        let key = "\(depth) \(name)"
        if depth == 0, let known = fonts[key] { state.font = known; return }
        let font = Self.font(dictionary)
        if depth == 0 { fonts[key] = font }
        state.font = font
    }

    private static func font(_ dictionary: CGPDFDictionaryRef) -> Font {
        var font = Font()
        var descendants: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(dictionary, "DescendantFonts", &descendants), let descendants {
            font.bytes = 2
            font.defaultWidth = 1000
            var child: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(descendants, 0, &child), let child else { return font }
            var value: CGPDFReal = 0
            if CGPDFDictionaryGetNumber(child, "DW", &value) { font.defaultWidth = value }
            var widths: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(child, "W", &widths), let widths else { return font }
            // c [w1 w2 …] or first last w.
            var index = 0
            let count = CGPDFArrayGetCount(widths)
            while index + 1 < count {
                var first: CGPDFReal = 0
                guard CGPDFArrayGetNumber(widths, index, &first) else { break }
                var list: CGPDFArrayRef?
                if CGPDFArrayGetArray(widths, index + 1, &list), let list {
                    for offset in 0..<CGPDFArrayGetCount(list) where CGPDFArrayGetNumber(list, offset, &value) { font.widths[Int(first) + offset] = value }
                    index += 2
                } else {
                    var last: CGPDFReal = 0
                    guard index + 2 < count, CGPDFArrayGetNumber(widths, index + 1, &last), CGPDFArrayGetNumber(widths, index + 2, &value), last >= first, last - first < 70_000 else { break }
                    for code in Int(first)...Int(last) { font.widths[code] = value }
                    index += 3
                }
            }
            return font
        }
        var first: CGPDFInteger = 0
        CGPDFDictionaryGetInteger(dictionary, "FirstChar", &first)
        var widths: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(dictionary, "Widths", &widths), let widths {
            font.defaultWidth = 0
            var value: CGPDFReal = 0
            for index in 0..<CGPDFArrayGetCount(widths) where CGPDFArrayGetNumber(widths, index, &value) { font.widths[first + index] = value }
        }
        // Bitmap fonts measure in units of their own.
        var matrix: CGPDFArrayRef?
        var unit: CGPDFReal = 0
        if CGPDFDictionaryGetArray(dictionary, "FontMatrix", &matrix), let matrix, CGPDFArrayGetNumber(matrix, 0, &unit) { font.unit = unit }
        return font
    }

    // MARK: - Pictures

    private func draw(_ stream: CGPDFStreamRef, in parent: CGPDFContentStreamRef) {
        guard let dictionary = CGPDFStreamGetDictionary(stream) else { return }
        var name: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dictionary, "Subtype", &name), let name else { return }
        if String(cString: name) == "Image" {
            add(CGRect(x: 0, y: 0, width: 1, height: 1).applying(state.matrix), isPicture: true)
            return
        }
        guard depth < 6 else { return }
        save()
        var transform = CGAffineTransform.identity
        if let m = Self.numbers(dictionary, "Matrix"), m.count == 6 { transform = CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: m[4], ty: m[5]) }
        state.matrix = transform.concatenating(state.matrix)
        let text = textMatrix, line = lineMatrix
        if let b = Self.numbers(dictionary, "BBox"), b.count == 4 {
            let box = CGRect(x: b[0], y: b[1], width: b[2] - b[0], height: b[3] - b[1]).standardized.applying(state.matrix)
            // An included PDF or EPS is a picture; its own text needn't be looked at.
            var isIncluded = false
            var object: CGPDFObjectRef?
            for key in ["PTEX.FileName", "PTEX.PageNumber", "PTEX.InfoDict"] where CGPDFDictionaryGetObject(dictionary, key, &object) { isIncluded = true }
            if isIncluded {
                add(box, isPicture: true)
                restore()
                return
            }
            state.clip = state.clip.intersection(box)
        }
        var resources: CGPDFDictionaryRef?
        CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources)
        depth += 1
        let level = saved.count
        if let resources {
            read(CGPDFContentStreamCreateWithStream(stream, resources, parent))
        }
        while saved.count > level { restore() }
        depth -= 1
        restore()
        textMatrix = text
        lineMatrix = line
    }

    private static func numbers(_ dictionary: CGPDFDictionaryRef, _ key: String) -> [CGFloat]? {
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, key, &array), let array else { return nil }
        return (0..<CGPDFArrayGetCount(array)).map { index in
            var value: CGPDFReal = 0
            CGPDFArrayGetNumber(array, index, &value)
            return value
        }
    }
}
