//
//  DocumentSetupView.swift
//  TexLab
//
//  External TexLab specialist
//

import AppKit
import Foundation
import Observation
import SwiftUI

/// What Document Setup shows, read from the text each time it changes.
@Observable
final class DocumentSetupModel {
    private(set) var text = ""
    private(set) var preamble = Preamble("")
    private(set) var page = PageSetup(Preamble(""))
    private(set) var commands: [SetupCommand] = []
    private(set) var theorems: [SetupTheorem] = []
    /// What each file uses, once counted.
    private(set) var files: [(file: SetupFile, names: SourceNames)] = []

    private(set) var library: [InstalledPackage] = []
    private(set) var libraryByName: [String: InstalledPackage] = [:]
    private(set) var isLoadingLibrary = true
    private(set) var hasTeX = true
    private(set) var contents: [String: PackageContents] = [:]
    /// Why the last change couldn't be made.
    var refusal: String?

    @ObservationIgnored private var countTask: Task<Void, Never>?

    private var distribution: TeXDistribution? {
        TeXDistribution.locate(customPath: UserDefaults.standard.string(forKey: SettingsKey.texBinPath) ?? "")
    }

    func read(_ session: DocumentSession) {
        text = session.text
        preamble = Preamble(text)
        page = PageSetup(preamble)
        commands = SetupCommand.all(in: preamble)
        theorems = SetupTheorem.all(in: preamble)
        let sources = session.setupFiles
        countTask?.cancel()
        countTask = Task { [weak self] in
            let counted = await Task.detached(priority: .userInitiated) { sources.map { ($0.text, SourceNames($0.text)) } }.value
            guard !Task.isCancelled else { return }
            self?.files = zip(sources, counted).map { ($0, $1.1) }
        }
    }

    func loadLibrary() async {
        guard let distribution else {
            hasTeX = false
            isLoadingLibrary = false
            return
        }
        library = await PackageLibrary.shared.packages(in: distribution)
        libraryByName = Dictionary(library.map { ($0.name, $0) }) { first, _ in first }
        isLoadingLibrary = false
        for name in Set(preamble.packageNames) { await loadContents(of: name) }
    }

    func loadContents(of name: String) async {
        guard contents[name] == nil, let distribution else { return }
        contents[name] = await PackageLibrary.shared.contents(of: name, in: distribution) ?? PackageContents()
    }

    /// Works out a change on a copy, then makes it in the text as one undoable step.
    @discardableResult
    func change(_ session: DocumentSession, _ actionName: String, _ body: (inout PreambleDraft) -> Bool) -> Bool {
        var draft = PreambleDraft(preamble)
        guard body(&draft) else {
            refusal = String(localized: "This is written in a way TexLab can’t change safely, so nothing was changed. You can edit it in the preamble.")
            return false
        }
        return session.applySetup(draft, from: text, actionName: actionName)
    }

    // MARK: - Uses

    struct Place: Identifiable, Hashable {
        var id: String
        var what: String
        var file: String
        var line: Int
    }

    /// Where the document uses a command, its own definition aside.
    func uses(of command: SetupCommand) -> [(file: SetupFile, location: Int)] {
        let definitions = Set(commands.filter { $0.name == command.name }.map(\.nameLocation))
        return files.flatMap { entry in
            (command.kind == .environment ? entry.names.environments : entry.names.commands)[command.name, default: []]
                .filter { entry.file.url != nil || !definitions.contains($0) }
                .map { (entry.file, $0) }
        }
    }

    func uses(ofEnvironment name: String) -> Int {
        files.reduce(0) { $0 + ($1.names.environments[name]?.count ?? 0) }
    }

    /// What the document uses of a package, and where.
    func uses(ofPackage package: String) -> [Place] {
        guard let contents = contents[package] else { return [] }
        // Its own commands, and LaTeX’s that packages also redefine.
        let own = Set(commands.filter { $0.kind != .change }.map(\.name)).union(["arraystretch", "arraycolsep", "tabcolsep"])
        let setup = PreambleDraft(preamble).setupStatements(of: package).map { preamble.statements[$0].range }
        var places: [Place] = []
        func add(_ names: [String], in entry: (file: SetupFile, names: SourceNames), environments: Bool) {
            for name in names where !own.contains(name) {
                for location in (environments ? entry.names.environments : entry.names.commands)[name] ?? [] {
                    if entry.file.url == nil, setup.contains(where: { NSLocationInRange(location, $0) }) { continue }
                    let line = (entry.file.text as NSString).substring(to: min(location, (entry.file.text as NSString).length)).reduce(1) { $0 + ($1.isNewline ? 1 : 0) }
                    places.append(Place(id: "\(entry.file.name)\(location)", what: environments ? name : "\\" + name, file: entry.file.name, line: line))
                }
            }
        }
        for entry in files {
            add(contents.commands.map(\.name), in: entry, environments: false)
            add(contents.environments.map(\.name), in: entry, environments: true)
            if package == "amsthm", entry.file.url == nil {
                places += theorems.filter { $0.numbering == .none }.map { Place(id: "theorem \($0.name)", what: "\\newtheorem*", file: entry.file.name, line: 0) }
            }
        }
        return places
    }

    /// What a package does, in a sentence.
    func summary(of package: String) -> String {
        LaTeXCatalog.packageDescriptions[package] ?? libraryByName[package]?.summary ?? String(localized: "No description on this Mac")
    }
}

/// Document Setup: the preamble as choices anyone can read, in place of the text.
struct DocumentSetupView: View {
    var session: DocumentSession
    var setup: DocumentSetupState

    enum Tab: String, CaseIterable, Identifiable {
        case page, packages, commands, theorems, snippets, other
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .page: "Page"
            case .packages: "Packages"
            case .commands: "Commands"
            case .theorems: "Theorems"
            case .snippets: "Snippets"
            case .other: "Other"
            }
        }
    }

    @State private var model = DocumentSetupModel()
    @AppStorage("documentSetupTab") private var tab = Tab.page

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ViewThatFits(in: .horizontal) {
                tabPicker.pickerStyle(.segmented).frame(minWidth: 470, maxWidth: 560)
                tabPicker.pickerStyle(.menu)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 4)
            content
                .frame(maxWidth: 820)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: session.textRevision, initial: true) {
            model.read(session)
        }
        .task {
            await model.loadLibrary()
        }
        .onCommand(Selector(("undo:"))) {
            session.undoBibliographyEdit()
        }
        .onCommand(Selector(("redo:"))) {
            session.redoBibliographyEdit()
        }
        .alert("Nothing Changed", isPresented: Binding(get: { model.refusal != nil }, set: { if !$0 { model.refusal = nil } })) {
            Button("OK") {}
        } message: {
            Text(verbatim: model.refusal ?? "")
        }
    }

    private var tabPicker: some View {
        Picker("Section", selection: $tab) {
            ForEach(Tab.allCases) { Text($0.title).tag($0) }
        }
        .labelsHidden()
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Document Setup")
                .fontWeight(.semibold)
                .fixedSize()
            Text(owner)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(owner)
            Spacer(minLength: 8)
            Button("Done") {
                session.closeDocumentSetup()
            }
            .keyboardShortcut(.cancelAction)
            .help("Go back to the text (Esc)")
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(height: 36)
    }

    /// Whose setup it is.
    private var owner: String {
        let name = session.fileURL?.lastPathComponent ?? session.displayName
        if let part = setup.returnsTo {
            return String(localized: "for \(name), the main file of \(part.state.name)")
        }
        return (session.project?.parts.filter { $0.kind == .included }.count ?? 0) > 0 ? String(localized: "for \(name) and the files it includes") : String(localized: "for \(name)")
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .page: SetupPageView(session: session, model: model)
        case .packages: SetupPackagesView(session: session, model: model)
        case .commands: SetupCommandsView(session: session, model: model)
        case .theorems: SetupTheoremsView(session: session, model: model)
        case .snippets: MySnippetsView(session: session)
        case .other: SetupOtherView(session: session, model: model)
        }
    }
}

// MARK: - Shared pieces

/// A setting's name with a line that says what it does.
struct SetupLabel: View {
    var title: LocalizedStringKey
    var explanation: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// What is shown for a setting TexLab can't read: who sets it, never a guess.
struct SetupUnclear: View {
    var session: DocumentSession
    var reason: String
    var range: NSRange

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(verbatim: reason)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
            Button("Show in Source") {
                session.showSetupSource(range)
            }
            .buttonStyle(.link)
        }
        .font(.callout)
    }
}

/// A field that writes its value when it's left or Return is pressed, and goes back to what
/// was there when the value can't be used.
struct SetupField: View {
    var label: LocalizedStringKey
    var value: String
    var prompt: String = ""
    var font: Font = .body
    /// The value to write, or nil to refuse it.
    var check: (String) -> String?
    var commit: (String) -> Void

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(label, text: $draft, prompt: Text(verbatim: prompt))
            .font(font)
            .focused($isFocused)
            .foregroundStyle(draft == value || check(draft) != nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.red))
            .onChange(of: value, initial: true) { draft = value }
            .onSubmit(write)
            .onChange(of: isFocused) { if !isFocused { write() } }
    }

    private func write() {
        guard draft != value else { return }
        if let checked = check(draft) {
            if checked != value { commit(checked) } else { draft = value }
        } else {
            NSSound.beep()
            draft = value
        }
    }
}

/// The parts of the preamble the other tabs don't show, as they're written.
private struct SetupOtherView: View {
    var session: DocumentSession
    var model: DocumentSetupModel

    private var others: [(range: NSRange, text: String)] {
        let preamble = model.preamble
        var known = Set(model.commands.map(\.statement)).union(model.theorems.map(\.statement))
        for index in preamble.statements.indices {
            let statement = preamble.statements[index]
            let isPage = ["documentclass", "geometry", "hypersetup", "pagestyle", "theoremstyle", "setmainfont", "onehalfspacing", "doublespacing", "singlespacing", "setstretch", "linespread", "fancyhf", "fancyhead", "fancyfoot", "lhead", "chead", "rhead", "lfoot", "cfoot", "rfoot"].contains(statement.command)
            if statement.isComplete, isPage || Preamble.loadingCommands.contains(statement.command) { known.insert(index) }
        }
        var rows = preamble.statements.indices
            .filter { !known.contains($0) && !preamble.statements[$0].isConditional }
            .map { preamble.statements[$0].range }
        rows += preamble.conditionals
        return rows.sorted { $0.location < $1.location }.map { ($0, preamble.substring($0)) }
    }

    var body: some View {
        if others.isEmpty {
            ContentUnavailableView("Nothing Else", systemImage: "checkmark.circle", description: Text("The other tabs show everything in this preamble."))
        } else {
            Form {
                Section {
                    ForEach(others, id: \.range) { item in
                        HStack(spacing: 12) {
                            Text(verbatim: item.text.split(whereSeparator: \.isNewline).prefix(2).joined(separator: "\n"))
                                .font(.callout.monospaced())
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .help(item.text)
                            Spacer(minLength: 8)
                            Button("Show in Source") {
                                session.showSetupSource(item.range)
                            }
                            .buttonStyle(.link)
                            .fixedSize()
                        }
                    }
                } footer: {
                    Text("Lines the other tabs don’t show. TexLab leaves them exactly as they are.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
    }
}
