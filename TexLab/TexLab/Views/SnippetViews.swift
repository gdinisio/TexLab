//
//  SnippetViews.swift
//  TexLab
//

import AppKit
import Foundation
import SwiftUI

// External TexLab specialist
/// A snippet as it will look, in the code font. The parts that can be filled in are
/// buttons: a click makes one a blank, or text again.
struct SnippetPartsView: View {
    @Binding var draft: SnippetDraft

    var body: some View {
        let lines = Self.lines(of: draft)
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                FlowLayout {
                    ForEach(Array(line.tokens.enumerated()), id: \.offset) { _, token in
                        switch token {
                        case .text(let text):
                            Text(verbatim: text)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        case .part(let index, let text):
                            partButton(index, text)
                        }
                    }
                }
                .padding(.leading, CGFloat(line.indent) * 16)
            }
        }
        .font(.callout.monospaced())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func partButton(_ index: Int, _ text: String) -> some View {
        let part = draft.parts[index]
        let shown = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return Button {
            draft.toggle(index)
        } label: {
            Text(verbatim: part.isBlank ? part.name : shown)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, part.isBlank ? 6 : 1)
                .foregroundStyle(part.isBlank ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                .background(part.isBlank ? AnyShapeStyle(Color.accentColor.opacity(0.16)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(part.isBlank ? Text("Blank, now “\(String(shown.prefix(200)))”. Click to keep the text instead.") : Text("Click to make “\(String(shown.prefix(200)))” a blank"))
        .accessibilityLabel(part.isBlank ? Text("Blank: \(part.name)") : Text(verbatim: shown))
        .accessibilityHint(part.isBlank ? Text("Keeps the text instead") : Text("Makes this a blank"))
    }

    private enum Token {
        case text(String)
        case part(Int, String)
    }

    private struct Line {
        var indent = 0
        var tokens: [Token] = []
    }

    /// The fixed text word by word, so that long lines wrap.
    private static func lines(of draft: SnippetDraft) -> [Line] {
        var lines = [Line()]
        for fragment in draft.fragments {
            switch fragment {
            case .part(let index, let text):
                lines[lines.count - 1].tokens.append(.part(index, text))
            case .text(let text):
                for (number, line) in text.components(separatedBy: "\n").enumerated() {
                    if number > 0 { lines.append(Line()) }
                    var rest = line[...]
                    if lines[lines.count - 1].tokens.isEmpty {
                        let tabs = rest.prefix { $0 == "\t" }
                        lines[lines.count - 1].indent = tabs.count
                        rest = rest.dropFirst(tabs.count)
                    }
                    var word = ""
                    for character in rest {
                        word.append(character)
                        if character == " " {
                            lines[lines.count - 1].tokens.append(.text(word))
                            word = ""
                        }
                    }
                    if !word.isEmpty { lines[lines.count - 1].tokens.append(.text(word)) }
                }
            }
        }
        // An empty line still takes its height.
        return lines.map { line in
            line.tokens.isEmpty ? Line(tokens: [.text(" ")]) : line
        }
    }
}

/// Lays its views out like words, on as many lines as they need.
private struct FlowLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, arrange(subviews, width: bounds.width).frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += height + 2
                height = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width
            height = max(height, size.height)
            widest = max(widest, x)
        }
        return (CGSize(width: widest, height: y + height), frames)
    }
}

/// The name, trigger and projects of a snippet, for the sheet and My Snippets.
struct SnippetFields: View {
    var session: DocumentSession
    var id: PersonalSnippet.ID?
    @Binding var name: String
    @Binding var trigger: String
    @Binding var isEverywhere: Bool
    var focus: FocusState<Bool>.Binding

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                Text("Name:")
                    .gridColumnAlignment(.trailing)
                TextField("Name", text: $name)
                    .focused(focus)
            }
            GridRow {
                Text("Type:")
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 2) {
                        Text(verbatim: "\\")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        TextField("Type", text: $trigger, prompt: Text("letters"))
                            .frame(maxWidth: 140)
                    }
                    .font(.body.monospaced())
                    Group {
                        if let problem = session.problem(withTrigger: trigger, for: id) {
                            Label(problem, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.red)
                        } else if trigger.isEmpty {
                            Text("Without letters to type, it’s in the Insert menu only.")
                        } else {
                            // Verbatim: Markdown would take the backslash for its own.
                            Text(verbatim: String(localized: "Type \\\(trigger) anywhere, or \(trigger) at the start of a line, then press Tab."))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            if session.snippets.projectKey != nil {
                GridRow {
                    Text("Use in:")
                    Picker("Use in", selection: $isEverywhere) {
                        Text("This Project").tag(false)
                        Text("All Projects").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .labelsHidden()
        .textFieldStyle(.roundedBorder)
        .onChange(of: trigger) { _, new in
            let clean = SnippetNamer.cleaned(new)
            if clean != new { trigger = clean }
        }
    }
}

/// Save as Snippet: everything is filled in, so Return is enough.
struct SaveSnippetSheet: View {
    var session: DocumentSession

    @Environment(\.dismiss) private var dismiss
    @State private var draft: SnippetDraft
    @State private var name: String
    @State private var trigger: String
    @State private var isEverywhere: Bool
    @FocusState private var isNameFocused: Bool

    init(session: DocumentSession, draft: SnippetDraft) {
        self.session = session
        let name = SnippetNamer.name(of: SourceParser.nodes(in: draft.source))
        _draft = State(initialValue: draft)
        _name = State(initialValue: name)
        _trigger = State(initialValue: SnippetNamer.trigger(for: name, avoiding: session.takenTriggers))
        _isEverywhere = State(initialValue: session.defaultProject(for: draft.template) == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Save as Snippet")
                .font(.headline)
            SnippetFields(session: session, name: $name, trigger: $trigger, isEverywhere: $isEverywhere, focus: $isNameFocused)
            VStack(alignment: .leading, spacing: 8) {
                SnippetPreviewBox(draft: $draft)
                    .frame(minHeight: 60, maxHeight: 260)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Coloured parts are blanks to fill in. Click any part to change it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Save") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(session.problem(withTrigger: trigger, for: nil) != nil)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            isNameFocused = true
        }
    }

    private func save() {
        let given = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let snippet = PersonalSnippet(name: given.isEmpty ? draft.template.summary : given, trigger: trigger, template: draft.template)
        SnippetStore.shared.put(snippet, in: isEverywhere ? nil : session.snippets.projectKey)
        session.announce(snippet)
        dismiss()
    }
}

/// The preview with its frame, scrolling when it's long.
struct SnippetPreviewBox: View {
    @Binding var draft: SnippetDraft

    var body: some View {
        ScrollView {
            SnippetPartsView(draft: $draft)
                .padding(8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6).strokeBorder(.separator)
        }
    }
}

// MARK: - In the window

extension View {
    /// The sheets of Insert ▸ Save as Snippet… and My Snippets….
    func snippetSheets(_ session: DocumentSession) -> some View {
        modifier(SnippetSheets(session: session))
    }
}

private struct SnippetSheets: ViewModifier {
    @Bindable var session: DocumentSession

    func body(content: Content) -> some View {
        @Bindable var snippets = session.snippets
        content
            .sheet(isPresented: $snippets.isSaving) {
                if let draft = snippets.draft {
                    SaveSnippetSheet(session: session, draft: draft)
                }
            }
            .sheet(isPresented: $snippets.isShowingManager) {
                MySnippetsSheet(session: session)
            }
    }
}

/// The offer to make a snippet of what was typed several times, and how a new snippet is
/// typed. In the status bar, so it never covers text.
struct SnippetSuggestionView: View {
    var session: DocumentSession

    var body: some View {
        // Shorter where the window is narrow.
        ViewThatFits(in: .horizontal) {
            if let structure = session.snippets.suggestion {
                offer(structure, title: Text("“\(structure.snippet.name)” typed \(structure.count) times"))
                offer(structure, title: Text("“\(structure.snippet.name)”"))
                offer(structure, title: nil)
            } else if let snippet = session.snippets.justSaved {
                if snippet.trigger.isEmpty {
                    saved(snippet, title: Text("“\(snippet.name)” is in the Insert menu"))
                } else {
                    saved(snippet, title: Text(verbatim: String(localized: "“\(snippet.name)” saved. Type \\\(snippet.trigger)")))
                    saved(snippet, title: Text(verbatim: String(localized: "Type \\\(snippet.trigger)")))
                }
                saved(snippet, title: nil)
            }
        }
        .buttonStyle(.link)
        .layoutPriority(-1)
    }

    private func offer(_ structure: RepeatedStructure, title: Text?) -> some View {
        HStack(spacing: 8) {
            title
            Button("Make Snippet") {
                session.makeSnippet(from: structure)
            }
            .help("Make a snippet of “\(structure.snippet.name)”, which you’ve typed \(structure.count) times")
            Button {
                session.declineSuggestion(structure)
            } label: {
                if title == nil {
                    Image(systemName: "xmark")
                } else {
                    Text("Don’t Suggest")
                }
            }
            .help("Never suggest a snippet for this again")
            .accessibilityLabel("Don’t Suggest")
        }
        .fixedSize()
    }

    private func saved(_ snippet: PersonalSnippet, title: Text?) -> some View {
        HStack(spacing: 8) {
            title
            Button("Edit…") {
                session.snippets.managedSnippet = snippet.id
                session.snippets.isShowingManager = true
            }
            .help("Edit the snippet “\(snippet.name)”")
        }
        .fixedSize()
    }
}

/// Insert ▸ Snippets: the writer's own, then those the project gives.
struct SnippetsMenu: View {
    var session: DocumentSession?

    var body: some View {
        Menu {
            if let session {
                let own = session.ownSnippets
                let automatic = session.snippets.project.automatic
                ForEach(own) { snippet in
                    button(snippet, in: session)
                }
                if !automatic.isEmpty {
                    Section("From This Document") {
                        ForEach(automatic.prefix(30)) { snippet in
                            button(snippet, in: session)
                        }
                    }
                }
                if own.isEmpty && automatic.isEmpty {
                    Text("No Snippets Yet")
                }
            }
        } label: {
            Label("Snippets", systemImage: "text.badge.plus")
        }
    }

    private func button(_ snippet: PersonalSnippet, in session: DocumentSession) -> some View {
        Button {
            session.insertSnippet(snippet)
        } label: {
            Text(verbatim: snippet.name)
        }
    }
}

/// Insert ▸ Save as Snippet… and My Snippets…, in the menu bar.
struct SnippetCommands: View {
    var session: DocumentSession?

    var body: some View {
        Button("Save as Snippet…", systemImage: "text.badge.plus") {
            session?.beginSnippetFromSelection()
        }
        .keyboardShortcut("s", modifiers: [.command, .option])
        .disabled(session?.supportsVisualEditor != true)
        Button("My Snippets…", systemImage: "list.bullet.rectangle") {
            session?.snippets.isShowingManager = true
        }
    }
}
