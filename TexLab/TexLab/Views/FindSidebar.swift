//
//  FindSidebar.swift
//  TexLab
//

import Foundation
import SwiftUI

/// The Find navigator: searches every text file of the project, including changes to this
/// document that aren't saved yet. Selecting a result shows it in the editor.
struct FindSidebar: View {
    @Bindable var session: DocumentSession
    @State private var selection: SearchMatch.ID?
    /// The query last searched for, so “No Results” waits for the search of a new one.
    @State private var searchedQuery = ""

    var body: some View {
        results
            .fillsNavigator()
            .navigatorControls {
                NavigatorField("Find in Project", purpose: .search, text: $session.findQuery, help: "Search every LaTeX file, bibliography and package in the project", focusRequest: session.findFieldFocusRequest) {
                    optionsMenu
                }
                .onSubmit {
                    session.searchProject()
                }
            }
            .onChange(of: session.findOptions) {
                session.searchProject()
            }
            .task(id: session.findQuery) {
                // Search as you type, after a short pause; clear at once.
                if !session.findQuery.isEmpty {
                    try? await Task.sleep(for: .milliseconds(350))
                }
                guard !Task.isCancelled else { return }
                session.searchProject()
                searchedQuery = session.findQuery
            }
    }

    private var optionsMenu: some View {
        Menu {
            Toggle("Match Case", isOn: $session.findOptions.matchesCase)
            Toggle("Whole Words", isOn: $session.findOptions.wholeWords)
        } label: {
            // Filled and coloured while an option narrows the search.
            Image(systemName: hasOptions ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .foregroundStyle(hasOptions ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Search options")
        .accessibilityLabel("Search options")
    }

    private var hasOptions: Bool {
        session.findOptions != SearchOptions()
    }

    @ViewBuilder
    private var results: some View {
        if session.findQuery.isEmpty {
            NavigatorMessage("Search the Project", message: "Finds text in every LaTeX file, bibliography and package. ⇧⌘F starts a search from anywhere.")
        } else if session.findResults.isEmpty && !session.isSearchingProject && searchedQuery == session.findQuery {
            NavigatorMessage.noMatches(for: session.findQuery)
        } else {
            List(selection: $selection) {
                if let summary {
                    Text(verbatim: summary)
                        .font(.navigatorDetail)
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
                ForEach(session.findResults) { file in
                    Section {
                        ForEach(file.matches) { match in
                            SearchMatchRow(match: match)
                                .tag(match.id)
                        }
                    } header: {
                        NavigatorFileHeader(name: file.name, file: file.file)
                    }
                }
            }
            .listStyle(.sidebar)
            .onChange(of: selection) { _, newValue in
                guard let newValue, let match = session.findResults.lazy.flatMap(\.matches).first(where: { $0.id == newValue }) else { return }
                session.reveal(match)
            }
        }
    }

    /// How much was found; the last search's count stays while the next one runs.
    private var summary: String? {
        let count = session.findResults.reduce(0) { $0 + $1.matches.count }
        guard count > 0 else { return nil }
        let files = session.findResults.count
        let results = count == 1 ? String(localized: "1 result") : String(localized: "\(count) results")
        let places = files == 1 ? String(localized: "1 file") : String(localized: "\(files) files")
        return count >= ProjectSearch.maximumMatches
            ? String(localized: "The first \(results) in \(places)")
            : String(localized: "\(results) in \(places)")
    }
}

/// A result: the line, with the match in bold, and its number.
private struct SearchMatchRow: View {
    var match: SearchMatch

    var body: some View {
        NavigatorRow(title: Text(preview), titleLines: 2, detail: String(match.line), keepsDetail: true)
            .help(match.preview)
    }

    private var preview: AttributedString {
        var text = AttributedString(match.preview)
        if let lower = AttributedString.Index(match.previewMatch.lowerBound, within: text),
           let upper = AttributedString.Index(match.previewMatch.upperBound, within: text) {
            text[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
            text[lower..<upper].backgroundColor = Color.yellow.opacity(0.35)
        }
        return text
    }
}
