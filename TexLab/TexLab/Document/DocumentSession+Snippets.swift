//
//  DocumentSession+Snippets.swift
//  TexLab
//

import AppKit
import Foundation
import Observation

// External TexLab specialist
/// What a window knows about snippets: those its project gives, the one being saved, and
/// the one suggested.
@Observable
final class SessionSnippets {
    /// From the project's sources, as last read.
    var project = ProjectSnippets()
    /// The project the writer's snippets are kept for; nil for an untitled document.
    var projectKey: String?
    /// The selection being saved as a snippet.
    var draft: SnippetDraft?
    var isSaving = false
    var isShowingManager = false
    /// The snippet My Snippets opens at.
    var managedSnippet: PersonalSnippet.ID?
    /// A structure typed several times, offered in the status bar.
    var suggestion: RepeatedStructure?
    /// A snippet just made, to say how it's typed.
    var justSaved: PersonalSnippet?

    @ObservationIgnored var task: Task<Void, Never>?
    @ObservationIgnored var noticeTask: Task<Void, Never>?
    /// The document last read, and its revision when it came on screen: suggestions follow
    /// typing, not opening a file.
    @ObservationIgnored var shown: (document: ObjectIdentifier, revision: Int)?
    @ObservationIgnored var lastRead: Int?

    static let suggestsKey = "suggestsSnippets"
    static var makesSuggestions: Bool {
        UserDefaults.standard.object(forKey: suggestsKey) as? Bool ?? true
    }
}

extension DocumentSession {
    /// The writer's snippets that apply here.
    var ownSnippets: [PersonalSnippet] {
        SnippetStore.shared.snippets(for: snippets.projectKey)
    }

    /// The environments the project defines, as snippets. Its commands are in the
    /// completion list already, with braces for their arguments.
    var environmentSnippets: [PersonalSnippet] {
        snippets.project.automatic.filter { !$0.name.hasPrefix("\\") }
    }

    /// What a new trigger can't be.
    var takenTriggers: Set<String> {
        Set(ownSnippets.map(\.trigger)).union(LaTeXCatalog.allCommands).union(snippets.project.ownNames)
    }

    func insertSnippet(_ snippet: PersonalSnippet) {
        editor.focus()
        editor.textView?.insert(snippet.template, named: snippet.name)
    }

    // MARK: - Reading the project

    /// Reads the project for snippets in the background, once typing pauses.
    func updateProjectSnippets() {
        snippets.task?.cancel()
        guard supportsVisualEditor, let currentDocument else { return }
        let identity = ObjectIdentifier(currentDocument)
        if snippets.shown?.document != identity {
            snippets.shown = (identity, textRevision)
            snippets.suggestion = nil
        }
        // A chapter's project is known a moment after the chapter.
        let key = project.flatMap { $0.mainFile ?? fileURL }.map(SourceMap.canonicalPath)
        if snippets.projectKey != key { snippets.projectKey = key }

        let text = text
        let revision = textRevision
        let openTexts = openFileTexts
        let own = fileURL.map(SourceMap.canonicalPath)
        let parts = (project?.parts ?? []).filter { $0.kind != .bibliography }.map(\.url)
        let packages = (project?.tree.files ?? []).map(\.url).filter { ["sty", "cls"].contains($0.pathExtension.lowercased()) }
        let lastRead = snippets.lastRead
        snippets.task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .utility) { () -> (Int, ProjectSnippets)? in
                var seen = Set([own].compactMap { $0 })
                func texts(_ urls: [URL]) -> [String] {
                    urls.compactMap { url in
                        let path = SourceMap.canonicalPath(url)
                        return seen.insert(path).inserted ? openTexts[path] ?? ProjectIndex.contents(of: url) : nil
                    }
                }
                let others = texts(parts)
                let definitions = texts(packages)
                var hasher = Hasher()
                hasher.combine(text)
                hasher.combine(others)
                hasher.combine(definitions)
                let hash = hasher.finalize()
                guard hash != lastRead else { return nil }
                return (hash, SnippetDetector.snippets(current: text, others: others, definitions: definitions))
            }.value
            guard !Task.isCancelled, let self, let (hash, found) = result else { return }
            self.snippets.lastRead = hash
            self.snippets.project = found
            if self.textRevision == revision {
                self.suggestSnippetIfUseful()
            }
        }
    }

    // MARK: - Suggestions

    /// Offers the structure that was just typed if it's one that keeps coming back: in the
    /// status bar, where it's in nobody's way, once for each structure and seldom.
    private func suggestSnippetIfUseful() {
        let store = SnippetStore.shared
        guard SessionSnippets.makesSuggestions, UserDefaults.standard.bool(forKey: SettingsKey.showsStatusBar),
              snippets.suggestion == nil, snippets.justSaved == nil, !snippets.isSaving, !snippets.isShowingManager,
              let shown = snippets.shown, textRevision != shown.revision,
              let edited = editor.textView?.lastEditLocation else { return }
        guard let structure = suggestedStructures.first(where: { structure in
            structure.ranges.contains { edited >= $0.location && edited <= NSMaxRange($0) + 2 } && store.mayOffer(structure.id)
        }) else { return }
        store.noteOffered(structure.id)
        snippets.suggestion = structure
        dismissNotice(after: .seconds(120))
    }

    /// What is typed again and again and isn't a snippet yet, with names and triggers.
    var suggestedStructures: [RepeatedStructure] {
        let store = SnippetStore.shared
        let known = Set(ownSnippets.map(\.template.shape))
        var taken = takenTriggers
        return snippets.project.repeated.filter { !known.contains($0.snippet.template.shape) && !store.declined.contains($0.id) }.map { structure in
            var structure = structure
            structure.snippet.trigger = SnippetNamer.trigger(for: structure.snippet.name, avoiding: taken)
            taken.insert(structure.snippet.trigger)
            return structure
        }
    }

    /// One click: the snippet is there, and the status bar says how to type it.
    @discardableResult
    func makeSnippet(from structure: RepeatedStructure) -> PersonalSnippet {
        let snippet = structure.snippet
        SnippetStore.shared.put(snippet, in: defaultProject(for: snippet.template))
        snippets.suggestion = nil
        announce(snippet)
        return snippet
    }

    func declineSuggestion(_ structure: RepeatedStructure) {
        SnippetStore.shared.decline(structure.id)
        snippets.suggestion = nil
    }

    func announce(_ snippet: PersonalSnippet) {
        snippets.justSaved = snippet
        dismissNotice(after: .seconds(10))
    }

    private func dismissNotice(after delay: Duration) {
        snippets.noticeTask?.cancel()
        snippets.noticeTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.snippets.suggestion = nil
            self?.snippets.justSaved = nil
        }
    }

    // MARK: - Saving one

    /// Insert ▸ Save as Snippet…: the selection, or with nothing selected the environment
    /// around the insertion point.
    func beginSnippetFromSelection() {
        let string = text as NSString
        var range = editor.selectedRange
        if range.length == 0 {
            range = Self.environment(around: range.location, in: text) ?? range
        }
        guard supportsVisualEditor, shownPicture == nil, range.length > 0, NSMaxRange(range) <= string.length else {
            NSSound.beep()
            return
        }
        let selection = string.substring(with: range)
        guard selection.contains(where: { !$0.isWhitespace }) else {
            NSSound.beep()
            return
        }
        snippets.draft = SnippetDraft(selection: selection, similarIn: snippets.project.documents, projectCommands: snippets.project.ownNames)
        snippets.isSaving = true
    }

    private static func environment(around location: Int, in text: String) -> NSRange? {
        var found: NSRange?
        func visit(_ nodes: [SourceNode]) {
            for node in nodes where node.range.location <= location && location <= NSMaxRange(node.range) {
                guard case .environment(let name, _, let body) = node.kind else { continue }
                if name != "document" { found = node.range }
                visit(body)
            }
        }
        visit(SourceParser.nodes(in: text))
        return found
    }

    /// Where a snippet belongs unless the writer says otherwise: in the project if it uses
    /// what the project defines, or else everywhere.
    func defaultProject(for template: SnippetTemplate) -> String? {
        guard let key = snippets.projectKey else { return nil }
        for node in SourceParser.nodes(in: template.text { _ in "" }) where uses(node) { return key }
        return nil
    }

    private func uses(_ node: SourceNode) -> Bool {
        let own = snippets.project.ownNames
        switch node.kind {
        case .command(let name, let arguments): return own.contains(name) || arguments.contains { $0.body.contains(where: uses) }
        case .environment(let name, _, let body): return own.contains(name) || body.contains(where: uses)
        case .math(_, let body, _), .group(let body): return body.contains(where: uses)
        default: return false
        }
    }

    /// Why `trigger` can't be used, or nil if it can.
    func problem(withTrigger trigger: String, for id: PersonalSnippet.ID?) -> String? {
        if let other = ownSnippets.first(where: { $0.trigger == trigger && $0.id != id && !trigger.isEmpty }) {
            return String(localized: "“\(other.name)” uses this already.")
        }
        if LaTeXCatalog.allCommands.contains(trigger) {
            return String(localized: "\\\(trigger) is a LaTeX command.")
        }
        return nil
    }
}

extension SourceEditor.Coordinator {
    @objc func saveAsSnippet(_ sender: NSMenuItem) {
        parent.session.beginSnippetFromSelection()
    }
}
