//
//  DocumentSession+Numbers.swift
//  TexLab
//

import Foundation

// External TexLab specialist
/// The numbers TeX printed last, for the Visual editor to show in place of labels' names.
/// They always come from the main file's typesetting: a chapter typeset on its own has
/// other numbers, and a build folder of its own.
extension DocumentSession {
    /// The main file, or for an untitled document a name that stands for it.
    private var numberedFile: URL {
        project?.mainFile ?? fileURL ?? FileManager.default.temporaryDirectory.appending(path: "\(sessionID.uuidString).tex")
    }

    /// The shown file, as the numbers know it.
    private var numberedPath: String {
        SourceMap.canonicalPath(fileURL ?? numberedFile)
    }

    private func currentSources() -> @Sendable () -> NumberSources {
        let main = numberedFile
        var texts = openFileTexts
        texts[numberedPath] = text
        let files = project?.tree.files.map(\.url) ?? []
        let packages = files.filter { ["sty", "cls"].contains($0.pathExtension.lowercased()) }
        let bibliographies = files.filter { $0.pathExtension.lowercased() == "bib" }
        return { [texts] in NumberSources.load(main: main, openTexts: texts, packages: packages, bibliographies: bibliographies) }
    }

    /// Keeps the source that TeX is about to read, to know later what the numbers are of.
    func numbersWillTypeset() {
        let load = currentSources()
        numbers.typesetSources = Task.detached(priority: .utility) { load() }
    }

    /// Reads the numbers again if there was a typesetting since, and the files they are
    /// compared with.
    func loadNumbers(afterTypesetting: Bool = false) {
        let main = numberedFile
        let identity = fileURL == nil ? sessionID.uuidString : SourceMap.canonicalPath(main)
        let directory = BuildNaming.buildRoot.appending(path: BuildNaming.buildKey(for: identity), directoryHint: .isDirectory)
        let jobName = BuildNaming.jobName(for: fileURL == nil ? displayName : main.deletingPathExtension().lastPathComponent)
        // Not the source of a chapter that was typeset alone.
        let typeset = afterTypesetting && lastBuildDirectory?.filePath == directory.filePath ? numbers.typesetSources : nil
        if afterTypesetting { numbers.typesetSources = nil }
        let load = currentSources()
        let known = numbers.holds(directory.filePath, at: PrintedDocument.auxDate(directory, jobName: jobName)) ? numbers.document : nil
        let previous = numbers.loading
        numbers.loading = Task { [weak self] in
            // One after the other: the one before may have the source that was typeset.
            await previous?.value
            let (sources, document) = await Task.detached(priority: .userInitiated) { () -> (NumberSources, PrintedDocument?) in
                let sources = load()
                let typeset = await typeset?.value
                if typeset == nil, let known { return (sources, known) }
                return (sources, PrintedDocument.load(directory: directory, jobName: jobName, typeset: typeset, current: sources))
            }.value
            guard let self, !Task.isCancelled, SourceMap.canonicalPath(self.numberedFile) == SourceMap.canonicalPath(main) else { return }
            self.numbers.take(sources, document: document, from: directory.filePath)
            self.updateLivePreview()
        }
    }

    // MARK: - What is shown

    func numbered(_ elements: [VisualElement]) -> [VisualElement] {
        numbers.commandFormulas = elements.flatMap { $0.label?.runs ?? [] }.compactMap(\.region)
        return numbers.number(elements, path: numberedPath, text: text)
    }

    /// The shown file's formulas, drawings, tables and floats, with their numbers.
    func numberedMathRegions() -> [MathRegion] {
        numbers.number(MathScanner.scan(text), path: numberedPath, text: text)
    }

    /// The drawing or table of an included file, with its caption's number.
    func numbered(_ preview: InclusionPreview, at url: URL?) -> InclusionPreview {
        guard let url, let block = preview.block, block.isFloat else { return preview }
        let path = SourceMap.canonicalPath(url)
        guard let text = numbers.text(of: path) else { return preview }
        var preview = preview
        preview.block = numbers.number([block], path: path, text: text).first
        return preview
    }
}
