//
//  ReferencePreviewer.swift
//  TexLab
//

import AppKit
import Foundation

// External TexLab specialist
/// The typeset formulas and the pictures a reference's preview shows.
struct ReferenceArtwork {
    var math: [String: MathImage] = [:]
    /// By the path `\includegraphics` has.
    var pictures: [String: NSImage] = [:]
    /// What can't be typeset or found, which shows as source or by its name.
    var failed: Set<String> = []

    /// Whether everything `previews` show is here, or known not to work.
    func isComplete(for previews: [ReferencePreview]) -> Bool {
        previews.allSatisfy { preview in
            preview.regions.allSatisfy { math[$0.key] != nil || failed.contains($0.key) }
                && (preview.picture.map { pictures[$0] != nil || failed.contains($0) } ?? true)
        }
    }
}

// External TexLab specialist
/// Gathers what references point to for a window's editor, and typesets their formulas: with
/// the document's preamble like the editor's own, but in a run and a folder of their own, so
/// the editor never waits for them.
final class ReferencePreviewer {
    private weak var session: DocumentSession?
    private let cache = ReferenceSourceCache()
    private var rendered: [String: MathImage] = [:]
    private var failed: Set<String> = []
    /// The preamble and engine the formulas were typeset with, as `mathCacheSignature`.
    private var signature = ""
    private var renderTask: Task<[String: RenderedMath]?, Never>?
    private var pictures: [String: (url: URL, date: Date?, image: NSImage)] = [:]

    init(session: DocumentSession) {
        self.session = session
    }

    /// What the keys of `use` point to.
    func previews(for use: ReferenceUse) async -> [ReferencePreview] {
        guard let builder = makeBuilder() else { return [] }
        let previews = await Task.detached(priority: .userInitiated) { builder.previews(for: use) }.value
        return previews.map(numbered)
    }

    /// `preview` with its printed number, as in Theorem 2 and Equation (3).
    private func numbered(_ preview: ReferencePreview) -> ReferencePreview {
        guard ![.citation, .missing, .other].contains(preview.kind), let number = session?.numbers.currentNumber(of: preview.key) else { return preview }
        var preview = preview
        preview.heading += "\u{A0}" + (preview.kind == .equation ? "(\(number))" : number)
        return preview
    }

    private func makeBuilder() -> ReferencePreviewBuilder? {
        guard let session else { return nil }
        return ReferencePreviewBuilder(file: session.fileURL, text: session.text, openTexts: session.openFileTexts, project: session.project, cache: cache)
    }

    /// The path of a file as the document writes it.
    func name(of url: URL) -> String {
        session?.projectFolder.map { PathUtilities.relativePath(of: url, from: $0) } ?? url.lastPathComponent
    }

    /// Shows a target in the editor. A file that changed since still opens at its line.
    func go(to preview: ReferencePreview) {
        guard let session, let place = preview.place else { return }
        if let file = place.file {
            session.open(file, line: place.line)
            return
        }
        let text = session.text as NSString
        if NSMaxRange(place.range) <= text.length,
           text.substring(with: place.range).trimmingCharacters(in: .whitespacesAndNewlines) == preview.key {
            session.editor.reveal(location: place.range.location, length: place.range.length)
        } else {
            session.editor.revealLine(place.line)
        }
    }

    // MARK: - Artwork

    /// What is ready to show now.
    func availableArtwork(for previews: [ReferencePreview]) -> ReferenceArtwork {
        guard let session else { return ReferenceArtwork() }
        let (preamble, engine) = session.mathPreambleAndEngine()
        let current = engine.rawValue + "\n" + (preamble ?? "")
        if current != signature {
            signature = current
            rendered = [:]
            failed = []
        }
        var artwork = ReferenceArtwork()
        for region in previews.flatMap(\.regions) {
            // The editor's own, where it has them.
            if let image = rendered[region.key] ?? (session.mathCacheSignature == current ? session.mathCache[region.key] : nil) {
                artwork.math[region.key] = image
            } else if failed.contains(region.key) || (session.mathCacheSignature == current && session.failedMathKeys.contains(region.key)) {
                artwork.failed.insert(region.key)
            }
        }
        for path in previews.compactMap(\.picture) {
            guard let url = session.resolveGraphicsPath(path) else {
                artwork.failed.insert(path)
                continue
            }
            if let known = pictures[path], known.url == url, known.date == Self.date(of: url) {
                artwork.pictures[path] = known.image
            }
        }
        return artwork
    }

    /// Everything `previews` show, typesetting and reading what isn't ready.
    func artwork(for previews: [ReferencePreview]) async -> ReferenceArtwork {
        var artwork = availableArtwork(for: previews)
        for path in Set(previews.compactMap(\.picture)) where artwork.pictures[path] == nil && !artwork.failed.contains(path) {
            guard let url = session?.resolveGraphicsPath(path) else { continue }
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
            if let image = data.flatMap(NSImage.init(data:)), image.size.width > 0, image.size.height > 0 {
                if pictures.count >= 20 { pictures = [:] }
                pictures[path] = (url, Self.date(of: url), image)
                artwork.pictures[path] = image
            } else {
                artwork.failed.insert(path)
            }
        }
        var missing: [String: MathRegion] = [:]
        for region in previews.flatMap(\.regions) where artwork.math[region.key] == nil && !artwork.failed.contains(region.key) {
            missing[region.key] = region
        }
        guard !missing.isEmpty, !Task.isCancelled else { return artwork }
        let wanted = signature
        guard let results = await typeset(missing) else {
            // No TeX, or stopped: nothing to remember, but nothing to wait for either.
            artwork.failed.formUnion(missing.keys)
            return artwork
        }
        guard wanted == signature else {
            artwork.failed.formUnion(missing.keys)
            return artwork
        }
        if rendered.count > 300 { rendered = [:] }
        for key in missing.keys {
            if let image = results[key].flatMap(MathImage.init) {
                rendered[key] = image
                artwork.math[key] = image
            } else {
                failed.insert(key)
                artwork.failed.insert(key)
            }
        }
        return artwork
    }

    /// Typesets formulas in a run of their own, after stopping the one for the last preview.
    private func typeset(_ regions: [String: MathRegion]) async -> [String: RenderedMath]? {
        guard let session,
              let distribution = TeXDistribution.locate(customPath: UserDefaults.standard.string(forKey: SettingsKey.texBinPath) ?? "") else { return nil }
        let (preamble, engine) = session.mathPreambleAndEngine()
        guard distribution.supports(engine) else { return nil }
        let sourceDirectory = session.mathSourceDirectory
        let binPath = distribution.binDirectory.filePath
        let known = DocumentSession.previewPackageAvailability[binPath]
        let directory = BuildNaming.buildRoot.appending(path: "References-" + BuildNaming.buildKey(for: session.sessionID.uuidString), directoryHint: .isDirectory)
        let previous = renderTask
        previous?.cancel()
        let task = Task.detached(priority: .userInitiated) { () -> [String: RenderedMath]? in
            // The two would write the same files.
            _ = await previous?.value
            guard !Task.isCancelled else { return nil }
            if known == nil {
                guard await MathRenderer.isAvailable(in: distribution) else { return nil }
            } else if known == false {
                return nil
            }
            let results = await MathRenderer.render(regions, preamble: preamble, engine: engine, distribution: distribution, directory: directory, sourceDirectory: sourceDirectory)
            try? FileManager.default.removeItem(at: directory)
            return Task.isCancelled ? nil : results
        }
        renderTask = task
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private static func date(of url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
}
