//
//  FinalCheckController.swift
//  TexLab
//
//  External TexLab specialist
//

import AppKit
import Foundation
import Observation
import SwiftUI

// External TexLab specialist
/// The final check of one project window: runs it, remembers what it found and what the
/// user chose to ignore, and shows it in a panel.
///
/// The panel floats beside the editor rather than hanging from the window as a sheet: a
/// sheet blocks the text, and the point of the list is to work down it, fixing each thing
/// in the editor with the list still in view.
@Observable
final class FinalCheckController {
    @ObservationIgnored private weak var session: DocumentSession?
    @ObservationIgnored private var panel: FinalCheckPanel?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var revealTask: Task<Void, Never>?
    @ObservationIgnored private var observer: NSObjectProtocol?

    private(set) var report: FinalCheckReport?
    /// The step being done, while a check runs.
    private(set) var stage: FinalCheckStage?
    /// The finding shown last, and which of its places.
    private(set) var selection: FinalCheckFinding.ID?
    private(set) var placeIndex = 0
    private(set) var visited: Set<FinalCheckFinding.ID> = []
    private(set) var ignored: Set<String> = []
    private var learned: Set<String> = []
    /// Whether a file of the document was changed by another app since the check.
    private(set) var changedOnDisk = false

    init(session: DocumentSession) {
        self.session = session
    }

    // MARK: - Showing it

    /// Typeset ▸ Final Check…: shows the panel, and checks at once.
    func show() {
        guard let session else { return }
        let panel = panel ?? FinalCheckPanel(controller: self, session: session)
        self.panel = panel
        if !panel.isVisible { panel.place(beside: session.windowController?.window ?? session.editor.textView?.window) }
        // In front, while the editor keeps the keyboard.
        panel.orderFront(nil)
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lookForChangesOnDisk() }
            }
        }
        if stage == nil, report == nil || isOutOfDate { check() }
    }

    func close() {
        cancel()
        revealTask?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        panel?.close()
        panel = nil
    }

    /// The panel was closed: nobody waits for the result.
    func panelDidClose() {
        cancel()
    }

    // MARK: - Checking

    func check() {
        guard let input else { return }
        task?.cancel()
        ignored = FinalCheckIgnored.ids(for: input.mainFile)
        learned = []
        stage = .reading
        let id = UUID()
        runID = id
        task = Task { [weak self] in
            let report = await FinalChecker.run(input) { [weak self] stage in
                let controller = self
                Task { @MainActor in controller?.advance(to: stage, of: id) }
            } spelling: { words, language in
                await FinalCheckSpelling.misspelled(words, in: language)
            }
            guard let self, self.runID == id else { return }
            self.stage = nil
            self.runID = nil
            guard let report else { return }
            self.report = report
            self.changedOnDisk = false
            self.visited = []
            self.selection = nil
            self.placeIndex = 0
        }
    }
    @ObservationIgnored private var runID: UUID?

    private func advance(to stage: FinalCheckStage, of id: UUID) {
        guard runID == id, let current = self.stage, stage.rawValue > current.rawValue else { return }
        self.stage = stage
    }

    func cancel() {
        task?.cancel()
        runID = nil
        stage = nil
    }

    /// The whole document as the window has it, unsaved changes included.
    private var input: FinalCheckInput? {
        guard let session else { return nil }
        let defaults = UserDefaults.standard
        // A chapter is checked with the document it belongs to.
        var main = session.project?.mainFile ?? session.fileURL
        if let root = MagicComments(text: session.text).root, let folder = session.documentDirectory {
            let url = folder.appending(path: root).standardizedFileURL
            if FileManager.default.fileExists(atPath: url.filePath) { main = url }
        }
        var text = session.text
        var encoding = session.encoding
        if let url = main, session.fileURL.map(SourceMap.canonicalPath) != SourceMap.canonicalPath(url) {
            if let document = session.documents.first(where: { $0.matches(url) }) {
                text = document.text
                encoding = document.encoding
            } else if let data = try? Data(contentsOf: url), let decoded = try? TextDecoding.decode(data) {
                text = decoded.text
                encoding = decoded.encoding
            } else {
                main = session.fileURL
            }
        }
        let identity = main.map(SourceMap.canonicalPath) ?? session.sessionID.uuidString
        return FinalCheckInput(
            mainFile: main,
            mainText: text,
            encoding: encoding,
            openTexts: session.openFileTexts,
            unsavedFiles: session.documents.compactMap { document in
                guard document.isDocumentEdited || document.hasUnautosavedChanges, let url = document.fileURL,
                      main.map(SourceMap.canonicalPath) != SourceMap.canonicalPath(url) else { return nil }
                return OpenFileText(url: url, text: document === session.currentDocument ? session.text : document.text, encoding: document.encoding)
            },
            name: main?.deletingPathExtension().lastPathComponent ?? session.displayName,
            defaultEngine: session.defaultEngine,
            distribution: TeXDistribution.locate(customPath: defaults.string(forKey: SettingsKey.texBinPath) ?? ""),
            usesLatexmk: defaults.bool(forKey: SettingsKey.usesLatexmk),
            allowsShellEscape: defaults.bool(forKey: SettingsKey.allowsShellEscape),
            buildDirectory: BuildNaming.buildRoot.appending(path: BuildNaming.buildKey(for: identity) + "-check", directoryHint: .isDirectory),
            spellingLanguages: FinalCheckSpelling.availableLanguages
        )
    }

    // MARK: - What it found

    private func isHidden(_ finding: FinalCheckFinding) -> Bool {
        finding.canBeIgnored && ignored.contains(finding.id)
    }

    var findings: [FinalCheckFinding] {
        (report?.findings ?? []).filter { !isHidden($0) && !($0.word.map(learned.contains) ?? false) }
    }

    var ignoredFindings: [FinalCheckFinding] {
        (report?.findings ?? []).filter(isHidden)
    }

    var verdict: FinalCheckVerdict? {
        report.map { FinalCheckVerdict(findings: findings, typeset: $0.typeset) }
    }

    /// Whether the document has changed since it was checked.
    var isOutOfDate: Bool {
        guard let report, let session else { return false }
        if changedOnDisk { return true }
        // Read for its changes; the text itself isn't observed.
        _ = session.textRevision
        for document in session.documents {
            guard let checked = report.texts[document.path ?? ""] else { continue }
            if checked != (document === session.currentDocument ? session.text : document.text) { return true }
        }
        return false
    }

    /// Notices chapters and pictures changed in other apps.
    func lookForChangesOnDisk() {
        guard let report, let session, !changedOnDisk else { return }
        let open = Set(session.documents.compactMap(\.path))
        let texts = report.texts.contains { path, text in
            !path.isEmpty && !open.contains(path) && ProjectIndex.contents(of: URL(filePath: path)) != text
        }
        changedOnDisk = texts || report.pictures.contains { url, date in FinalCheckDocument.date(of: url) != date }
    }

    // MARK: - Working down the list

    /// Shows a finding in the editor, at one of its places.
    func reveal(_ finding: FinalCheckFinding, place: Int = 0) {
        selection = finding.id
        visited.insert(finding.id)
        guard finding.locations.indices.contains(place), let session else { return }
        placeIndex = place
        let location = finding.locations[place]
        revealTask?.cancel()
        guard let file = location.file else {
            show(location, in: session)
            return
        }
        if session.isShowing(file) {
            show(location, in: session)
            return
        }
        // The text as it is now says which line it has moved to.
        let text = session.textOfFile(file) ?? ""
        session.open(file, line: Self.line(of: location, in: text))
        revealTask = Task { [weak self, weak session] in
            // A file that isn't open yet takes a moment.
            for _ in 0..<60 {
                guard !Task.isCancelled, let session else { return }
                if session.isShowing(file) {
                    self?.show(location, in: session)
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func show(_ location: FinalCheckFinding.Location, in session: DocumentSession) {
        session.closePicture()
        let text = session.text as NSString
        let line = Self.line(of: location, in: session.text)
        if let match = location.match, !match.isEmpty {
            var start = 0
            for _ in 1..<max(line, 1) {
                let next = NSMaxRange(text.lineRange(for: NSRange(location: start, length: 0)))
                guard next < text.length else { break }
                start = next
            }
            let found = text.range(of: match, range: text.lineRange(for: NSRange(location: start, length: 0)))
            if found.location != NSNotFound {
                session.editor.reveal(location: found.location, length: found.length)
                session.editor.textView?.window?.makeKey()
                return
            }
        }
        session.editor.revealLine(line)
        // So the mistake can be fixed by typing straight away.
        session.editor.textView?.window?.makeKey()
    }

    /// The line a place is on now: the nearest one with the text it had.
    static func line(of location: FinalCheckFinding.Location, in text: String) -> Int {
        let lines = text.components(separatedBy: "\n")
        func matches(_ line: Int) -> Bool {
            lines.indices.contains(line - 1) && lines[line - 1].trimmingCharacters(in: .whitespacesAndNewlines) == location.lineText
        }
        guard !location.lineText.isEmpty, !matches(location.line) else { return min(max(location.line, 1), lines.count) }
        for distance in 1..<max(lines.count, 2) {
            if matches(location.line - distance) { return location.line - distance }
            if matches(location.line + distance) { return location.line + distance }
        }
        return min(max(location.line, 1), lines.count)
    }

    /// Shows the finding after or before the last one shown.
    func step(by step: Int) {
        let all = findings.filter { !$0.locations.isEmpty }
        guard !all.isEmpty else { return }
        let index = all.firstIndex { $0.id == selection }.map { ($0 + step + all.count) % all.count } ?? (step > 0 ? 0 : all.count - 1)
        reveal(all[index])
    }

    // MARK: - Deciding

    func ignore(_ finding: FinalCheckFinding) {
        guard finding.canBeIgnored else { return }
        ignored.insert(finding.id)
        FinalCheckIgnored.set(ignored, for: input?.mainFile)
    }

    func stopIgnoring(_ finding: FinalCheckFinding) {
        ignored.remove(finding.id)
        FinalCheckIgnored.set(ignored, for: input?.mainFile)
    }

    /// Adds the word to the Mac's own dictionary, as Learn Spelling does in any app.
    func learnSpelling(of finding: FinalCheckFinding) {
        guard let word = finding.word else { return }
        NSSpellChecker.shared.learnWord(word)
        learned.insert(word)
    }

    // MARK: - Export

    /// Whether the PDF the check made is the document as it is now.
    var canExport: Bool { report?.pdf != nil && stage == nil && !isOutOfDate }

    /// File ▸ Export PDF…, with the PDF that was checked rather than an older preview's.
    func exportPDF() {
        lookForChangesOnDisk()
        guard canExport, let report, let data = report.pdf, let session else { return }
        let identity = input?.mainFile.map(SourceMap.canonicalPath) ?? session.sessionID.uuidString
        let folder = BuildNaming.buildRoot.appending(path: BuildNaming.buildKey(for: identity)).appending(path: "Export", directoryHint: .isDirectory)
        let file = folder.appending(path: report.name + ".pdf")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            session.presentError(error)
            return
        }
        session.pdfFileURL = file
        (session.windowController?.window ?? session.editor.textView?.window)?.makeKeyAndOrderFront(nil)
        session.isExportingPDF = true
    }
}

/// The findings the user chose to ignore, per project, in TexLab's own settings: nothing is
/// written into the user's folders.
enum FinalCheckIgnored {
    private static let key = "finalCheckIgnored"

    static func ids(for mainFile: URL?) -> Set<String> {
        guard let mainFile else { return [] }
        let all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:]
        return Set(all[SourceMap.canonicalPath(mainFile)] ?? [])
    }

    static func set(_ ids: Set<String>, for mainFile: URL?) {
        guard let mainFile else { return }
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:]
        all[SourceMap.canonicalPath(mainFile)] = ids.isEmpty ? nil : ids.sorted()
        UserDefaults.standard.set(all, forKey: key)
    }
}

extension DocumentSession {
    /// Shows the final check of the whole document, and starts it.
    func showFinalCheck() {
        let controller = finalCheck ?? FinalCheckController(session: self)
        finalCheck = controller
        controller.show()
    }
}
