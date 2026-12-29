//
//  ReferencesSidebar.swift
//  TexLab
//

import AppKit
import Foundation
import SwiftUI

/// The References navigator: every label and bibliography entry in the project.
/// Double-click one to refer to it at the insertion point, drag it into the text, or use
/// the context menu to go to its definition.
struct ReferencesSidebar: View {
    var session: DocumentSession

    private enum Kind: String, CaseIterable, Identifiable {
        case labels, bibliography
        var id: String { rawValue }
    }

    @State private var kind: Kind = .labels
    @State private var search = ""
    @State private var labelSelection: LabelDefinition.ID?
    @State private var entrySelection: BibEntry.ID?

    var body: some View {
        Group {
            switch kind {
            case .labels:
                labels
            case .bibliography:
                bibliography
            }
        }
        .fillsNavigator()
        .navigatorControls {
            Picker("Show", selection: $kind) {
                Text("Labels").tag(Kind.labels)
                Text("Bibliography").tag(Kind.bibliography)
            }
            .navigatorScope()
            NavigatorField("Filter", purpose: .filter, text: $search, help: kind == .labels ? "Filter by label or caption" : "Filter by key, author, title or year")
        }
    }

    private var query: String {
        search.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Labels

    @ViewBuilder
    private var labels: some View {
        let all = session.allLabels
        let groups = ReferencePicker.groups(all.filter { label in
            query.isEmpty || label.key.localizedCaseInsensitiveContains(query)
                || (label.context?.localizedCaseInsensitiveContains(query) ?? false)
        })
        if all.isEmpty {
            NavigatorMessage("No Labels", message: "Labels you add with \\label{…} appear here, from every file of the project.")
        } else if groups.isEmpty {
            NavigatorMessage.noMatches(for: query)
        } else {
            List(selection: $labelSelection) {
                ForEach(groups, id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.labels) { label in
                            LabelNavigatorRow(label: label)
                                .tag(label.id)
                                .draggable("\\\(label.preferredReferenceCommand){\(label.key)}")
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .contextMenu(forSelectionType: LabelDefinition.ID.self) { ids in
                if let label = all.first(where: { ids.contains($0.id) }) {
                    labelMenu(label)
                }
            } primaryAction: { ids in
                if let label = all.first(where: { ids.contains($0.id) }) {
                    session.insertCrossReference(to: label)
                }
            }
        }
    }

    @ViewBuilder
    private func labelMenu(_ label: LabelDefinition) -> some View {
        ForEach(ReferenceStyle.allCases.filter { $0 != .automatic }) { style in
            Button("Insert \\\(style.rawValue){\(label.key)}") {
                session.insertCrossReference(to: label, command: style.rawValue)
            }
        }
        Divider()
        Button("Show Definition") {
            session.reveal(label)
        }
        Button("Copy Label") {
            Pasteboard.copy(label.key)
        }
    }

    // MARK: - Bibliography

    @ViewBuilder
    private var bibliography: some View {
        let all = CitationPicker.unique(session.allBibEntries)
        let shown = all.filter { entry in
            query.isEmpty || [entry.key, entry.authors, entry.title, entry.year].contains { $0.localizedCaseInsensitiveContains(query) }
        }
        if all.isEmpty {
            NavigatorMessage("No Bibliography", message: "Entries from the project’s .bib files appear here. Add one with File ▸ New File in Project.")
        } else if shown.isEmpty {
            NavigatorMessage.noMatches(for: query)
        } else {
            List(shown, selection: $entrySelection) { entry in
                BibEntryNavigatorRow(entry: entry)
                    .tag(entry.id)
                    .draggable("\\cite{\(entry.key)}")
            }
            .listStyle(.sidebar)
            .contextMenu(forSelectionType: BibEntry.ID.self) { ids in
                if let entry = all.first(where: { ids.contains($0.id) }) {
                    entryMenu(entry)
                }
            } primaryAction: { ids in
                let keys = all.filter { ids.contains($0.id) }.map(\.key)
                session.insertCitation(keys: keys)
            }
        }
    }

    @ViewBuilder
    private func entryMenu(_ entry: BibEntry) -> some View {
        ForEach(["cite", "citep", "citet", "autocite"], id: \.self) { command in
            Button("Insert \\\(command){\(entry.key)}") {
                session.insertCitation(keys: [entry.key], command: command)
            }
        }
        Divider()
        Button("Show in Bibliography") {
            session.reveal(entry)
        }
        Button("Copy Key") {
            Pasteboard.copy(entry.key)
        }
    }
}

/// A label: its key, and where it's defined. The key stays whole as long as it can.
private struct LabelNavigatorRow: View {
    var label: LabelDefinition

    var body: some View {
        NavigatorRow(
            systemImage: label.kind.systemImage,
            title: Text(verbatim: label.key),
            truncation: .middle,
            detail: "\(fileName):\(label.line)"
        )
        .help(helpText)
    }

    private var fileName: String {
        label.file.map { ProjectFileKind.displayName(of: $0) } ?? String(localized: "This document")
    }

    /// What it labels, where it is, and what a double-click does.
    private var helpText: String {
        let action = String(localized: "Double-click or drag to insert a reference")
        return [label.context ?? "", "\(fileName):\(label.line)", action].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// A bibliography entry: its key and short citation, with its title below the key.
private struct BibEntryNavigatorRow: View {
    var entry: BibEntry

    var body: some View {
        NavigatorRow(
            systemImage: entry.systemImage,
            title: Text(verbatim: entry.key).fontWeight(.medium),
            truncation: .middle,
            detail: entry.shortCitation,
            subtitle: entry.title,
            subtitleLines: 2
        )
        .help(helpText)
    }

    private var helpText: String {
        let action = String(localized: "Double-click or drag to insert a citation")
        return [entry.title, entry.shortCitation, action].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// Copies text to the general pasteboard.
enum Pasteboard {
    static func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}
