//
//  SetupPackagesView.swift
//  TexLab
//
//  External TexLab specialist
//

import AppKit
import SwiftUI

/// The packages the document loads, what each does, what's inside, and every other one on
/// this Mac a search away.
struct SetupPackagesView: View {
    var session: DocumentSession
    var model: DocumentSetupModel

    @State private var search = ""
    @State private var opened: String?
    @State private var removing: String?
    @State private var results: [InstalledPackage] = []
    @FocusState private var isSearching: Bool

    private var loaded: [String] {
        var seen = Set<String>()
        return model.preamble.packageNames.filter { seen.insert($0).inserted }
    }

    private var query: String { search.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search", text: $search, prompt: Text(model.library.isEmpty ? "Search this document’s packages" : "Search \(model.library.count) packages on this Mac, such as “colour” or “chemistry”"))
                    .textFieldStyle(.plain)
                    .focused($isSearching)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear the search")
                }
            }
            .navigatorGlass()
            .padding(.horizontal, 20)
            .padding(.top, 8)
            Form {
                if query.isEmpty { loadedSection } else { resultSections }
            }
            .formStyle(.grouped)
        }
        .onAppear { isSearching = true }
        .task(id: "\(query) \(model.library.count)") {
            let query = query, library = model.library
            guard !query.isEmpty else { return }
            let found = await Task.detached { Self.matches(query, in: library) }.value
            if !Task.isCancelled { results = found }
        }
        .sheet(item: Binding(get: { removing.map(RemovedPackage.init) }, set: { removing = $0?.name })) { item in
            RemovePackageSheet(session: session, model: model, name: item.name)
        }
    }

    private nonisolated static func matches(_ query: String, in library: [InstalledPackage]) -> [InstalledPackage] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        func score(_ package: InstalledPackage) -> Int? {
            let name = package.name.lowercased()
            if name == words.joined() { return 0 }
            let known = LaTeXCatalog.packageDescriptions[package.name]
            if name.hasPrefix(words[0]), words.count == 1 { return known == nil ? 2 : 1 }
            let about = "\(name) \(known ?? "") \(package.summary)".lowercased()
            if words.allSatisfy(about.contains) { return known == nil ? 4 : 1 }
            return words.allSatisfy { about.contains($0) || package.details.lowercased().contains($0) } ? 5 : nil
        }
        return library.compactMap { package in score(package).map { ($0, package) } }
            .sorted { ($0.0, $0.1.name.count, $0.1.name) < ($1.0, $1.1.name.count, $1.1.name) }
            .prefix(60).map(\.1)
    }

    @ViewBuilder
    private var loadedSection: some View {
        Section {
            if loaded.isEmpty {
                Text("No packages yet. Each one teaches LaTeX something new, such as pictures or links. Search for what you need.")
                    .foregroundStyle(.secondary)
            }
            ForEach(loaded, id: \.self) { row($0) }
        } header: {
            Text("In This Document")
        } footer: {
            if !model.hasTeX {
                Text("LaTeX isn’t installed on this Mac, so only packages TexLab knows are explained. Settings ▸ Typesetting helps you find it.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var resultSections: some View {
        let mine = loaded.filter { name in name.localizedCaseInsensitiveContains(query) || model.summary(of: name).localizedCaseInsensitiveContains(query) }
        let others = results.filter { !loaded.contains($0.name) }
        if !mine.isEmpty { Section("In This Document") { ForEach(mine, id: \.self) { row($0) } } }
        if !others.isEmpty {
            Section("On This Mac") { ForEach(others) { row($0.name) } }
        } else if model.isLoadingLibrary {
            HStack { ProgressView().controlSize(.small); Text("Reading the packages on this Mac…").foregroundStyle(.secondary) }
        } else if mine.isEmpty {
            ContentUnavailableView.search(text: query)
        }
    }

    private func row(_ name: String) -> some View {
        let isLoaded = loaded.contains(name)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .snappy(duration: 0.2)) { opened = opened == name ? nil : name }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(opened == name ? 90 : 0))
                            .frame(width: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: model.summary(of: name)).lineLimit(2)
                            HStack(spacing: 6) {
                                Text(verbatim: name).font(.caption.monospaced())
                                if isLoaded, let usage = usage(of: name) { Text(verbatim: "· " + usage).font(.caption) }
                            }
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(name), \(model.summary(of: name))")
                .accessibilityHint(opened == name ? "Hides what’s inside" : "Shows what’s inside")
                if isLoaded {
                    Button("Remove") { removing = name }
                } else {
                    Button("Add") {
                        model.change(session, String(localized: "Add \(name)")) { $0.addPackage(name); return true }
                    }
                    .help("Load this package in the preamble, where it belongs")
                }
            }
            if opened == name { PackageDetail(session: session, model: model, name: name, isLoaded: isLoaded, problem: problem(with: name, isLoaded: isLoaded)) }
        }
    }

    private func usage(of name: String) -> String? {
        if PackageGuide.inBackground.contains(name) || DocumentFont.packages.contains(name) { return String(localized: "works in the background") }
        guard !model.files.isEmpty, model.contents[name] != nil else { return nil }
        let used = Set(model.uses(ofPackage: name).map(\.what)).sorted()
        if let first = used.first { return used.count == 1 ? String(localized: "used for \(first)") : String(localized: "used for \(first) and \(used.count - 1) more") }
        // Only when nothing could be hiding a use.
        let isNeeded = loaded.contains { PreambleDraft.loads($0, name) || PreambleDraft.needs[$0] == name }
        let isSure = PackageGuide.onlyByCommand.contains(name) && !isNeeded && model.page.otherFiles.isEmpty && session.readsWholeDocument && PreambleDraft(model.preamble).setupStatements(of: name).isEmpty
        return isSure ? String(localized: "not used here") : nil
    }

    private func problem(with name: String, isLoaded: Bool) -> String? {
        guard !isLoaded else { return nil }
        if let other = PackageGuide.conflicts.first(where: { $0.contains(name) })?.first(where: { $0 != name && loaded.contains($0) }) {
            return String(localized: "Doesn’t work together with \(other), which this document has.")
        }
        if PackageGuide.needsModernEngine.contains(name), session.engine == .pdfLaTeX { return String(localized: "Only works with XeLaTeX or LuaLaTeX. Choose one in Typeset ▸ Engine.") }
        return nil
    }
}

private struct RemovedPackage: Identifiable {
    var name: String
    var id: String { name }
}

/// What a package is, its options, and what's inside.
private struct PackageDetail: View {
    var session: DocumentSession
    var model: DocumentSetupModel
    var name: String
    var isLoaded: Bool
    var problem: String?

    @State private var showsAll = false
    @State private var filter = ""
    @State private var newOption = ""

    private var installed: InstalledPackage? { model.libraryByName[name] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if let details = installed?.details, !details.isEmpty {
                Text(verbatim: details).font(.callout).foregroundStyle(.secondary).lineLimit(6).help(details).textSelection(.enabled)
            }
            HStack(spacing: 12) {
                if let manual = installed?.manual {
                    Button("Open Manual", systemImage: "book") { NSWorkspace.shared.open(manual) }
                } else if !model.isLoadingLibrary {
                    Text(installed == nil ? "Not installed on this Mac" : "Its manual isn’t on this Mac").font(.caption).foregroundStyle(.secondary)
                }
                if isLoaded, PackageGuide.isOnPageTab(name) {
                    Text("Its main settings are on the Page tab.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if isLoaded { options }
            inside
        }
        .padding(.leading, 20)
        .padding(.bottom, 4)
        .task { await model.loadContents(of: name) }
    }

    // MARK: Options

    @ViewBuilder
    private var options: some View {
        let draft = PreambleDraft(model.preamble)
        let index = model.preamble.statement(loading: name)
        let isShared = draft.isEntangled(name)
        let list = index.map { model.preamble.options(in: model.preamble.statements[$0].argument(0)) ?? [] } ?? []
        let choices = PackageGuide.options[name] ?? []
        VStack(alignment: .leading, spacing: 8) {
            Text("Options").font(.headline)
            if isShared || index.map({ model.preamble.options(in: model.preamble.statements[$0].argument(0)) == nil }) == true {
                HStack {
                    Text("Loaded together with others, or only in some cases, so its options are edited in the source.").font(.callout).foregroundStyle(.secondary)
                    if let index { Button("Show in Source") { session.showSetupSource(model.preamble.statements[index].range) }.buttonStyle(.link) }
                }
            } else {
                ForEach(choices) { choice in
                    let current = list.last { $0.key == choice.key }
                    switch choice.kind {
                    case .toggle:
                        Toggle(choice.title, isOn: Binding(get: { current != nil && current?.plainValue != "false" }, set: { isOn in
                            change { isOn ? $0.setPackageOption(choice.key, to: nil, package: name) : $0.removePackageOptions([choice.key], package: name) }
                        }))
                        .toggleStyle(.checkbox)
                        .help(choice.key)
                    case .values(let values):
                        Picker(choice.title, selection: Binding(get: { current?.plainValue ?? "" }, set: { value in
                            change { value.isEmpty ? $0.removePackageOptions([choice.key], package: name) : $0.setPackageOption(choice.key, to: value, package: name) }
                        })) {
                            Text("Usual").tag("")
                            ForEach(values + (current?.plainValue.map { values.contains($0) ? [] : [$0] } ?? []), id: \.self) { Text(verbatim: $0).tag($0) }
                        }
                        .frame(maxWidth: 320)
                    }
                }
                ForEach(list.filter { option in !choices.contains { $0.key == option.key } }, id: \.range) { option in
                    HStack(spacing: 6) {
                        Text(verbatim: model.preamble.substring(option.range)).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                        Button { change { $0.removePackageOptions([option.key], package: name) } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help("Remove this option")
                            .accessibilityLabel("Remove the option \(option.key)")
                    }
                }
                HStack(spacing: 6) {
                    TextField("Other option", text: $newOption, prompt: Text("Another option from its manual"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                        .onSubmit(addOption)
                    Button("Add", action: addOption).disabled(newOption.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func change(_ body: (inout PreambleDraft) -> Bool) {
        model.change(session, String(localized: "Change \(name) Options"), body)
    }

    private func addOption() {
        let text = newOption.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, TeXInput.isBalanced(text), !text.contains("]"), !text.contains("[") else { return NSSound.beep() }
        let parts = text.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let value = parts.count > 1 ? (parts[1].contains(",") && !parts[1].hasPrefix("{") ? "{\(parts[1])}" : parts[1]) : nil
        change { $0.setPackageOption(parts[0], to: value, package: name) }
        newOption = ""
    }

    // MARK: What's inside

    @ViewBuilder
    private var inside: some View {
        if let contents = model.contents[name] {
            let all = contents.environments.map { ($0, true) } + contents.commands.map { ($0, false) }
            let explained = all.filter { $0.0.explanation != nil }
            let shown = (showsAll ? all : explained).filter { filter.isEmpty || $0.0.name.localizedCaseInsensitiveContains(filter) || ($0.0.explanation ?? "").localizedCaseInsensitiveContains(filter) }
            VStack(alignment: .leading, spacing: 6) {
                if all.isEmpty {
                    Text("Nothing to type: it works as soon as it’s loaded.").font(.callout).foregroundStyle(.secondary)
                } else {
                    HStack {
                        Text("What’s Inside").font(.headline)
                        Spacer(minLength: 8)
                        if showsAll, all.count > 12 {
                            TextField("Filter", text: $filter, prompt: Text("Filter")).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 140)
                        }
                    }
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(shown.prefix(300), id: \.0) { item, isEnvironment in itemRow(item, isEnvironment: isEnvironment) }
                    }
                    if all.count > explained.count {
                        Button(showsAll ? "Show Fewer" : explained.isEmpty ? "Show \(all.count) Commands" : "Show \(all.count - explained.count) More") { showsAll.toggle(); filter = "" }
                            .buttonStyle(.link)
                    }
                }
            }
        } else if model.hasTeX {
            ProgressView().controlSize(.small)
        }
    }

    private func itemRow(_ item: PackageContents.Item, isEnvironment: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: isEnvironment ? item.name : "\\" + item.name + String(repeating: "{…}", count: min(item.arguments ?? 0, 4)))
                .font(.callout.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
                .help(isEnvironment ? "\\begin{\(item.name)} … \\end{\(item.name)}" : "\\" + item.name)
                .frame(width: 170, alignment: .leading)
            Text(verbatim: item.explanation ?? (isEnvironment ? String(localized: "An environment, between \\begin and \\end") : ""))
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if isLoaded {
                Button { insert(item, isEnvironment: isEnvironment) } label: { Image(systemName: "text.insert") }
                    .buttonStyle(.borderless)
                    .help("Go back to the text and insert it")
                    .accessibilityLabel("Insert \(item.name)")
            }
        }
    }

    private func insert(_ item: PackageContents.Item, isEnvironment: Bool) {
        let isMath = PackageGuide.mathPackages.contains(name)
        if isEnvironment {
            let isPart = isMath && ["split", "aligned", "gathered", "alignedat", "cases", "dcases", "rcases", "multlined", "smallmatrix"].contains(item.name) || item.name.contains("matrix")
            session.insertFromSetup(Snippet(item.name, before: "\\begin{\(item.name)}\n\t", after: "\n\\end{\(item.name)}"), isMath: isPart)
            return
        }
        let count = item.arguments ?? LaTeXCatalog.argumentCount(of: item.name)
        let after = count > 0 ? "}" + String(repeating: "{\(Snippet.stop)}", count: count - 1) : ""
        session.insertFromSetup(Snippet(item.name, before: "\\" + item.name + (count > 0 ? "{" : ""), after: after), isMath: isMath && !PackageGuide.textCommands.contains(item.name))
    }
}

/// Asks before removing a package, naming what would stop working.
private struct RemovePackageSheet: View {
    var session: DocumentSession
    var model: DocumentSetupModel
    var name: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let places = model.uses(ofPackage: name)
        let setup = PreambleDraft(model.preamble).setupStatements(of: name).count
        let dependents = PreambleDraft(model.preamble).dependents(of: name)
        VStack(alignment: .leading, spacing: 12) {
            Text("Remove \(name)?").font(.headline)
            if places.isEmpty {
                Text(PackageGuide.onlyByCommand.contains(name) ? "This document doesn’t use any of its commands." : "TexLab found none of its commands in this document, but it may still change how things look.")
            } else {
                Text("^[\(places.count) place](inflect: true) in this document would stop working:")
                List(places.prefix(200)) { place in
                    HStack {
                        Text(verbatim: place.what).font(.callout.monospaced()).lineLimit(1)
                        Spacer()
                        Text(verbatim: place.line > 0 ? String(localized: "\(place.file), line \(place.line)") : place.file).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(height: min(CGFloat(places.count) * 26 + 16, 180))
            }
            if !dependents.isEmpty { Text("\(dependents.formatted(.list(type: .and))) can’t work without it, and will go too.").fixedSize(horizontal: false, vertical: true) }
            if setup > 0 { Text("^[\(setup) line](inflect: true) that only set it up will go too.").foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(places.isEmpty ? "Remove" : "Remove Anyway", role: .destructive) {
                    dismiss()
                    model.change(session, String(localized: "Remove \(name)")) { $0.removePackage(name); return true }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 400)
    }
}
