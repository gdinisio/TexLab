//
//  DocumentSession+Setup.swift
//  TexLab
//
//  External TexLab specialist
//

import AppKit
import Foundation

/// What Document Setup was opened from.
struct DocumentSetupState {
    /// The chapter to go back to, when the setup is its main file's.
    var returnsTo: TeXDocument?
}

/// A file of the document whose text was read for Document Setup.
struct SetupFile {
    /// Nil for the file the editor shows.
    var url: URL?
    var name: String
    var text: String
}

/// Document Setup: the preamble as choices, in place of the text. A chapter has no preamble,
/// so its main file is put in the editor beneath, where every change is an ordinary
/// undoable edit, and the chapter comes back with Done.
extension DocumentSession {
    private var hasPreamble: Bool {
        text.contains("\\begin{document}") && supportsVisualEditor
    }

    /// The main file, when the shown file is a part of it.
    private var mainOfPart: URL? {
        guard let main = project?.mainFile, !isMainFile, supportsVisualEditor else { return nil }
        return main
    }

    var canShowDocumentSetup: Bool {
        documentSetup != nil || preambleState != nil || mainOfPart != nil || hasPreamble
    }

    func openDocumentSetup() {
        if Preamble(text).end != nil {
            shownPicture = nil
            documentSetup = DocumentSetupState()
            return
        }
        guard let main = mainOfPart else {
            NSSound.beep()
            return
        }
        let part = currentDocument
        Task { [weak self] in
            do {
                let document = try await TeXDocumentController.openForProject(main)
                guard let self, self.currentDocument === part else { return }
                if let owner = document.projectWindow, owner !== self.windowController {
                    owner.display(document)
                    owner.showWindow(nil)
                    owner.session.openDocumentSetup()
                    return
                }
                guard Preamble(document.text).end != nil else {
                    NSSound.beep()
                    return
                }
                self.show(document, recordsHistory: false)
                self.documentSetup = DocumentSetupState(returnsTo: part)
            } catch {
                self?.presentError(error)
            }
        }
    }

    func closeDocumentSetup() {
        guard let setup = documentSetup else { return }
        documentSetup = nil
        if let part = setup.returnsTo, documents.contains(where: { $0 === part }) {
            show(part, recordsHistory: false)
        }
        // Once the text is back in the window.
        DispatchQueue.main.async { [weak self] in
            self?.editor.focus()
        }
    }

    /// Closes the setup and shows what it doesn't change, in the main file's text.
    func showSetupSource(_ range: NSRange) {
        documentSetup = nil
        DispatchQueue.main.async { [weak self] in
            guard let self, NSMaxRange(range) <= (self.text as NSString).length else { return }
            self.editor.unfoldPreamble()
            self.editor.focus()
            self.editor.reveal(location: range.location, length: range.length)
        }
    }

    /// Writes a change into the text as one undoable step. Nothing is written if the text
    /// isn't what the change was worked out from.
    @discardableResult
    func applySetup(_ draft: PreambleDraft, from original: String, actionName: String) -> Bool {
        guard !draft.edits.isEmpty else { return true }
        guard text == original, editor.isAvailable else {
            NSSound.beep()
            return false
        }
        makeEdits(draft.edits, actionName: actionName)
        checkLiveIssues()
        return true
    }

    private func makeEdits(_ edits: [PreambleDraft.Edit], actionName: String) {
        let undoManager = currentDocument?.undoManager
        undoManager?.beginUndoGrouping()
        for edit in edits {
            let string = text as NSString
            guard NSMaxRange(edit.range) <= string.length, string.substring(with: edit.range) == edit.original else { break }
            editor.replace(edit.range, with: edit.text, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
        undoManager?.endUndoGrouping()
    }

    /// The text of the document: the shown file, and the files it includes.
    var setupFiles: [SetupFile] {
        var files = [SetupFile(url: nil, name: fileURL?.lastPathComponent ?? displayName, text: text)]
        var seen = Set([fileURL.map(SourceMap.canonicalPath) ?? ""])
        for part in project?.parts ?? [] where part.kind != .bibliography && seen.insert(SourceMap.canonicalPath(part.url)).inserted {
            if let contents = textOfFile(part.url) { files.append(SetupFile(url: part.url, name: part.url.lastPathComponent, text: contents)) }
        }
        return files
    }

    /// Whether every file the document includes could be read, so that something not found
    /// in them really isn't used.
    var readsWholeDocument: Bool {
        !(project?.parts ?? []).contains { $0.kind != .bibliography && textOfFile($0.url) == nil }
    }

    // MARK: - Renaming a command

    /// Renames a command in the preamble and everywhere the document uses it. One Undo
    /// takes it all back, in the other files too.
    func renameSetupCommand(_ name: String, to newName: String) {
        let actionName = String(localized: "Rename \\\(name)")
        let undoManager = currentDocument?.undoManager
        undoManager?.beginUndoGrouping()
        for file in setupFiles {
            guard let url = file.url else {
                makeEdits(Self.renaming(name, to: newName, in: file.text), actionName: actionName)
                continue
            }
            renameInFile(url, name, to: newName)
        }
        undoManager?.setActionName(actionName)
        undoManager?.endUndoGrouping()
        refreshProject()
    }

    private func renameInFile(_ url: URL, _ name: String, to newName: String) {
        guard let original = textOfFile(url) else { return }
        let edits = Self.renaming(name, to: newName, in: original)
        guard !edits.isEmpty else { return }
        let changed = edits.reduce(original as NSString) { $0.replacingCharacters(in: $1.range, with: $1.text) as NSString } as String
        swapContents(of: url, from: original, to: changed)
    }

    private func swapContents(of url: URL, from original: String, to changed: String) {
        modifyFile(at: url, actionName: String(localized: "Rename Command")) { current in
            current == original ? (NSRange(location: 0, length: (current as NSString).length), changed) : nil
        }
        currentDocument?.undoManager?.registerUndo(withTarget: self) { session in
            MainActor.assumeIsolated { session.swapContents(of: url, from: changed, to: original) }
        }
    }

    /// Last first, so each leaves the others where they are.
    static func renaming(_ name: String, to newName: String, in text: String) -> [PreambleDraft.Edit] {
        (SourceNames(text).commands[name] ?? []).reversed().map {
            PreambleDraft.Edit(range: NSRange(location: $0 + 1, length: (name as NSString).length), text: newName, original: name)
        }
    }

    // MARK: - Inserting

    /// Puts something a package has into the text being written: after going back to it,
    /// and never into the preamble.
    func insertFromSetup(_ snippet: Snippet, isMath: Bool) {
        closeDocumentSetup()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            var snippet = snippet
            if let begin = Preamble(self.text).end, self.editor.selectedRange.location <= begin + 15 {
                let close = (self.text as NSString).range(of: "\\end{document}", options: .backwards)
                if close.location != NSNotFound { self.editor.select(NSRange(location: close.location, length: 0))
                    snippet = Snippet(snippet.title, before: snippet.before, after: snippet.after + "\n")
                }
            }
            let wraps = isMath && !self.editor.isInsertionPointInMath
            self.editor.insert(wraps ? Snippet(snippet.title, before: "$" + snippet.before, after: snippet.after.hasSuffix("\n") ? snippet.after.dropLast() + "$\n" : snippet.after + "$") : snippet)
        }
    }
}
