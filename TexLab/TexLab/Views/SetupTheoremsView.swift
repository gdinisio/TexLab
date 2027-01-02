//
//  SetupTheoremsView.swift
//  TexLab
//
//  External TexLab specialist
//

import SwiftUI

/// Theorems, definitions and the like: what each is called, how it's numbered and how it looks.
struct SetupTheoremsView: View {
    var session: DocumentSession
    var model: DocumentSetupModel
    @State private var deleting: SetupTheorem?

    private static let kinds: [(name: String, title: String, style: String)] = [
        ("theorem", "Theorem", "plain"), ("lemma", "Lemma", "plain"), ("proposition", "Proposition", "plain"), ("corollary", "Corollary", "plain"), ("conjecture", "Conjecture", "plain"),
        ("definition", "Definition", "definition"), ("example", "Example", "definition"), ("exercise", "Exercise", "definition"), ("problem", "Problem", "definition"),
        ("remark", "Remark", "remark"), ("note", "Note", "remark"),
    ]

    private var page: PageSetup { model.page }
    private var taken: Set<String> { SetupTheorem.taken(by: model.preamble).union(session.project?.environments ?? []) }

    var body: some View {
        Form {
            Section {
                if model.theorems.isEmpty {
                    Text("None yet. Add a theorem or definition, then use it from the Insert menu or type \\begin{theorem}.").foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    Text("Theorems and Definitions")
                    Spacer()
                    addMenu
                }
            } footer: {
                if model.preamble.statements.contains(where: { $0.command == "declaretheorem" }) {
                    Text("Those made with \\declaretheorem are on the Other tab.").foregroundStyle(.secondary)
                }
            }
            ForEach(model.theorems) { card($0) }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete \(deleting?.title ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { theorem in
            if dependents(theorem).isEmpty {
                Button("Delete", role: .destructive) {
                    model.change(session, String(localized: "Delete \(theorem.title)")) { $0.removeStatement(theorem.statement); return true }
                }
            }
        } message: { theorem in
            let uses = model.uses(ofEnvironment: theorem.name)
            if let other = dependents(theorem).first {
                Text("\(other.title) is numbered with it. Change that first.")
            } else {
                Text(uses == 0 ? "It isn’t used anywhere." : "It’s used \(uses) times. Those places will stop working.")
            }
        }
    }

    private var addMenu: some View {
        Menu {
            ForEach(Self.kinds.filter { !taken.contains($0.name) }, id: \.name) { kind in
                Button(kind.title) {
                    // Numbered with the others, as most books do, unless it's a remark.
                    let first = model.theorems.first { !$0.isConditional && $0.numbering != .none }
                    let numbering: TheoremNumbering = kind.style == "remark" ? .none : first.map { .shared($0.name) } ?? .own
                    model.change(session, String(localized: "Add \(kind.title)")) { $0.addTheorem(kind.name, title: kind.title, numbering: numbering, style: kind.style); return true }
                }
            }
        } label: { Label("Add", systemImage: "plus") }
        .fixedSize()
    }

    private func dependents(_ theorem: SetupTheorem) -> [SetupTheorem] {
        model.theorems.filter { $0.numbering == .shared(theorem.name) || $0.numbering == .within(theorem.name) }
    }

    @ViewBuilder
    private func card(_ theorem: SetupTheorem) -> some View {
        Section {
            sample(theorem)
            if theorem.isConditional {
                SetupUnclear(session: session, reason: String(localized: "Only in some cases (\\if … \\fi)"), range: theorem.range)
            } else {
                SetupField(label: "Title", value: theorem.title, check: { TeXInput.words($0).flatMap { $0.isEmpty ? nil : $0 } }) { title in
                    model.change(session, String(localized: "Change Title")) { $0.setTheoremTitle(title, of: theorem); return true }
                }
                Picker("Numbers", selection: Binding(get: { theorem.numbering }, set: { numbering in
                    guard numbering != theorem.numbering else { return }
                    model.change(session, String(localized: "Change Numbering")) { $0.setNumbering(numbering, of: theorem); return true }
                })) {
                    let choices = numberings(theorem)
                    ForEach(choices, id: \.self) { Text(verbatim: title(of: $0)).tag($0) }
                }
                Picker("Look", selection: Binding(get: { theorem.style }, set: { style in
                    model.change(session, String(localized: "Change Look")) { $0.setTheoremStyle(style, of: theorem); return true }
                })) {
                    Text("Slanted text, for theorems").tag("plain")
                    Text("Upright text, for definitions").tag("definition")
                    Text("Slanted title, for remarks").tag("remark")
                    if !SetupTheorem.styles.contains(theorem.style) { Text(verbatim: theorem.style).tag(theorem.style) }
                }
                HStack {
                    Text(verbatim: "\\begin{\(theorem.name)}").font(.caption.monospaced())
                    Text(model.uses(ofEnvironment: theorem.name) == 0 ? "Not used yet" : "Used ^[\(model.uses(ofEnvironment: theorem.name)) time](inflect: true)").font(.caption)
                    Spacer()
                    Button("Show in Source") { session.showSetupSource(theorem.range) }.buttonStyle(.link)
                    Button("Delete…") { deleting = theorem }
                }
                .foregroundStyle(.secondary)
            }
        }
    }

    private func numberings(_ theorem: SetupTheorem) -> [TheoremNumbering] {
        var choices: [TheoremNumbering] = page.hasSections ? [.own, .within("section")] : [.own]
        if model.page.hasChapters { choices.append(.within("chapter")) }
        // Only with one defined before it that has numbers of its own.
        for other in model.theorems where other.statement < theorem.statement && !other.isConditional {
            switch other.numbering {
            case .own, .within: choices.append(.shared(other.name))
            default: break
            }
        }
        if dependents(theorem).isEmpty { choices.append(.none) } else { choices.removeAll { if case .shared = $0 { true } else { false } } }
        if !choices.contains(theorem.numbering) { choices.append(theorem.numbering) }
        return choices
    }

    private func title(of numbering: TheoremNumbering) -> String {
        switch numbering {
        case .own: String(localized: "1, 2, 3 through the document")
        case .within("section"): String(localized: "With the section: 2.1, 2.2")
        case .within("chapter"): String(localized: "With the chapter: 2.1, 2.2")
        case .within(let other): String(localized: "With each \(other)")
        case .shared(let name): String(localized: "Together with \(model.theorems.first { $0.name == name }?.title ?? name)")
        case .none: String(localized: "No number")
        }
    }

    private func sample(_ theorem: SetupTheorem) -> some View {
        let isRemark = theorem.style == "remark"
        var base = theorem.numbering
        if case .shared(let name) = base { base = model.theorems.first { $0.name == name }?.numbering ?? .own }
        let number: String = switch base {
        case .none: ""
        case .within: " 2.1"
        default: " 1"
        }
        let head = Text(verbatim: theorem.title + number + ".").font(.system(.body, design: .serif).weight(isRemark ? .regular : .bold))
        let words = Text(" Every even number greater than two is the sum of two primes.").font(.system(.body, design: .serif))
        return Text("\(isRemark ? head.italic() : head)\(theorem.style == "plain" ? words.italic() : words)")
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
            .accessibilityLabel("Looks like: \(theorem.title)\(number)")
    }
}
