//
//  MySnippetsView.swift
//  TexLab
//

import Foundation
import SwiftUI

// External TexLab specialist
/// The writer's snippets, those the project gives, and what could be one: a list, and the
/// chosen one beside it or, where there's little room, below it. Fills whatever it's in.
struct MySnippetsView: View {
    private let session: DocumentSession
    private let store = SnippetStore.shared

    @State private var selection: PersonalSnippet.ID?
    @State private var deleted: (snippet: PersonalSnippet, project: String?, index: Int)?
    @AppStorage(SessionSnippets.suggestsKey) private var makesSuggestions = true

    init(session: DocumentSession) {
        self.session = session
        _selection = State(initialValue: session.snippets.managedSnippet)
    }

    var body: some View {
        VStack(spacing: 0) {
            if isEmpty {
                ContentUnavailableView {
                    Label("No Snippets Yet", systemImage: "text.badge.plus")
                } description: {
                    Text("Select something you write often, then choose Insert ▸ Save as Snippet…")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geometry in
                    if geometry.size.width >= 560 {
                        HStack(spacing: 0) {
                            list.frame(width: min(max(geometry.size.width * 0.36, 210), 300))
                            Divider()
                            detail
                        }
                    } else {
                        VStack(spacing: 0) {
                            list.frame(height: max(geometry.size.height * 0.4, 120))
                            Divider()
                            detail
                        }
                    }
                }
            }
            Divider()
            footer
        }
        .onAppear {
            session.snippets.managedSnippet = nil
            if find(selection) == nil { selection = all.first?.id }
        }
        .onChange(of: session.snippets.project.automatic.count) {
            if find(selection) == nil { selection = all.first?.id }
        }
    }

    // MARK: - What there is

    private var projectSnippets: [PersonalSnippet] {
        session.snippets.projectKey.flatMap { store.byProject[$0] } ?? []
    }

    private var automatic: [PersonalSnippet] { session.snippets.project.automatic }
    private var suggested: [RepeatedStructure] { session.suggestedStructures }

    private var all: [PersonalSnippet] {
        projectSnippets + store.everywhere + suggested.map(\.snippet) + automatic
    }

    private var isEmpty: Bool { all.isEmpty && deleted == nil }

    private func find(_ id: PersonalSnippet.ID?) -> PersonalSnippet? {
        id.flatMap { id in all.first { $0.id == id } }
    }

    private func isOwn(_ id: PersonalSnippet.ID) -> Bool {
        store.isEverywhere(id) || projectSnippets.contains { $0.id == id }
    }

    // MARK: - The list

    private var list: some View {
        List(selection: $selection) {
            if !projectSnippets.isEmpty {
                Section("This Project") {
                    ForEach(projectSnippets) { row($0) }
                }
            }
            if !store.everywhere.isEmpty {
                Section("All Projects") {
                    ForEach(store.everywhere) { row($0) }
                }
            }
            if !suggested.isEmpty {
                Section("You Type These Often") {
                    ForEach(suggested) { row($0.snippet) }
                }
            }
            if !automatic.isEmpty {
                Section("From This Document") {
                    ForEach(automatic) { row($0) }
                }
            }
        }
        .listStyle(.inset)
        .onDeleteCommand(perform: deleteSelection)
    }

    private func row(_ snippet: PersonalSnippet) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(verbatim: snippet.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                // A command's name is what's typed for it.
                if !snippet.trigger.isEmpty, snippet.name != "\\" + snippet.trigger, isOwn(snippet.id) || automatic.contains(where: { $0.id == snippet.id }) {
                    Text(verbatim: "\\" + snippet.trigger)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }
            Text(verbatim: snippet.template.summary)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 2)
        .help(Text(verbatim: snippet.name))
        .accessibilityElement(children: .combine)
        .tag(snippet.id)
        .contextMenu {
            Button("Insert") { insert(snippet) }
            if isOwn(snippet.id) {
                Divider()
                Button("Delete", role: .destructive) { delete(snippet) }
            }
        }
    }

    // MARK: - The chosen one

    @ViewBuilder
    private var detail: some View {
        Group {
            if let snippet = find(selection) {
                if isOwn(snippet.id) {
                    SnippetEditor(session: session, snippet: snippet, insert: { insert(snippet) }, delete: { delete(snippet) })
                } else {
                    given(snippet)
                }
            } else {
                ContentUnavailableView("No Snippet Selected", systemImage: "text.badge.plus")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(selection)
    }

    /// One that isn't the writer's own: what it is, and how to make it theirs.
    private func given(_ snippet: PersonalSnippet) -> some View {
        let suggestion = suggested.first { $0.id == structureID(of: snippet) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(verbatim: snippet.name)
                    .font(.headline)
                Group {
                    if let suggestion {
                        Text("You’ve typed this \(suggestion.count) times.")
                    } else {
                        Text(verbatim: String(localized: "Your document defines this, so it’s ready: type \\\(snippet.trigger) and press Tab."))
                    }
                }
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                SnippetText(template: snippet.template)
                HStack(spacing: 8) {
                    if let suggestion {
                        Button("Make Snippet") {
                            selection = session.makeSnippet(from: suggestion).id
                        }
                        Button("Don’t Suggest") {
                            session.declineSuggestion(suggestion)
                            selection = all.first?.id
                        }
                    } else {
                        Button("Customise") {
                            customise(snippet)
                        }
                        .help("Make a snippet of your own from this one")
                    }
                    Button("Insert") { insert(snippet) }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func structureID(of snippet: PersonalSnippet) -> String? {
        suggested.first { $0.snippet.id == snippet.id }?.id
    }

    private func customise(_ snippet: PersonalSnippet) {
        var own = snippet
        own.id = UUID()
        own.trigger = SnippetNamer.trigger(for: snippet.name, avoiding: session.takenTriggers)
        store.put(own, in: session.snippets.projectKey)
        selection = own.id
    }

    private func insert(_ snippet: PersonalSnippet) {
        session.snippets.isShowingManager = false
        session.insertSnippet(snippet)
    }

    // MARK: - Deleting

    private func deleteSelection() {
        if let snippet = find(selection), isOwn(snippet.id) { delete(snippet) }
    }

    private func delete(_ snippet: PersonalSnippet) {
        let position = all.firstIndex { $0.id == snippet.id } ?? 0
        guard let place = store.remove(snippet.id) else { return }
        deleted = (snippet, place.project, place.index)
        selection = all.isEmpty ? nil : all[min(position, all.count - 1)].id
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let deleted {
                Text("Deleted “\(deleted.snippet.name)”")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                Button("Undo") {
                    store.put(deleted.snippet, in: deleted.project, at: deleted.index)
                    selection = deleted.snippet.id
                    self.deleted = nil
                }
                .fixedSize()
            }
            Spacer(minLength: 8)
            Toggle("Suggest snippets for what I type often", isOn: $makesSuggestions)
                .lineLimit(1)
                .fixedSize()
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// A snippet's text with its blanks marked, to look at.
private struct SnippetText: View {
    var template: SnippetTemplate

    var body: some View {
        Text(attributed)
            .font(.callout.monospaced())
            .textSelection(.enabled)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6).strokeBorder(.separator)
            }
    }

    private var attributed: AttributedString {
        template.pieces.reduce(into: AttributedString()) { result, piece in
            switch piece {
            case .text(let text):
                result += AttributedString(text.replacingOccurrences(of: "\t", with: "  "))
            case .blank(let blank):
                var name = AttributedString(" \(blank.name) ")
                name.foregroundColor = .accentColor
                name.backgroundColor = Color.accentColor.opacity(0.16)
                result += name
            }
        }
    }
}

/// Changes one of the writer's snippets. Every change is kept at once.
private struct SnippetEditor: View {
    var session: DocumentSession
    var snippet: PersonalSnippet
    var insert: () -> Void
    var delete: () -> Void

    @State private var name: String
    @State private var trigger: String
    @State private var isEverywhere: Bool
    @State private var draft: SnippetDraft
    @State private var editsText = false
    @State private var text: String
    @FocusState private var isNameFocused: Bool

    init(session: DocumentSession, snippet: PersonalSnippet, insert: @escaping () -> Void, delete: @escaping () -> Void) {
        self.session = session
        self.snippet = snippet
        self.insert = insert
        self.delete = delete
        _name = State(initialValue: snippet.name)
        _trigger = State(initialValue: snippet.trigger)
        _isEverywhere = State(initialValue: SnippetStore.shared.isEverywhere(snippet.id))
        _draft = State(initialValue: SnippetDraft(template: snippet.template))
        _text = State(initialValue: snippet.template.editableText)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SnippetFields(session: session, id: snippet.id, name: $name, trigger: $trigger, isEverywhere: $isEverywhere, focus: $isNameFocused)
                VStack(alignment: .leading, spacing: 8) {
                    if editsText {
                        TextEditor(text: $text)
                            .font(.callout.monospaced())
                            .autocorrectionDisabled()
                            .scrollContentBackground(.hidden)
                            .padding(4)
                            .frame(minHeight: 140)
                            .background(.background, in: RoundedRectangle(cornerRadius: 6))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6).strokeBorder(.separator)
                            }
                            .accessibilityLabel("Snippet text")
                    } else {
                        SnippetPreviewBox(draft: $draft)
                            .frame(minHeight: 60)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(editsText ? "Blanks are written ⟨like this⟩." : "Click any part to make it a blank, or text again.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(editsText ? "Done" : "Edit Text") {
                            if !editsText { text = draft.template.editableText }
                            editsText.toggle()
                        }
                        .controlSize(.small)
                        .fixedSize()
                    }
                }
                HStack(spacing: 8) {
                    Button("Insert", action: insert)
                    Spacer()
                    Button("Delete", role: .destructive, action: delete)
                }
            }
            .padding(16)
        }
        .onChange(of: draft) { save() }
        .onChange(of: name) { save() }
        .onChange(of: trigger) { save() }
        .onChange(of: isEverywhere) { save() }
        .onChange(of: text) {
            guard editsText else { return }
            let template = draft.template.applying(editableText: text)
            if !template.isEmpty, template != draft.template { draft = SnippetDraft(template: template) }
        }
    }

    private func save() {
        var changed = snippet
        let given = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !given.isEmpty { changed.name = given }
        // A trigger that's taken is kept to be corrected, not saved.
        if session.problem(withTrigger: trigger, for: snippet.id) == nil { changed.trigger = SnippetNamer.cleaned(trigger) }
        changed.template = draft.template
        let wasEverywhere = SnippetStore.shared.isEverywhere(snippet.id)
        guard changed != snippet || wasEverywhere != isEverywhere else { return }
        SnippetStore.shared.put(changed, in: isEverywhere ? nil : session.snippets.projectKey)
    }
}

/// Insert ▸ My Snippets….
struct MySnippetsSheet: View {
    var session: DocumentSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("My Snippets")
                    .font(.headline)
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            MySnippetsView(session: session)
        }
        .frame(minWidth: 560, idealWidth: 720, maxWidth: 900, minHeight: 380, idealHeight: 480, maxHeight: 700)
    }
}
