//
//  FinalChecker.swift
//  TexLab
//
//  External TexLab specialist
//

import CoreGraphics
import Foundation

// External TexLab specialist
/// What the final check looks over: the main file and how to typeset it, with the text of
/// every file open in the window, saved or not.
nonisolated struct FinalCheckInput: Sendable {
    /// Nil for a document that hasn't been saved.
    var mainFile: URL?
    var mainText: String
    var encoding: String.Encoding = .utf8
    /// The text of files open in the window, by canonical path.
    var openTexts: [String: String] = [:]
    /// Those TeX can't read from the disk yet.
    var unsavedFiles: [OpenFileText] = []
    var name = "document"
    var defaultEngine = TypesettingEngine.pdfLaTeX
    /// Nil when TeX isn't installed.
    var distribution: TeXDistribution?
    var usesLatexmk = true
    var allowsShellEscape = false
    /// A folder of the check's own, so the preview's files stay as they are.
    var buildDirectory: URL
    /// The dictionaries the Mac has.
    var spellingLanguages: Set<String> = []
}

/// Looks over a whole document before it is handed in. It reads and typesets; it never
/// changes anything.
nonisolated enum FinalChecker {
    typealias Spelling = @Sendable ([String], FinalCheckLanguage) async -> [FinalCheckMisspelling]

    /// Runs the whole check away from the main thread. Nil if it was cancelled.
    @concurrent
    static func run(
        _ input: FinalCheckInput,
        progress: @escaping @Sendable (FinalCheckStage) -> Void = { _ in },
        spelling: Spelling
    ) async -> FinalCheckReport? {
        progress(.reading)
        var report = FinalCheckReport()
        report.name = input.name
        let document = FinalCheckDocument(input)
        report.texts = document.texts
        guard !Task.isCancelled else { return nil }

        progress(.typesetting)
        let typeset = await self.typeset(input)
        guard !Task.isCancelled else { return nil }
        let result: TypesetResult?
        switch typeset {
        case .success(let value):
            result = value
            report.typeset = value.pdfData == nil ? .noPDF : .fresh
        case .failure(let reason):
            result = nil
            report.typeset = .notRun(reason.message)
        }

        progress(.pages)
        var findings = document.referenceFindings(log: result.map(FinalCheckLog.init))
        findings += await document.fileFindings(result: result, distribution: input.distribution, buildDirectory: input.buildDirectory)
        findings += document.leftoverFindings()
        findings += document.titleFindings()
        if let result {
            findings += document.typesettingFindings(result)
            findings += document.layoutFindings(result)
        } else {
            // TeX can't say what is wrong, so the live checks do.
            findings += document.balanceFindings()
        }
        guard !Task.isCancelled else { return nil }

        progress(.spelling)
        findings += document.repeatedWordFindings()
        findings += await document.spellingFindings(available: input.spellingLanguages, check: spelling)
        guard !Task.isCancelled else { return nil }

        report.findings = document.ordered(findings)
        report.pictures = document.pictureDates()
        report.facts.words = document.sources.reduce(0) { $0 + FinalCheckWriting.wordCount(of: $1) }
        if let data = result?.pdfData {
            report.pdf = data
            report.facts.fileSize = data.count
            report.facts.pdfDate = Date()
            report.facts.pages = pageCount(of: data)
        }
        report.date = Date()
        return report
    }

    private struct Failure: Error { var message: String }

    /// Typesets the main file from nothing, so no old reference or page number survives.
    private static func typeset(_ input: FinalCheckInput) async -> Result<TypesetResult, Failure> {
        guard let distribution = input.distribution else {
            return .failure(Failure(message: String(localized: "TeX isn’t installed, or TexLab can’t find it.")))
        }
        let engine = MagicComments(text: input.mainText).program ?? input.defaultEngine
        guard distribution.supports(engine) else {
            return .failure(Failure(message: String(localized: "\(engine.displayName) isn’t installed.")))
        }
        try? FileManager.default.removeItem(at: input.buildDirectory)
        // TeX doesn't make folders for the chapters \include reads.
        for folder in FinalCheckDocument.includeFolders(in: input.mainText) {
            try? FileManager.default.createDirectory(at: input.buildDirectory.appending(path: folder), withIntermediateDirectories: true)
        }
        let result = await Typesetter.run(TypesetRequest(
            source: input.mainText,
            encoding: input.encoding,
            documentURL: input.mainFile,
            rootURL: nil,
            engine: engine,
            distribution: distribution,
            usesLatexmk: input.usesLatexmk,
            allowsShellEscape: input.allowsShellEscape,
            buildDirectory: input.buildDirectory,
            jobName: BuildNaming.jobName(for: input.name),
            openFiles: input.unsavedFiles
        ))
        if case .couldNotStart(let message) = result.status { return .failure(Failure(message: message)) }
        return .success(result)
    }

    private static func pageCount(of data: Data) -> Int? {
        CGDataProvider(data: data as CFData).flatMap { CGPDFDocument($0) }?.numberOfPages
    }
}

/// What TeX's log says about references and files, once it has settled.
nonisolated struct FinalCheckLog: Sendable {
    /// Whether TeX read the document to its end and its references stopped changing. Until
    /// then every reference looks undefined.
    var isSettled: Bool
    var undefinedReferences: Set<String> = []
    var undefinedCitations: Set<String> = []
    var duplicateLabels: Set<String> = []
    /// Files TeX didn't find, without their extension.
    var missingFiles: Set<String> = []
    var missingCharacters: [String] = []

    private static let undefinedPattern = try! NSRegularExpression(pattern: #"(Hyper reference|Reference|Citation) [`']([^'\n]+)'[^\n]*undefined"#)
    private static let duplicatePattern = try! NSRegularExpression(pattern: #"Label [`']([^'\n]+)' multiply defined"#)
    private static let missingFilePattern = try! NSRegularExpression(pattern: #"(?:File [`']([^'\n]+)' not found|No file ([^\n]+?)\.$)"#, options: [.anchorsMatchLines])
    private static let missingCharacterPattern = try! NSRegularExpression(pattern: #"Missing character: There is no (\S+)"#)

    init(_ result: TypesetResult) {
        let log = result.log
        isSettled = result.pdfData != nil && result.status != .timedOut && !log.contains("Fatal error occurred")
            && !log.contains("Label(s) may have changed")
        let string = log as NSString
        let whole = NSRange(location: 0, length: string.length)
        for match in Self.undefinedPattern.matches(in: log, range: whole) {
            let key = string.substring(with: match.range(at: 2))
            if string.substring(with: match.range(at: 1)) == "Citation" { undefinedCitations.insert(key) } else { undefinedReferences.insert(key) }
        }
        for match in Self.duplicatePattern.matches(in: log, range: whole) { duplicateLabels.insert(string.substring(with: match.range(at: 1))) }
        for match in Self.missingFilePattern.matches(in: log, range: whole) {
            let range = match.range(at: 1).location == NSNotFound ? match.range(at: 2) : match.range(at: 1)
            missingFiles.insert(Self.name(string.substring(with: range)))
        }
        for match in Self.missingCharacterPattern.matches(in: log, range: whole) {
            let character = string.substring(with: match.range(at: 1))
            if !missingCharacters.contains(character) { missingCharacters.append(character) }
        }
    }

    /// A file's name for comparing what the source and TeX call it.
    static func name(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        let known = ["tex", "pdf", "png", "jpg", "jpeg", "eps", "bib", "svg", "mps"]
        return (known.contains((name as NSString).pathExtension.lowercased()) ? (name as NSString).deletingPathExtension : name).lowercased()
    }
}
